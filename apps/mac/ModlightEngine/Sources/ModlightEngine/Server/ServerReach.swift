import Foundation

/// Reading a server's state at whichever of its addresses answers: its own, or the one under
/// modlight.cloud. Either may stop working at any time (away from home, disconnected from ModLight
/// Cloud, moved to another device), so the app never depends on one alone.
public enum ServerReach {
    public enum Failure: Error, Sendable, Equatable {
        case server(ServerError)
        /// Known only by its address under modlight.cloud, and that is not this server's any more.
        case noDevice
        /// The address is this server's, but the tunnel behind it is down.
        case tunnelDown
    }

    public struct Answer: Sendable {
        public var url: URL
        public var snapshot: ServerSnapshot
    }

    /// Tries `first` (the address that answered last), then the others. `taken` are hosts that belong
    /// to another device by now: the server's token is not sent there.
    public static func read(_ entry: ServerEntry, first: URL? = nil, taken: Set<String> = [], token: String?,
                            transport: HTTPTransport = URLSession.shared) async -> Result<Answer, Failure> {
        let first = first.flatMap { entry.addresses.contains($0) ? $0 : nil } ?? entry.baseURL
        var own: Failure?
        var cloud: Failure?
        for url in [first] + entry.addresses.filter({ $0 != first }) {
            let isCloud = entry.isCloud(url)
            if isCloud, let host = url.host(), taken.contains(host) { cloud = .noDevice; continue }
            do {
                return .success(Answer(url: url, snapshot: try await ServerClient(baseURL: url, token: token, transport: transport).state()))
            } catch {
                if isCloud { cloud = failure(atCloud: error) } else { own = .server(error) }
            }
        }
        // What is wrong at its own address says more than what the cloud's address answers.
        return .failure(own ?? cloud ?? .noDevice)
    }

    private static func failure(atCloud error: ServerError) -> Failure {
        switch error {
        // 402: nobody is connected there. 404: a Mac is, and it has no /admin.
        case .refused(status: 402, _, _), .refused(status: 404, _, _): .noDevice
        case .refused(status: 502...504, _, _): .tunnelDown
        default: .server(error)
        }
    }
}
