import Foundation
@testable import ModlightEngine
import Testing

@Suite struct AccessKeysTests {
    private let a = UUID()
    private let b = UUID()

    private func key(_ id: String, token: String? = nil, models: [UUID]? = nil, revoked: Bool = false, fingerprint: String? = nil) -> ClientToken {
        var key = ClientToken(id: id, name: id, models: models, token: token)
        key.revokedAt = revoked ? .distantPast : nil
        key.fingerprint = fingerprint
        return key
    }

    @Test func aKeyRevokedElsewhereIsForgottenAndOneCreatedMeanwhileIsKept() {
        var keys = AccessKeys(known: [key("old", token: "ml-old"), key("gone", token: "ml-gone"), key("new", token: "ml-new")])
        keys.update(from: [key("old", models: [a]), key("gone", revoked: true)], asked: ["old", "gone"])
        #expect(keys.known.map(\.id) == ["old", "new"])
        #expect(keys.known[0].token == "ml-old" && keys.known[0].models == [a])
        keys.update(from: [key("old")], asked: ["old", "new"])
        #expect(keys.known.map(\.id) == ["old"])
    }

    @Test func theListShowsEveryActiveKeyAndTheTextOfTheKnownOnes() {
        let keys = AccessKeys(known: [key("one", token: "ml-1"), key("empty", token: "")])
        #expect(keys.known.count == 1)
        let merged = keys.merged(with: [key("one"), key("two"), key("three", revoked: true)])
        #expect(merged.map(\.id) == ["one", "two"] && merged.map(\.token) == ["ml-1", nil])
        #expect(keys.merged(with: []).map(\.id) == ["one"])
    }

    @Test func theChosenKeyIsUsedOnlyForModelsItMayUse() {
        let list = [key("unknown"), key("limited", token: "ml-1", models: [b]), key("all", token: "ml-2")]
        #expect(AccessKeys.choose(from: list, for: a, chosen: nil)?.id == "all")
        #expect(AccessKeys.choose(from: list, for: a, chosen: "unknown")?.id == "unknown")
        #expect(AccessKeys.choose(from: list, for: a, chosen: "limited")?.id == "all")
        #expect(AccessKeys.choose(from: [list[1]], for: a, chosen: nil) == nil)
    }

    @Test func aPastedKeyIsRecognisedByItsFingerprint() {
        // The same value as in server/test/server.test.ts.
        #expect(AccessKeys.fingerprint("ml-example") == "c26b957bf2c5")
        let list = [key("one", fingerprint: AccessKeys.fingerprint("ml-1")), key("two", revoked: true, fingerprint: AccessKeys.fingerprint("ml-2"))]
        #expect(AccessKeys.match("ml-1", in: list) == .key(key("one", token: "ml-1", fingerprint: AccessKeys.fingerprint("ml-1"))))
        #expect(AccessKeys.match("ml-2", in: list) == .unknown)
        #expect(AccessKeys.match("ml-1", in: [key("one")]) == .unsupported)
        #expect(AccessKeys.match("ml-1", in: []) == .unknown)
    }

    @Test func theyAreKeptInTheKeychainUntilTheServerIsForgotten() throws {
        let keychain = KeychainStore(service: "app.modlight.tests.\(UUID().uuidString)")
        defer { try? keychain.delete(.accessKeys(a)) }
        #expect(keychain.accessKeys(of: a) == AccessKeys())
        let keys = AccessKeys(known: [key("one", token: "ml-1", models: [b])])
        try keychain.write(keys, of: a)
        #expect(keychain.accessKeys(of: a) == keys && keychain.accessKeys(of: b).known.isEmpty)
        try keychain.write(AccessKeys(), of: a)
        #expect(!keychain.contains(.accessKeys(a)))
    }
}
