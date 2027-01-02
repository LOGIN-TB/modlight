import Foundation

/// Strata and Basalt: which models and cards they serve, and which version a pod gets
/// (`spec/data/engines.json`). Both are much faster than llama.cpp for these models (measured
/// 2027-01-02) but young, so a model uses one only when the user picks it.
public struct EngineCatalog: Codable, Sendable {
    public struct Engine: Codable, Sendable {
        public var image: String
        public var minCudaVersion: String
        /// Matches the GPU ids the engine runs on.
        public var cards: String
        /// Disk per byte of download: Strata writes a prepared copy beside it.
        public var diskFactor: Double
        public var env: [String: String]
    }

    public struct Model: Codable, Sendable {
        public var engine: InferenceEngine
        public var repoIds: [String]
        /// Nil: every quantisation, because the engine loads a file of its own.
        public var quants: [String]?
        /// What the engine's own file is called, e.g. `NVFP4`.
        public var variant: String?
        public var weightBytes: Double?
        public var cardBytes: Double?
        public var env: [String: String]
    }

    public var engines: [String: Engine]
    public var models: [Model]

    public static let bundled: EngineCatalog = {
        guard let url = Bundle.module.url(forResource: "engines", withExtension: "json"), let data = try? Data(contentsOf: url),
              let catalog = try? JSONDecoder().decode(EngineCatalog.self, from: data) else { return EngineCatalog(engines: [:], models: []) }
        return catalog
    }()

    public func engine(_ engine: InferenceEngine) -> Engine? { engines[engine.rawValue] }

    public func model(_ engine: InferenceEngine, repoId: String, quant: String?) -> Model? {
        models.first { entry in
            entry.engine == engine && entry.repoIds.contains { $0.caseInsensitiveCompare(repoId) == .orderedSame }
                && (entry.quants.map { quant != nil && $0.contains(quant!) } ?? true)
        }
    }

    /// The engines a user can pick for this model beside the usual one.
    public func choices(repoId: String, quant: String?) -> [InferenceEngine] {
        [.strata, .basalt].filter { model($0, repoId: repoId, quant: quant) != nil }
    }
}

public extension InferenceEngine {
    /// The engine for a format, or the user's choice where the catalog has this model for it.
    init(format: WeightFormat, choice: InferenceEngine?, repoId: String, quant: String?) {
        if let choice, EngineCatalog.bundled.model(choice, repoId: repoId, quant: quant) != nil {
            self = choice
        } else {
            self = format == .gguf ? .llamaCpp : .vllm
        }
    }

    var isExperimental: Bool { self == .strata || self == .basalt }

    var title: String {
        switch self {
        case .vllm: "vLLM"
        case .llamaCpp: "llama.cpp"
        case .strata: "Strata"
        case .basalt: "Basalt"
        }
    }
}
