import Foundation

/// Hetzner's Inference API (https://docs.hetzner.com/de/ai/inference-api/overview/): a few ready
/// models in Hetzner's own European data centers, billed per token in euros, OpenAI-compatible.
/// Prompts and answers are not stored (zero data retention). `GET /v1/models` only names the models,
/// so names, capabilities and prices come from `spec/data/hetzner-models.json`, bundled with the
/// engine; with a token, the list is narrowed to what the token's project may use.
public struct HetznerClient: APIProviderClient {
    public static let baseURL = URL(string: "https://inference.hetzner.com/v1")!
    /// Where people create an inference token: Console → project → Inference.
    public static let consolePage = URL(string: "https://console.hetzner.com/")!
    public static let pricingPage = URL(string: "https://www.hetzner.com/ai/inference-api")!

    private let apiKey: String?
    private let transport: HTTPTransport
    private let base: URL

    public init(apiKey: String?, transport: HTTPTransport = URLSession.shared, baseURL: URL = HetznerClient.baseURL) {
        self.apiKey = apiKey
        self.transport = transport
        self.base = baseURL
    }

    /// The bundled catalog, narrowed to the models the token's project lists when there is a token.
    /// A model list that cannot be read leaves the bundled catalog as it is.
    public func catalog() async throws -> [APIModelOffer] {
        guard let apiKey, !apiKey.isEmpty, let (data, _) = try? await get("models") else {
            return try Self.offers(catalog: Self.bundledCatalog(), served: nil)
        }
        return try Self.offers(catalog: Self.bundledCatalog(), served: data)
    }

    /// A token is valid when Hetzner lists the models for it.
    public func checkKey() async -> APIKeyCheck {
        do {
            _ = try await get("models")
            return .valid(APIAccount(balances: []))
        } catch let error as HetznerError where error.status == 401 || error.status == 403 {
            return .invalid
        } catch let error as HetznerError {
            return .unreachable("Hetzner answered \(error.status)")
        } catch {
            return .unreachable(error.localizedDescription)
        }
    }

    /// Hetzner reports no balance or usage through the API; Modlight counts it itself
    /// (`APIAccount.counted`).
    public func account() async throws -> APIAccount { APIAccount(balances: []) }

    private func get(_ path: String) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let apiKey, !apiKey.isEmpty else { throw HetznerError(status: 401, body: "no token") }
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await transport.send(request)
        guard (200..<300).contains(response.statusCode) else {
            throw HetznerError(status: response.statusCode, body: String(data: data.prefix(500), encoding: .utf8) ?? "")
        }
        return (data, response)
    }

    // MARK: Catalog (pure; shared with the server through spec/cases/api-provider.json)

    /// `spec/data/hetzner-models.json` as bundled with the engine.
    public static func bundledCatalog() throws -> Data {
        guard let url = Bundle.module.url(forResource: "hetzner-models", withExtension: "json") else {
            throw HetznerError(status: 0, body: "hetzner-models.json is missing from the engine")
        }
        return try Data(contentsOf: url)
    }

    /// Offers from the catalog file. With `served` (the answer of `GET /v1/models`), only models it
    /// lists, under either their name or an alias, and with its context length when it gives one.
    public static func offers(catalog: Data, served: Data?) throws -> [APIModelOffer] {
        guard let json = try JSONSerialization.jsonObject(with: catalog) as? [String: Any],
              let entries = json["models"] as? [[String: Any]] else {
            throw HetznerError(status: 0, body: "no models in the catalog")
        }
        let currency = Currency(rawValue: json["currency"] as? String ?? "") ?? .eur
        let listed = try served.map(Self.servedModels)
        return entries.compactMap { entry -> APIModelOffer? in
            guard let id = entry["id"] as? String, let pricing = entry["pricing"] as? [String: Any],
                  let input = APIUsage.double(pricing["input"]), let output = APIUsage.double(pricing["output"]) else { return nil }
            var context = APIUsage.int(entry["contextTokens"]) ?? 0
            if let listed {
                let names = [id] + (entry["aliases"] as? [String] ?? [])
                guard let match = names.first(where: { listed[$0] != nil }) else { return nil }
                if let length = listed[match] ?? nil, length > 0 { context = length }
            }
            guard context > 0 else { return nil }
            return APIModelOffer(
                provider: .hetzner, providerModelId: id, displayName: entry["name"] as? String ?? id,
                description: entry["description"] as? String, contextTokens: context, maxCompletionTokens: nil,
                privacy: .private, capabilities: entry["capabilities"] as? [String] ?? [],
                traits: ["eu"] + (entry["type"] as? String == "embedding" ? ["embedding"] : []),
                pricing: APIPricing(input: input, output: output, cacheRead: APIUsage.double(pricing["cacheRead"]),
                                    currency: currency),
                removesAt: nil, suggestedName: ModlightModel.suggestedName(for: id))
        }
    }

    /// `{data: [{id, max_model_len?}]}` as id → context length (nil when not given).
    static func servedModels(_ data: Data) throws -> [String: Int?] {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = json["data"] as? [[String: Any]] else {
            throw HetznerError(status: 200, body: "no model list in the answer")
        }
        var out: [String: Int?] = [:]
        for entry in entries {
            if let id = entry["id"] as? String { out[id] = APIUsage.int(entry["max_model_len"]) }
        }
        return out
    }
}

/// Hetzner answered, but not with success.
public struct HetznerError: Error, Sendable, Equatable, CustomStringConvertible {
    public var status: Int
    public var body: String
    public var description: String { "Hetzner answered \(status): \(body.prefix(200))" }
}

/// What the app and the server need from a per-token provider's own API: its catalog, whether a
/// key works, and the account behind a key.
public protocol APIProviderClient: Sendable {
    func catalog() async throws -> [APIModelOffer]
    func checkKey() async -> APIKeyCheck
    func account() async throws -> APIAccount
}

extension VeniceClient: APIProviderClient {}

public enum APIProviderClients {
    /// A client for a per-token provider with `apiKey`; nil for RunPod.
    public static func client(for provider: ModelProvider, apiKey: String?,
                              transport: HTTPTransport = URLSession.shared, baseURL: URL? = nil) -> (any APIProviderClient)? {
        switch provider {
        case .runpod: nil
        case .venice: VeniceClient(apiKey: apiKey, transport: transport, baseURL: baseURL ?? VeniceClient.baseURL)
        case .hetzner: HetznerClient(apiKey: apiKey, transport: transport, baseURL: baseURL ?? HetznerClient.baseURL)
        }
    }
}
