import Foundation
import Testing
@testable import ModlightEngine

@Suite("Feedback")
struct FeedbackTests {
    private func body(_ transport: FakeTransport) async throws -> [String: Any] {
        let request = try #require(await transport.requests.first)
        let data = try #require(request.httpBody)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func sendsWhatWasTyped() async throws {
        let transport = FakeTransport([.status(201, #"{"id":"1"}"#)])
        try await FeedbackClient(transport: transport).send(FeedbackMessage(
            kind: .idea, message: "  A Windows app \n", email: " jane@example.com ", locale: "de", source: .server, appVersion: "0.16.0", os: "Linux"))
        let request = try #require(await transport.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://modlight.ai/account/api/v1/feedback")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        let sent = try await body(transport)
        #expect(sent["kind"] as? String == "idea")
        #expect(sent["message"] as? String == "A Windows app")
        #expect(sent["email"] as? String == "jane@example.com")
        #expect(sent["source"] as? String == "server")
        #expect(sent["locale"] as? String == "de")
    }

    @Test func withoutConsentNoDiagnosticsAndNoEmptyEmail() async throws {
        let transport = FakeTransport([.status(201, "{}")])
        try await FeedbackClient(transport: transport).send(FeedbackMessage(kind: .bug, message: "It broke", email: "  "))
        let sent = try await body(transport)
        #expect(sent["diagnostics"] == nil)
        #expect(sent["diagnosticsConsent"] as? Bool == false)
        #expect(sent["email"] == nil)
    }

    @Test func diagnosticsGoWithConsentAndStayUnderTheLimit() async throws {
        let transport = FakeTransport([.status(201, "{}")])
        try await FeedbackClient(transport: transport).send(FeedbackMessage(kind: .bug, message: "It broke", diagnostics: String(repeating: "x", count: 900_000)))
        let sent = try await body(transport)
        #expect(sent["diagnosticsConsent"] as? Bool == true)
        #expect((sent["diagnostics"] as? String)?.count == FeedbackMessage.maxDiagnostics)
    }

    @Test(arguments: [
        (429, #"{"message":"too_many_requests"}"#, FeedbackError.tooMany),
        (400, #"{"message":"invalid_request","data":{"fields":["email"]}}"#, .invalidEmail),
        (400, #"{"message":"invalid_request","data":{"fields":["message"]}}"#, .refused(400)),
        (503, "<html>", .refused(503)),
    ])
    func refusals(status: Int, answer: String, expected: FeedbackError) async {
        let client = FeedbackClient(transport: FakeTransport([.status(status, answer)]))
        await #expect(throws: expected) { try await client.send(FeedbackMessage(kind: .bug, message: "It broke")) }
    }

    @Test func offline() async {
        let client = FeedbackClient(transport: FakeTransport([.failure(URLError(.notConnectedToInternet))]))
        do {
            try await client.send(FeedbackMessage(kind: .bug, message: "It broke"))
            Issue.record("should fail")
        } catch {
            guard case .unreachable = error else { Issue.record("\(error)"); return }
        }
    }

    @Test func checksBeforeSending() {
        #expect(!FeedbackMessage.isValidMessage("  ab \n"))
        #expect(FeedbackMessage.isValidMessage("abc"))
        #expect(!FeedbackMessage.isValidMessage(String(repeating: "a", count: 20_001)))
        #expect(FeedbackMessage.isValidEmail(""))
        #expect(FeedbackMessage.isValidEmail("jane@example.co.uk"))
        #expect(!FeedbackMessage.isValidEmail("jane@example"))
        #expect(!FeedbackMessage.isValidEmail("jane"))
    }

    @Test func macDiagnosticsNameStatesButNoSecrets() {
        var state = ModlightState()
        let model = ModlightModel(name: "client-smith", repoId: "Qwen/Qwen3-8B-AWQ", format: .awq, weightBytes: 6.1e9, nativeContextTokens: nil,
                                  toolCallParser: nil, reasoningParser: nil, contextTokens: 32_768, preferredGPU: nil)
        state.models = [model]
        var run = ModelRun()
        run.phase = .failed
        run.podId = "abc123podid"
        run.lastReason = "start-failed"
        run.lastMessage = "client-smith: https://abc123podid-8000.proxy.runpod.net refused ml-0123456789abcdef"
        state.runs[model.id] = run
        state.servers = [ServerEntry(name: "Office", baseURL: URL(string: "https://office.example.com")!)]
        let text = Diagnostics.mac(state: state, version: "0.16.0 (28)", os: "macOS 26.1 arm64", keys: [.runpod], hasHuggingFaceToken: false, gateway: "running")
        #expect(text.contains("ModLight for Mac 0.16.0 (28)"))
        #expect(text.contains("RunPod yes, Venice no, Hetzner no, Hugging Face no"))
        #expect(text.contains("1. runpod, Qwen/Qwen3-8B-AWQ, awq, context 32768"))
        #expect(text.contains("Last message: <model 1>: <address> refused <key>"))
        #expect(text.contains("Servers: 1"))
        for hidden in ["client-smith", "abc123podid", "0123456789abcdef", "Office", "office.example.com"] { #expect(!text.contains(hidden)) }
    }

    @Test func anOlderServerHasNone() async {
        let transport = FakeTransport([.status(404, #"{"message":"Route GET:/admin/diagnostics not found","error":"Not Found","statusCode":404}"#)])
        let client = ServerClient(baseURL: URL(string: "https://modlight.example.com")!, token: "mld-x", transport: transport)
        do {
            _ = try await client.diagnostics()
            Issue.record("should fail")
        } catch {
            guard case .refused(404, _, _) = error else { Issue.record("\(error)"); return }
        }
    }
}
