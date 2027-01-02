import Foundation

// ModLight Cloud on this Mac: what modlight.cloud answers and what is kept of it. The same contract
// as on the server (server/src/cloud/model.ts). Every field that ends up in the WireGuard
// configuration is checked tightly here, so an answer can never inject a line into it.

public enum CloudError: String, Error, Codable, Sendable, Equatable {
    /// Not a code, or one the cloud does not know.
    case invalidCode
    case subscriptionInactive
    case rateLimited
    /// The cloud no longer knows this Mac: the address was connected elsewhere or the code renewed.
    case unauthorized
    case unreachable
    case badAnswer
    /// The keys could not be stored in the keychain.
    case keychain
}

public struct CloudHub: Codable, Sendable, Equatable {
    /// `host:port`, UDP.
    public var endpoint: String
    public var publicKey: String
}

/// The address and the tunnel, as activation and every report return them.
public struct CloudConfig: Codable, Sendable, Equatable {
    public var hostname: String
    /// This Mac's own address inside the tunnel, one IPv4 `/32`.
    public var address: String
    public var hub: CloudHub
    public var keepalive: Int

    public init(hostname: String, address: String, hub: CloudHub, keepalive: Int = 25) {
        self.hostname = hostname
        self.address = address
        self.hub = hub
        self.keepalive = keepalive
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hostname = try c.decode(String.self, forKey: .hostname)
        address = try c.decode(String.self, forKey: .address)
        hub = try c.decode(CloudHub.self, forKey: .hub)
        keepalive = try c.decodeIfPresent(Int.self, forKey: .keepalive) ?? 25
        guard isSafe else {
            throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath, debugDescription: "not a tunnel configuration"))
        }
    }

    private enum CodingKeys: String, CodingKey { case hostname, address, hub, keepalive }

    /// `wholeMatch`, so not even a trailing newline gets through.
    var isSafe: Bool {
        let octet = "(25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])"
        let label = "[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?"
        return hostname.utf8.count <= 253 && Self.matches(hostname, "\(label)(\\.\(label))+")
            && Self.matches(address, "\(octet)(\\.\(octet)){3}/32")
            && Self.matches(hub.endpoint, "[A-Za-z0-9]([A-Za-z0-9.-]{0,251}[A-Za-z0-9])?:[0-9]{1,5}")
            && Self.matches(hub.publicKey, "[A-Za-z0-9+/]{42}[AEIMQUYcgkosw480]=")
            && (0...120).contains(keepalive)
    }

    static func matches(_ text: String, _ pattern: String) -> Bool {
        guard let regex = try? Regex(pattern) else { return false }
        return (try? regex.wholeMatch(in: text)) != nil
    }
}

/// POST /api/v1/activate.
struct CloudActivation: Decodable, Sendable {
    var instanceId: String
    var instanceToken: String
    var config: CloudConfig

    private enum CodingKeys: String, CodingKey { case instanceId, instanceToken }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        instanceId = try c.decode(String.self, forKey: .instanceId)
        instanceToken = try c.decode(String.self, forKey: .instanceToken)
        config = try CloudConfig(from: decoder)
        // Printable ASCII only: it goes into an Authorization header.
        guard (16...512).contains(instanceToken.utf8.count), instanceToken.utf8.allSatisfy({ (0x21...0x7e).contains($0) }) else {
            throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath, debugDescription: "not a token"))
        }
    }
}

/// POST /api/v1/instance/heartbeat.
struct CloudReport: Decodable, Sendable {
    /// The cloud itself never answers `replaced`; that is a 401.
    var status: CloudStatus.Subscription
    var config: CloudConfig

    private enum CodingKeys: String, CodingKey { case status }

    init(from decoder: Decoder) throws {
        status = try decoder.container(keyedBy: CodingKeys.self).decode(CloudStatus.Subscription.self, forKey: .status)
        config = try CloudConfig(from: decoder)
    }
}

/// What this Mac keeps of ModLight Cloud. The WireGuard key, the token for reports and the key for
/// agents from outside are in the keychain.
public struct MacCloudState: Codable, Sendable, Equatable {
    public var instanceId: String
    public var config: CloudConfig
    public var status: CloudStatus.Subscription = .active
    public var activatedAt: Date
    public var lastHeartbeatAt: Date?
    public var lastError: CloudError?
    /// The user's switch. Off: no tunnel and nothing listening for it; the address stays booked.
    public var enabled = true

    /// For the help snapshots.
    public static var sample: MacCloudState {
        MacCloudState(instanceId: "sample", config: CloudConfig(hostname: "blue-falcon.modlight.cloud", address: "10.88.0.7/32",
                                                                hub: CloudHub(endpoint: "hub.modlight.cloud:51820", publicKey: "")),
                      activatedAt: .now, lastHeartbeatAt: .now)
    }

    public var url: String { "https://\(config.hostname)" }
    /// The address agents use from anywhere, while the subscription carries it.
    public var gatewayURL: String? { status == .active || status == .grace ? url + "/v1" : nil }
}

/// What the interface shows of the tunnel.
public struct CloudTunnelStatus: Sendable, Equatable {
    public var state: CloudStatus.Tunnel = .off
    public var lastHandshakeAt: Date?
    /// Technical, in English, as the program said it.
    public var error: String?

    public init(state: CloudStatus.Tunnel = .off, lastHandshakeAt: Date? = nil, error: String? = nil) {
        self.state = state
        self.lastHandshakeAt = lastHandshakeAt
        self.error = error
    }
}

/// `MLC-XXXXX-XXXXX-XXXXX-C`, case and spaces forgiven. Nil when it cannot be a code.
public func normalizedCloudCode(_ input: String) -> String? {
    let code = input.uppercased().filter { !$0.isWhitespace }
    return CloudConfig.matches(code, "MLC(-[0-9A-Z]{1,8}){2,6}") ? code : nil
}
