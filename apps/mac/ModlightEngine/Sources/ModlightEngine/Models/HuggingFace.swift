import Foundation

/// How a model's weights are stored. Decides which engine and which cards can run it.
public enum WeightFormat: String, Codable, Sendable, Equatable {
    case safetensors, awq, gptq, fp8, nvfp4, gguf, mlx, unknown

    /// Formats vLLM serves. GGUF goes to llama.cpp instead; MLX never runs on NVIDIA.
    public var runsOnVLLM: Bool {
        switch self {
        case .safetensors, .awq, .gptq, .fp8, .nvfp4, .unknown: true
        case .gguf, .mlx: false
        }
    }

    /// Can a card with this name run these weights?
    public func runs(on gpuId: String) -> Bool {
        switch self {
        case .fp8: CardSupport.fp8(gpuId)
        case .nvfp4: CardSupport.nvfp4(gpuId)
        default: true
        }
    }

    /// Some engine in Modlight serves it: vLLM, or llama.cpp for GGUF. MLX never runs on NVIDIA.
    public var runsOnAnEngine: Bool { self != .mlx }

    /// Shown to the user; 4-bit builds are the ones worth suggesting.
    public var isFourBit: Bool { self == .awq || self == .gptq || self == .nvfp4 }
}

/// One search hit.
public struct ModelHit: Codable, Sendable, Equatable, Identifiable {
    public var id: String { repoId }
    public var repoId: String
    public var downloads: Int
    public var likes: Int
    public var gated: Bool
    public var format: WeightFormat
}

/// What Modlight needs to know about a model before suggesting a card.
public struct ModelInfo: Codable, Sendable, Equatable {
    public enum Access: String, Codable, Sendable { case open, needsToken, missing, unreachable }

    public var repoId: String
    public var access: Access
    public var gated: Bool
    public var format: WeightFormat
    /// Sum of the weight files, in bytes as Hugging Face reports them (decimal).
    public var weightBytes: Double
    public var nativeContextTokens: Int?
    public var license: String?
    /// vLLM `--tool-call-parser`, read from the model's own chat template. Nil: no tool support.
    public var toolCallParser: String?
    /// vLLM `--reasoning-parser` for thinking models.
    public var reasoningParser: String?
    /// KV cache per token, from the model's config. Nil: unknown, the generic estimate applies.
    public var kvProfile: KVProfile?
    /// GGUF repositories: the quantisations on offer, smallest first.
    public var quants: [GGUFQuant]?
    /// GGUF: the chosen quantisation. `weightBytes` is its size.
    public var quant: String?
    /// An experimental engine the user picked. Nil: the usual one for the format.
    public var engineChoice: InferenceEngine?

    public init(repoId: String, access: Access, gated: Bool, format: WeightFormat, weightBytes: Double,
                nativeContextTokens: Int?, license: String?, toolCallParser: String?, reasoningParser: String?,
                kvProfile: KVProfile? = nil) {
        self.kvProfile = kvProfile
        self.repoId = repoId
        self.access = access
        self.gated = gated
        self.format = format
        self.weightBytes = weightBytes
        self.nativeContextTokens = nativeContextTokens
        self.license = license
        self.toolCallParser = toolCallParser
        self.reasoningParser = reasoningParser
    }

    private var engineModel: EngineCatalog.Model? { EngineCatalog.bundled.model(engine, repoId: repoId, quant: quant) }
    public var downloadBytes: Double { engineModel?.weightBytes ?? weightBytes }
    /// What of the weights the card holds.
    public var cardBytes: Double { engineModel?.cardBytes ?? downloadBytes }
    public var weightsGiB: Double { Capacity.bytesToGiB(cardBytes) }
    public var kvBytesPerToken: Double { kvProfile?.bytesPerToken ?? Capacity.defaultKVBytesPerToken }
    public var weightsGB: Double { cardBytes / 1_000_000_000 }
    public var engine: InferenceEngine { InferenceEngine(format: format, choice: engineChoice, repoId: repoId, quant: quant) }
    /// The experimental engines on offer for this model.
    public var engineChoices: [InferenceEngine] { EngineCatalog.bundled.choices(repoId: repoId, quant: quant) }

