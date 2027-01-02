import Foundation
import Testing
@testable import ModlightEngine

@Suite("Connect to ModLight Cloud")
struct CloudLinkTests {
    private static let started = #"{"secret":"s3cret-s3cret-s3cret","code":"ABCD-1234","url":"https://modlight.ai/account/connect/6f0c?lang=de","expiresIn":900,"interval":3}"#

    private func body(_ request: URLRequest) throws -> [String: String] {
        try JSONDecoder().decode([String: String].self, from: try #require(request.httpBody))
    }

    private func link(expiresAt: Date = .now.addingTimeInterval(900)) -> CloudLink {
        CloudLink(secret: "s3cret-s3cret-s3cret", code: "ABCD-1234", url: CloudLinkClient.portal, expiresAt: expiresAt, interval: 3)
    }

    @Test func startsWithTheServersName() async throws {
        let transport = FakeTransport([.status(200, Self.started)])
        let now = Date(timeIntervalSince1970: 1_000)
        let link = try await CloudLinkClient(transport: transport).start(name: "NAS", locale: "de", now: now)
        let request = try #require(await transport.requests.first)
        #expect(request.url?.absoluteString == "https://modlight.ai/account/api/v1/link/start")
        #expect(request.httpMethod == "POST")
        #expect(try body(request) == ["name": "NAS", "locale": "de"])
        #expect(link.code == "ABCD-1234")
        #expect(link.url.absoluteString == "https://modlight.ai/account/connect/6f0c?lang=de")
        #expect(link.expiresAt == now.addingTimeInterval(900))
    }

    @Test func asksForTheAddressTheUserChose() async throws {
        let transport = FakeTransport([.status(200, Self.started)])
        _ = try await CloudLinkClient(transport: transport).start(name: "NAS", locale: nil, address: URL(string: "https://blue-falcon.modlight.cloud"))
        #expect(try body(try #require(await transport.requests.first)) == ["name": "NAS", "address": "blue-falcon.modlight.cloud"])
    }

    @Test(arguments: ["", #","address":"http://blue-falcon.modlight.cloud""#, #","address":"not an address""#])
    func anOlderPortalNamesNoAddress(extra: String) async throws {
        let client = CloudLinkClient(transport: FakeTransport([.status(200, #"{"status":"approved","activationCode":"MLC-1"\#(extra)}"#)]))
        #expect(try await client.approval(for: link(), sleep: { _ in }) == CloudLinkApproval(code: "MLC-1", address: nil))
    }

    @Test(arguments: ["https://example.com/account/connect/6f0c", "http://modlight.ai/account/connect/6f0c", "file:///etc/hosts"])
    func opensOnlyThePortal(address: String) async {
        let answer = Self.started.replacingOccurrences(of: "https://modlight.ai/account/connect/6f0c?lang=de", with: address)
        let client = CloudLinkClient(transport: FakeTransport([.status(200, answer)]))
        await #expect(throws: CloudLinkError.refused(200)) { try await client.start(name: "NAS", locale: nil) }
    }

    @Test(arguments: [(429, CloudLinkError.tooMany), (404, .refused(404)), (503, .refused(503))])
    func startRefused(status: Int, expected: CloudLinkError) async {
        let client = CloudLinkClient(transport: FakeTransport([.status(status, "{}")]))
        await #expect(throws: expected) { try await client.start(name: "NAS", locale: nil) }
    }

    @Test func waitsThroughPendingAndLostConnections() async throws {
        let transport = FakeTransport([
            .status(200, #"{"status":"pending"}"#), .failure(URLError(.networkConnectionLost)), .status(502, "<html>"), .status(429, "{}"),
            .status(200, #"{"status":"approved","activationCode":"MLC-00000-00000-00000-0","address":"https://blue-falcon.modlight.cloud"}"#),
        ])
        let approval = try await CloudLinkClient(transport: transport).approval(for: link(), sleep: { _ in })
        #expect(approval == CloudLinkApproval(code: "MLC-00000-00000-00000-0", address: URL(string: "https://blue-falcon.modlight.cloud")))
        let requests = await transport.requests
        #expect(requests.count == 5)
        #expect(try body(requests[0]) == ["secret": "s3cret-s3cret-s3cret"])
    }

    @Test(arguments: [("denied", CloudLinkError.denied), ("expired", .expired), ("inactive", .inactive)])
    func ends(status: String, expected: CloudLinkError) async {
        let client = CloudLinkClient(transport: FakeTransport([.status(200, #"{"status":"\#(status)"}"#)]))
        await #expect(throws: expected) { try await client.approval(for: link(), sleep: { _ in }) }
    }

    @Test func givesUpWhenTheRequestIsOver() async {
        let transport = FakeTransport([])
        let client = CloudLinkClient(transport: transport)
        await #expect(throws: CloudLinkError.expired) { try await client.approval(for: link(expiresAt: .now.addingTimeInterval(-1)), sleep: { _ in }) }
        #expect(await transport.requests.isEmpty)
    }

    @Test func cancelling() async {
        let task = Task { try await CloudLinkClient(transport: FakeTransport([])).approval(for: link()) }
        task.cancel()
        await #expect(throws: CloudLinkError.cancelled) { try await task.value }
    }
}
