import Foundation

// "Connect to ModLight Cloud": the user signs in and confirms in the browser, and the app fetches the
// activation code instead of the user copying it. The secret that fetches it stays in the app; the
// browser's address carries none. The code then goes to the server like one typed by hand.

/// A request waiting for the user's confirmation at modlight.ai.
public struct CloudLink: Sendable, Equatable {
    /// Fetches the activation code. Never shown.
    var secret: String
    /// Shown in the app and in the browser, so the user can tell it is the same request.
    public var code: String
    /// Where the user confirms.
    public var url: URL
    public var expiresAt: Date
    var interval: TimeInterval

    /// For the help snapshots.
    public static var sample: CloudLink {
        CloudLink(secret: "", code: "7K3M-Q2XD", url: CloudLinkClient.portal, expiresAt: .now.addingTimeInterval(900), interval: 3)
    }
}

/// What the portal hands out once the user has confirmed.
public struct CloudLinkApproval: Sendable, Equatable {
    public var code: String
    /// The address the user chose; nil from a portal that does not say.
    public var address: URL?
}

public enum CloudLinkError: Error, Sendable, Equatable {
    case unreachable(String)
    case tooMany
    /// Declined in the browser.
    case denied
    /// Not confirmed within 15 minutes, or the portal no longer knows the request.
    case expired
    /// Confirmed, but the subscription ended before the code was fetched.
    case inactive
    case refused(Int)
    case cancelled
}

public struct CloudLinkClient: Sendable {
    public static let portal = URL(string: "https://modlight.ai/account")!

    private let base: URL
    private let transport: HTTPTransport

    public init(base: URL = CloudLinkClient.portal, transport: HTTPTransport = URLSession.shared) {
        self.base = base
        self.transport = transport
    }

    /// Asks for a request to confirm. `name` is what the user calls the device; the page shows it.
    /// `address` is the one meant for it, when the user already said so: the page then starts with it.
    public func start(name: String, locale: String?, address: URL? = nil, now: Date = .now) async throws(CloudLinkError) -> CloudLink {
        struct Answer: Decodable { var secret: String, code: String, url: String, expiresIn: Double, interval: Double }
        var body = ["name": String(name.prefix(60))]
        if let locale { body["locale"] = locale }
        if let host = address?.host() { body["address"] = host }
        let (status, data) = try await post("link/start", body)
        guard status == 200 else { throw status == 429 ? .tooMany : .refused(status) }
        // Only a page of the portal itself is opened in the browser.
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data), let url = URL(string: answer.url),
              url.scheme == base.scheme, url.host() == base.host(), url.port == base.port else { throw .refused(status) }
        return CloudLink(secret: answer.secret, code: answer.code, url: url, expiresAt: now.addingTimeInterval(answer.expiresIn),
                         interval: min(30, max(1, answer.interval)))
    }

    /// Waits until the user has confirmed and returns the activation code, which the portal hands out once.
    /// A lost connection or a busy portal in between does not end the wait.
    public func approval(for link: CloudLink, now: @Sendable () -> Date = { .now },
                               sleep: @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) })
        async throws(CloudLinkError) -> CloudLinkApproval {
        struct Answer: Decodable { var status: String, activationCode: String?, address: String? }
        while now() < link.expiresAt {
            do { try await sleep(link.interval) } catch { throw .cancelled }
            let status: Int
            let data: Data
            do { (status, data) = try await post("link/poll", ["secret": link.secret]) } catch {
                if Task.isCancelled { throw .cancelled }
                continue
            }
            if status == 429 || status >= 500 { continue }
            guard status == 200, let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw .refused(status) }
            switch answer.status {
            case "pending": continue
            case "approved":
                guard let code = answer.activationCode else { throw .refused(status) }
                let address = answer.address.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" && $0.host() != nil ? $0 : nil }
                return CloudLinkApproval(code: code, address: address)
            case "denied": throw .denied
            case "inactive": throw .inactive
            default: throw .expired
            }
        }
        throw .expired
    }

    private func post(_ path: String, _ body: [String: String]) async throws(CloudLinkError) -> (Int, Data) {
        var request = URLRequest(url: base.appending(path: "api/v1/\(path)"))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(body)
        do {
            let (data, response) = try await transport.send(request)
            return (response.statusCode, data)
        } catch { throw .unreachable(error.localizedDescription) }
    }
}
