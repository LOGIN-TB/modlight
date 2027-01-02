import Foundation

/// The cloud API at modlight.cloud, as this Mac calls it: activate with a code, report in every few
/// hours, let go of the instance. The tunnel itself never passes through here.
public struct CloudClient: Sendable {
    public static let base = URL(string: "https://modlight.cloud")!

    private let base: URL
    private let transport: HTTPTransport

    public init(base: URL = CloudClient.base, transport: HTTPTransport = URLSession.shared) {
        self.base = base
        self.transport = transport
    }

    func activate(code: String, publicKey: String, version: String) async throws(CloudError) -> CloudActivation {
        try decode(await post("activate", token: nil, ["code": code, "publicKey": publicKey, "version": version]))
    }

    func heartbeat(token: String, version: String, handshakeAt: Date?) async throws(CloudError) -> CloudReport {
        struct Body: Encodable { var version: String, handshakeAt: String? }
        return try decode(await post("instance/heartbeat", token: token,
                                     Body(version: version, handshakeAt: handshakeAt?.ISO8601Format())))
    }

    func disconnect(token: String) async throws(CloudError) {
        _ = try await post("instance/disconnect", token: token, [String: String]())
    }

    private func post(_ path: String, token: String?, _ body: some Encodable) async throws(CloudError) -> Data {
        var request = URLRequest(url: base.appending(path: "api/v1/\(path)"))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        request.httpBody = try? JSONEncoder().encode(body)
        let data: Data
        let status: Int
        do {
            let (answer, response) = try await transport.send(request)
            (data, status) = (answer, response.statusCode)
        } catch { throw .unreachable }
        switch status {
        case 200..<300: return data
        // With a token the cloud no longer knows this Mac; without one it did not take the code.
        case 401, 404: throw token == nil ? .invalidCode : .unauthorized
        case 400: throw token == nil ? .invalidCode : .badAnswer
        case 402: throw .subscriptionInactive
        case 429: throw .rateLimited
        default: throw .unreachable
        }
    }

    private func decode<T: Decodable>(_ data: Data) throws(CloudError) -> T {
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw .badAnswer }
    }
}
