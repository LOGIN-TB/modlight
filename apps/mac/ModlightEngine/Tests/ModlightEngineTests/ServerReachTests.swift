import Foundation
import Testing
@testable import ModlightEngine

/// A server with two addresses: whichever works is used, and the reason is told when none does.
@Suite("Reaching a server")
struct ServerReachTests {
    private static let own = URL(string: "http://192.168.1.5:8080")!
    private static let cloud = URL(string: "https://blue-falcon.modlight.cloud")!
    private static let state = #"{"version":"0.17.0","models":[],"runs":{},"spendByDay":{},"spend":{"todayUsd":0,"monthUsd":0},"costPerHour":0,"settings":{"heartbeatMinutes":15,"wakeWaitSeconds":600,"deleteStoppedAfterDays":3,"wakeOnRequest":true,"hostingRegion":"eu","secureCloudOnly":false,"timezone":"UTC","fallbackPriceStepPercent":50,"hasRunpodKey":false,"hasHuggingFaceToken":false}}"#

    /// Answers by host, like the network does.
    private actor Net: HTTPTransport {
        var answers: [String: (Int, String)?]
        private(set) var asked: [String] = []
        private(set) var tokens: [String?] = []
        init(_ answers: [String: (Int, String)?]) { self.answers = answers }
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let host = request.url!.host()!
            asked.append(host)
            tokens.append(request.value(forHTTPHeaderField: "Authorization"))
            guard let answer = answers[host] ?? nil else { throw URLError(.cannotConnectToHost) }
            return (Data(answer.1.utf8), HTTPURLResponse(url: request.url!, statusCode: answer.0, httpVersion: nil, headerFields: nil)!)
        }
    }

    private func read(_ entry: ServerEntry, _ net: Net, first: URL? = nil, taken: Set<String> = []) async -> Result<URL, ServerReach.Failure> {
        await ServerReach.read(entry, first: first, taken: taken, token: "mld-x", transport: net).map(\.url)
    }

    @Test func awayFromHomeTheCloudAddressTakesOverAndBack() async {
        let entry = ServerEntry(name: "NAS", baseURL: Self.own, cloudURL: Self.cloud)
        let away = Net([Self.own.host()!: nil, Self.cloud.host()!: (200, Self.state)])
        #expect(await read(entry, away) == .success(Self.cloud))
        // The one that answered goes first from then on; after a disconnect the own address is there.
        let disconnected = Net([Self.own.host()!: (200, Self.state), Self.cloud.host()!: (402, "{}")])
        #expect(await read(entry, disconnected, first: Self.cloud) == .success(Self.own))
        #expect(await disconnected.asked == [Self.cloud.host()!, Self.own.host()!])
        let home = Net([Self.own.host()!: (200, Self.state), Self.cloud.host()!: (200, Self.state)])
        #expect(await read(entry, home) == .success(Self.own))
        #expect(await home.asked.count == 1, "one request while it works")
    }

    @Test(arguments: [(402, ServerReach.Failure.noDevice), (404, .noDevice), (502, .tunnelDown), (504, .tunnelDown), (401, .server(.notPaired))])
    func knownOnlyByItsCloudAddress(status: Int, expected: ServerReach.Failure) async {
        // What "Use This Address in This App" left behind in 0.16.
        let entry = ServerEntry(name: "Test", baseURL: Self.cloud)
        #expect(entry.ownURL == nil && entry.addresses == [Self.cloud])
        #expect(await read(entry, Net([Self.cloud.host()!: (status, "{}")])) == .failure(expected))
    }

    @Test func theOwnAddressSaysMoreThanTheCloud() async {
        let entry = ServerEntry(name: "NAS", baseURL: Self.own, cloudURL: Self.cloud)
        #expect(await read(entry, Net([Self.own.host()!: (401, "{}"), Self.cloud.host()!: (402, "{}")])) == .failure(.server(.notPaired)))
        guard case .failure(.server(.unreachable)) = await read(entry, Net([Self.own.host()!: nil, Self.cloud.host()!: (402, "{}")])) else {
            Issue.record("the own address does not answer")
            return
        }
    }

    @Test func theTokenIsNotSentToTheDeviceThatHasTheAddressNow() async {
        let net = Net([Self.cloud.host()!: (200, Self.state)])
        #expect(await read(ServerEntry(name: "Test", baseURL: Self.cloud), net, taken: [Self.cloud.host()!]) == .failure(.noDevice))
        #expect(await net.asked.isEmpty)
    }

    @Test func anEntryFromBeforeStillLoads() throws {
        let old = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Test","baseURL":"https://blue-falcon.modlight.cloud","addedAt":0}"#
        let entry = try JSONDecoder().decode(ServerEntry.self, from: Data(old.utf8))
        #expect(entry.cloudURL == nil && entry.isCloud(entry.baseURL))
        #expect(!entry.isCloud(Self.own) && !ServerAddress.isCloud(URL(string: "https://modlight.cloud.example.com")!))
    }
}
