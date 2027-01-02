import CryptoKit
import Foundation

/// The access keys of one server that this Mac can show again. A server keeps only a hash of each
/// key, so a key is readable where it was created or entered, and nowhere else. Stored as one
/// keychain item per server, so forgetting the server forgets all of them.
public struct AccessKeys: Codable, Sendable, Equatable {
    /// Each with its `token`. Name and scope are from the last contact, for a server that is away.
    public private(set) var known: [ClientToken] = []

    public init(known: [ClientToken] = []) { self.known = known.filter { $0.token?.isEmpty == false } }

    public mutating func remember(_ key: ClientToken) {
        guard key.token?.isEmpty == false else { return }
        known.removeAll { $0.id == key.id }
        known.append(key)
    }

    /// Takes names and scopes from the server's list and lets go of keys it no longer accepts.
    /// `asked` are the ids known when the list was requested: one created since is not in it yet.
    public mutating func update(from list: [ClientToken], asked: Set<String>) {
        known = known.compactMap { key in
            guard let current = list.first(where: { $0.id == key.id }) else { return asked.contains(key.id) ? nil : key }
            guard current.revokedAt == nil else { return nil }
            var fresh = current
            fresh.token = key.token
            return fresh
        }
    }

    /// The server's active keys, each with its text where this Mac knows it. Without a list (a
    /// server that has not answered yet), the known ones.
    public func merged(with list: [ClientToken]) -> [ClientToken] {
        guard !list.isEmpty else { return known }
        return list.filter { $0.revokedAt == nil }.map { item in
            var item = item
            item.token = known.first { $0.id == item.id }?.token
            return item
        }
    }

    /// The key for a model: the chosen one while it may use it, else one this Mac knows, else any.
    public static func choose(from keys: [ClientToken], for model: UUID, chosen: String?) -> ClientToken? {
        let usable = keys.filter { $0.allows(model) }
        return usable.first { $0.id == chosen } ?? usable.first { $0.token != nil } ?? usable.first
    }

    /// Which of the server's keys a pasted one is. `unsupported` is a server before 0.18, whose
    /// list has no fingerprints.
    public enum Match: Equatable, Sendable { case key(ClientToken), unknown, unsupported }

    public static func match(_ pasted: String, in list: [ClientToken]) -> Match {
        let active = list.filter { $0.revokedAt == nil }
        guard active.contains(where: { $0.fingerprint != nil }) else { return active.isEmpty ? .unknown : .unsupported }
        let mark = fingerprint(pasted)
        guard var found = active.first(where: { $0.fingerprint == mark }) else { return .unknown }
        found.token = pasted
        return .key(found)
    }

    /// As in `server/src/auth/tokens.ts`: the first 12 hex digits of the key's SHA-256.
    public static func fingerprint(_ key: String) -> String {
        String(SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined().prefix(12))
    }
}

extension ClientToken {
    public func allows(_ model: UUID) -> Bool { models?.contains(model) ?? true }
}

extension KeychainStore.Item {
    /// The access keys of one server that were created or entered on this Mac.
    public static func accessKeys(_ server: UUID) -> KeychainStore.Item { .init("access-keys-\(server.uuidString)") }
}

extension KeychainStore {
    public func accessKeys(of server: UUID) -> AccessKeys {
        guard let text = try? read(.accessKeys(server)), let keys = try? JSONDecoder().decode(AccessKeys.self, from: Data(text.utf8)) else { return AccessKeys() }
        return keys
    }

    public func write(_ keys: AccessKeys, of server: UUID) throws {
        guard !keys.known.isEmpty else { return try delete(.accessKeys(server)) }
        try write(String(decoding: JSONEncoder().encode(keys), as: UTF8.self), for: .accessKeys(server))
    }
}