    /// The same model with another GGUF quantisation chosen.
    public func choosing(quant name: String) -> ModelInfo {
        guard let q = quants?.first(where: { $0.name == name }) else { return self }
        var copy = self
        copy.quant = q.name
        copy.weightBytes = q.bytes
        return copy
    }
}

/// Reads the Hugging Face Hub. A token is optional and only needed for gated models.
public struct HuggingFaceClient: Sendable {
    public static let baseURL = URL(string: "https://huggingface.co")!

    private let token: String?
    private let transport: HTTPTransport

    public init(token: String? = nil, transport: HTTPTransport = URLSession.shared) {
        self.token = token?.isEmpty == true ? nil : token
        self.transport = transport
    }

    /// Accepts a repo id (`Qwen/Qwen3-8B`) or any huggingface.co URL pointing into a repo.
    public static func repoId(fromUserInput input: String) -> String? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: text), let host = url.host, host.hasSuffix("huggingface.co") {
            let parts = url.path.split(separator: "/").map(String.init)
            guard parts.count >= 2 else { return nil }
            text = "\(parts[0])/\(parts[1])"
        }
        let pattern = #"^[A-Za-z0-9][A-Za-z0-9._-]*/[A-Za-z0-9][A-Za-z0-9._-]*$"#
        return text.range(of: pattern, options: .regularExpression) != nil ? text : nil
    }

    /// Text-generation models matching `query`, quantised builds included even when untagged,
    /// most downloaded first. MLX builds are dropped: they never run on rented NVIDIA cards.
    public func search(_ query: String, limit: Int = 25) async throws -> [ModelHit] {
        async let tagged = page(query, tag: "text-generation", limit: limit)
        async let untagged = page(query, tag: nil, limit: limit)
        var seen: [String: ModelHit] = [:]
        for raw in try await tagged + untagged {
            guard let repo = raw["id"] as? String ?? raw["modelId"] as? String, seen[repo] == nil else { continue }
            let format = Self.detectFormat(repoId: repo, filenames: [], quantization: nil)
            if format == .mlx { continue }
            seen[repo] = ModelHit(repoId: repo, downloads: raw["downloads"] as? Int ?? 0,
                                  likes: raw["likes"] as? Int ?? 0, gated: Self.isGated(raw["gated"]), format: format)
        }
        return seen.values.sorted { $0.downloads > $1.downloads }.prefix(limit).map { $0 }
    }

    /// Everything needed to suggest a card and start the engine.
    public func info(_ repoId: String) async throws -> ModelInfo {
        let (status, data) = try await get("/api/models/\(repoId)", query: ["blobs": "true"])
        guard status == 200, let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let access: ModelInfo.Access = status == 401 || status == 403 ? .needsToken : status == 404 ? .missing : .unreachable
            return ModelInfo(repoId: repoId, access: access, gated: status == 401 || status == 403, format: .unknown,
                             weightBytes: 0, nativeContextTokens: nil, license: nil, toolCallParser: nil, reasoningParser: nil)
        }

        let siblings = (json["siblings"] as? [[String: Any]]) ?? []
        let files = siblings.compactMap { $0["rfilename"] as? String }
        let gated = Self.isGated(json["gated"])
        let cardData = json["cardData"] as? [String: Any]
        let license = cardData?["license"] as? String

        // The repository's own config, not the listing's trimmed copy: the listing drops the
        // `type: float` that tells NVFP4 from AWQ.
        let config = files.contains("config.json") ? try? await rawJSON(repoId, "config.json") : nil
        let quantization = (config?["quantization_config"] as? [String: Any])
            ?? ((json["config"] as? [String: Any])?["quantization_config"] as? [String: Any])
        let format = Self.detectFormat(repoId: repoId, filenames: files, quantization: quantization)

        let weightBytes = siblings.reduce(0.0) { sum, file in
            guard let name = file["rfilename"] as? String,
                  name.range(of: #"\.(safetensors|bin)$"#, options: [.regularExpression, .caseInsensitive]) != nil
            else { return sum }
            return sum + (file["size"] as? Double ?? Double(file["size"] as? Int ?? 0))
        }

        if format == .gguf {
            return await ggufInfo(repoId, json: json, siblings: siblings, gated: gated, license: license)
        }

        let template = await chatTemplate(repoId, files: files)
        return ModelInfo(
            repoId: repoId, access: .open, gated: gated, format: format, weightBytes: weightBytes,
            nativeContextTokens: Self.context(from: config), license: license,
            toolCallParser: Self.toolCallParser(chatTemplate: template),
            reasoningParser: Self.reasoningParser(chatTemplate: template),
            kvProfile: KVProfile.from(config: config)
        )
    }

    /// GGUF repositories hold one file (or set of shards) per quantisation. The architecture comes
    /// from the recommended file's header, read with range requests: the metadata sits at the start,
    /// a few MB with the vocabulary, so the weights are never downloaded.
    private func ggufInfo(_ repoId: String, json: [String: Any], siblings: [[String: Any]], gated: Bool,
                          license: String?) async -> ModelInfo {
        let files = siblings.compactMap { file -> (path: String, bytes: Double)? in
            guard let name = file["rfilename"] as? String else { return nil }
            return (name, file["size"] as? Double ?? Double(file["size"] as? Int ?? 0))
        }
        let quants = GGUF.quants(from: files)
        let chosen = GGUF.recommended(quants)
        let summary = json["gguf"] as? [String: Any]
        var meta: [String: Any] = [:]
        if let first = chosen?.files.first { meta = await ggufMetadata(repoId, file: first) ?? [:] }
        let template = summary?["chat_template"] as? String ?? meta["tokenizer.chat_template"] as? String
        var info = ModelInfo(
            repoId: repoId, access: .open, gated: gated, format: .gguf, weightBytes: chosen?.bytes ?? 0,
            nativeContextTokens: GGUF.contextLength(from: meta) ?? summary?["context_length"] as? Int, license: license,
            // llama.cpp reads tool calls through the model's own template (`--jinja`); the name only
            // records that the template has tools at all.
            toolCallParser: Self.toolCallParser(chatTemplate: template) ?? (template?.contains("tool") == true ? "jinja" : nil),
            reasoningParser: Self.reasoningParser(chatTemplate: template),
            kvProfile: GGUF.kvProfile(from: meta))
        info.quants = quants
        info.quant = chosen?.name
        return info
    }

    /// The metadata of a GGUF file, read in growing ranges up to 32 MiB.
    func ggufMetadata(_ repoId: String, file: String) async -> [String: Any]? {
        for size in [1, 4, 12, 32].map({ $0 * 1024 * 1024 }) {
            var request = URLRequest(url: Self.baseURL.appendingPathComponent("\(repoId)/resolve/main/\(file)"))
            request.timeoutInterval = 60
            request.setValue("bytes=0-\(size - 1)", forHTTPHeaderField: "Range")
            if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            guard let (data, response) = try? await transport.send(request), response.statusCode == 206 || response.statusCode == 200
            else { return nil }
            do {
                return try GGUF.metadata(from: data)
            } catch GGUF.HeaderError.needMoreData {
                if data.count < size { return nil } // the whole file was shorter: broken
                continue
            } catch {
                return nil
            }
        }
        return nil
    }

    /// 4-bit builds of the same model, smallest download first. Suggested because a 4-bit build
    /// was twice as fast and held twice the context on the same card (measured 2026-08-30).
    public func fourBitVariants(of repoId: String) async -> [ModelHit] {
        let name = repoId.split(separator: "/").last.map(String.init) ?? repoId
        let base = name.replacingOccurrences(of: #"[-_](Instruct|Chat|it)$"#, with: "", options: .regularExpression)
        guard let hits = try? await search(base, limit: 40) else { return [] }
        return hits.filter { $0.repoId != repoId && $0.format.isFourBit }
    }

    public enum TokenCheck: Sendable, Equatable {
        case valid(user: String)
        case invalid
        case unreachable
    }

    /// Checks the token this client was made with, without changing anything.
    public func checkToken() async -> TokenCheck {
        guard token != nil else { return .invalid }
        guard let (status, data) = try? await get("/api/whoami-v2") else { return .unreachable }
        switch status {
        case 200:
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            return .valid(user: json?["name"] as? String ?? "")
        case 401, 403: return .invalid
        default: return .unreachable
        }
    }

    // MARK: Rules (pure, tested)

    public static func detectFormat(repoId: String, filenames: [String], quantization: [String: Any]?) -> WeightFormat {
        if filenames.contains(where: { $0.lowercased().hasSuffix(".gguf") }) { return .gguf }
        let name = repoId.lowercased()
        if name.range(of: #"\bmlx\b"#, options: .regularExpression) != nil { return .mlx }

        let method = (quantization?["quant_method"] as? String ?? "").lowercased()
        if method.contains("awq") { return .awq }
        if method.contains("gptq") { return .gptq }
        if method.contains("fp8") || (quantization?["fmt"] as? String ?? "").lowercased().contains("e4m3") { return .fp8 }
        if method.contains("compressed-tensors") {
            let groups = (quantization?["config_groups"] as? [String: Any])?.values.compactMap { $0 as? [String: Any] } ?? []
            let weights = groups.compactMap { $0["weights"] as? [String: Any] }
            if weights.contains(where: { ($0["num_bits"] as? Int) == 4 && ($0["type"] as? String)?.lowercased() == "float" }) { return .nvfp4 }
            if weights.contains(where: { ($0["num_bits"] as? Int) == 4 }) { return .awq }
            if weights.contains(where: { ($0["num_bits"] as? Int) == 8 }) { return .fp8 }
            return name.range(of: "w4a16|int4", options: .regularExpression) != nil ? .awq : .fp8
        }

        if name.contains("gguf") { return .gguf }
        if name.contains("nvfp4") { return .nvfp4 }
        if name.contains("awq") || name.range(of: "w4a16|int4", options: .regularExpression) != nil { return .awq }
        if name.contains("gptq") { return .gptq }
        if name.contains("fp8") { return .fp8 }
        return filenames.isEmpty ? .unknown : .safetensors
    }

    /// The tool-call format comes from the model's chat template, never its name: Qwen3 templates
    /// emit XML that the `hermes` parser cannot read. Parser names as in vLLM v0.28.
    public static func toolCallParser(chatTemplate: String?) -> String? {
        guard let t = chatTemplate, t.contains("<tool_call>") else { return nil }
        if t.contains("<function=") && t.contains("<parameter=") { return "qwen3_xml" }
        return "hermes"
    }

    public static func reasoningParser(chatTemplate: String?) -> String? {
        guard let t = chatTemplate, t.contains("<think>") else { return nil }
        return "qwen3"
    }

    /// Multimodal repos keep the limit under `text_config`.
    static func context(from config: [String: Any]?) -> Int? {
        guard let config else { return nil }
        let candidates = [config["max_position_embeddings"], (config["text_config"] as? [String: Any])?["max_position_embeddings"]]
        return candidates.compactMap { $0 as? Int }.first { $0 > 0 }
    }

    static func isGated(_ value: Any?) -> Bool {
        if let b = value as? Bool { return b }
        if let s = value as? String { return !s.isEmpty && s != "false" }
        return false
    }

    // MARK: Plumbing

    private func page(_ query: String, tag: String?, limit: Int) async throws -> [[String: Any]] {
        var q = ["search": query, "sort": "downloads", "direction": "-1", "limit": String(limit * 2)]
        if let tag { q["pipeline_tag"] = tag }
        let (status, data) = try await get("/api/models", query: q)
        guard status == 200 else { return [] }
        return (try JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
    }

    /// The Jinja template: inside `tokenizer_config.json` in older repos, `chat_template.jinja` in newer.
    private func chatTemplate(_ repoId: String, files: [String]) async -> String? {
        if files.contains("tokenizer_config.json"),
           let config = try? await rawJSON(repoId, "tokenizer_config.json"),
           let template = config["chat_template"] as? String {
            return template
        }
        if files.contains("chat_template.jinja"),
           let result = try? await get("/\(repoId)/resolve/main/chat_template.jinja"), result.0 == 200 {
            return String(decoding: result.1, as: UTF8.self)
        }
        return nil
    }

    private func rawJSON(_ repoId: String, _ file: String) async throws -> [String: Any]? {
        let (status, data) = try await get("/\(repoId)/resolve/main/\(file)")
        guard status == 200 else { return nil }
        return try JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private func get(_ path: String, query: [String: String] = [:]) async throws -> (Int, Data) {
        var components = URLComponents(url: Self.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 30
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await transport.send(request)
        return (response.statusCode, data)
    }
}
