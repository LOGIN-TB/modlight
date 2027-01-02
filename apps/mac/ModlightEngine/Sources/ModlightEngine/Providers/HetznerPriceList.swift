import Foundation

/// Hetzner's models and prices as published at modlight.ai, so that a new model or price reaches the
/// app without an update. Same file as `spec/data/hetzner-models.json`; the copy bundled with the
/// engine is the fallback, and wins while it is the newer one. Read when Hetzner's catalog is needed,
/// at most once an hour; the last good download is kept in `file` for a Mac without internet.
public actor HetznerPriceList {
    /// Public, no key, nothing about the user is sent.
    public static let published = URL(string: "https://modlight.ai/data/hetzner-models.json")!

    private let file: URL?
    private let transport: HTTPTransport
    private let url: URL
    private var downloaded: Data?
    private var nextRead = Date.distantPast
    private var reading: Task<Data?, Never>?

    public init(file: URL?, transport: HTTPTransport = URLSession.shared, url: URL = HetznerPriceList.published) {
        self.file = file
        self.transport = transport
        self.url = url
        downloaded = file.flatMap { try? Data(contentsOf: $0) }
    }

    /// The list to use now. Never fails: without a usable download it is the bundled one.
    public func current(now: Date = .now) async throws -> Data {
        if let reading {
            _ = await reading.value
        } else if now >= nextRead {
            let task = Task { [transport, url] in await Self.read(url, transport) }
            reading = task
            let data = await task.value
            reading = nil
            nextRead = now.addingTimeInterval(data == nil ? 300 : 3600)
            if let data {
                downloaded = data
                if let file {
                    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? data.write(to: file, options: .atomic)
                }
            }
        }
        return Self.choose(bundled: try HetznerClient.bundledCatalog(), published: downloaded)
    }

    private static func read(_ url: URL, _ transport: HTTPTransport) async -> Data? {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await transport.send(request), (200..<300).contains(response.statusCode),
              pricedAt(data) != nil else { return nil }
        return data
    }

    // MARK: Rules (pure; shared with the server through spec/cases/api-provider.json)

    /// The published list, unless it is unusable or older than the bundled one.
    public static func choose(bundled: Data, published: Data?) -> Data {
        guard let published, let date = pricedAt(published), date >= pricedAt(bundled) ?? "" else { return bundled }
        return published
    }

    /// The day a list's prices are from, or nil when the list is not usable as a whole: costs and
    /// spending limits are counted with it, so one entry without a plausible price refuses it all.
    static func pricedAt(_ data: Data) -> String? {
        guard data.count <= 1_000_000, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let date = json["pricedAt"] as? String, date.wholeMatch(of: /[0-9]{4}-[0-9]{2}-[0-9]{2}/) != nil,
              Currency(rawValue: json["currency"] as? String ?? "") != nil,
              let models = json["models"] as? [[String: Any]], !models.isEmpty else { return nil }
        let usable = models.allSatisfy { entry in
            guard let id = entry["id"] as? String, !id.isEmpty, let context = APIUsage.int(entry["contextTokens"]), context > 0,
                  let pricing = entry["pricing"] as? [String: Any],
                  let input = APIUsage.double(pricing["input"]), input > 0, input <= 1000,
                  let output = APIUsage.double(pricing["output"]), output >= 0, output <= 1000 else { return false }
            guard let cached = pricing["cacheRead"] else { return true }
            guard let cached = APIUsage.double(cached) else { return false }
            return cached >= 0 && cached <= input
        }
        return usable ? date : nil
    }
}
