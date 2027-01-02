import Foundation
import HTTPTypes
import Hummingbird
import NIOCore
import Testing
@testable import ModlightEngine

// A Hetzner model through the gateway, against a stand-in for Hetzner's Inference API: its token,
// no Venice parameters, costs counted in euros and booked in dollars, its monthly limit counted,
// its plain-text errors mapped.

private func runFakeHetzner(port: Int, log: VeniceLog) async throws {
    let router = Router()
    router.post("/v1/chat/completions") { request, _ -> Response in
        var request = request
        let data = Data(buffer: try await request.collectBody(upTo: 1 << 20))
        let body = (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        await log.record(data, auth: request.headers[.authorization] ?? "", path: request.uri.path)
        let prompt = (body["messages"] as? [[String: Any]])?.last?["content"] as? String ?? ""
        if prompt == "limit" {
            return Response(status: .init(code: 429), headers: [.contentType: "text/plain"],
                            body: .init(byteBuffer: ByteBuffer(string: "ResourceExhausted - token limit exceeded")))
        }
        if prompt == "unknown" {
            return Response(status: .unauthorized, headers: [.contentType: "text/plain"], body: .init(byteBuffer: ByteBuffer(string: "unauthorized")))
        }
        // Hetzner sends usage with every chunk; reasoning arrives as `delta.reasoning`.
        if body["stream"] as? Bool == true {
            return Response(status: .ok, headers: [.contentType: "text/event-stream"], body: ResponseBody { writer in
                try await writer.write(ByteBuffer(string: #"data: {"choices":[{"index":0,"delta":{"reasoning":"Hmm"}}]}"# + "\n\n"))
                try await writer.write(ByteBuffer(string: #"data: {"choices":[{"index":0,"delta":{"content":"Moin"}}]}"# + "\n\n"))
                try await writer.write(ByteBuffer(string: #"data: {"choices":[],"usage":{"prompt_tokens":1000000,"completion_tokens":100000,"prompt_tokens_details":{"cached_tokens":200000}}}"# + "\n\n"))
                try await writer.write(ByteBuffer(string: "data: [DONE]\n\n"))
                try await writer.finish(nil)
            })
        }
        let answer = #"{"id":"chatcmpl-1","object":"chat.completion","choices":[{"index":0,"message":{"role":"assistant","content":"Moin"},"finish_reason":"stop"}],"usage":{"prompt_tokens":1000000,"completion_tokens":100000,"prompt_tokens_details":{"cached_tokens":200000}}}"#
        return Response(status: .ok, headers: [.contentType: "application/json"], body: .init(byteBuffer: ByteBuffer(string: answer)))
    }
    router.get("/") { _, _ in "hetzner" }
    try await Application(router: router, configuration: .init(address: .hostname("127.0.0.1", port: port))).run()
}

private func waitFor(port: Int) async throws {
    for _ in 0..<50 {
        if (try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/")!)) != nil { return }
        try await Task.sleep(for: .milliseconds(100))
    }
}

@Suite("Hetzner through the gateway", .serialized, .enabled(if: ProcessInfo.processInfo.environment["CI"] == nil,
                                                            "uses the login keychain; runs on a developer Mac"))
struct HetznerGatewayTests {
    @Test func countsInEurosAndMapsErrors() async throws {
        let keychain = KeychainStore(service: "app.modlight.tests.\(UUID().uuidString)")
        defer { for item in [KeychainStore.Item.hetznerAPIKey, .gatewayKey] { try? keychain.delete(item) } }
        try keychain.write("gw-test", for: .gatewayKey)
        try keychain.write("hetzner-token", for: .hetznerAPIKey)

        let hetznerPort = Int.random(in: 47_100...48_000)
        let gatewayPort = hetznerPort + 1000
        let stateURL = FileManager.default.temporaryDirectory.appendingPathComponent("modlight-hetzner-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: stateURL) }
        let manager = PodManager(store: StateStore(url: stateURL), keychain: keychain,
                                 apiBaseURL: { _ in URL(string: "http://127.0.0.1:\(hetznerPort)/v1")! })
        _ = try await manager.store.update {
            $0.exchangeRates = ExchangeRates(usdPerEur: 1.1, date: "2026-12-07")
            $0.settings.providerMonthlyLimits["hetzner"] = 10
        }

        let offer = try #require(try HetznerClient.offers(catalog: HetznerClient.bundledCatalog(), served: nil)
            .first { $0.providerModelId == "zai-org/GLM-5.3" })
        let model = offer.model(named: "glm")
        #expect(!model.isPod && model.provider == .hetzner && model.api?.pricing.currency == .eur)
        try await manager.save(model)

        let log = VeniceLog()
        let hetzner = Task { try await runFakeHetzner(port: hetznerPort, log: log) }
        let gateway = Task { try await LocalGateway(port: gatewayPort, manager: manager, key: { "gw-test" }).run() }
        defer { hetzner.cancel(); gateway.cancel() }
        try await waitFor(port: hetznerPort)
        try await waitFor(port: gatewayPort)

        func post(_ path: String, _ body: String) async throws -> (Int, String) {
            var r = URLRequest(url: URL(string: "http://127.0.0.1:\(gatewayPort)\(path)")!)
            r.httpMethod = "POST"
            r.setValue("Bearer gw-test", forHTTPHeaderField: "Authorization")
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = Data(body.utf8)
            let (data, response) = try await URLSession.shared.data(for: r)
            return ((response as? HTTPURLResponse)?.statusCode ?? 0, String(decoding: data, as: UTF8.self))
        }

        // Hetzner's model id and token; nothing Venice-specific in the body.
        let (plain, plainBody) = try await post("/v1/chat/completions", #"{"model":"glm","messages":[{"role":"system","content":"Agent."},{"role":"user","content":"Hi"}]}"#)
        #expect(plain == 200 && plainBody.contains("Moin"))
        #expect(await log.paths.last == "/v1/chat/completions")
        #expect(await log.authorizations.last == "Bearer hetzner-token")
        let sent = await log.last()
        #expect(sent?["model"] as? String == "zai-org/GLM-5.3")
        #expect(sent?["venice_parameters"] == nil && sent?["prompt_cache_key"] == nil)

        // 800 000 plain + 200 000 cached in, 100 000 out: 0.7876 € = 0.86636 $ at 1.10.
        try await Task.sleep(for: .milliseconds(200))
        var state = await manager.state()
        let today = ModlightState.dayKey(Date())
        let month = String(today.prefix(7))
        #expect(abs((state.spendByDay[today] ?? 0) - 0.86636) < 1e-9, "booked in dollars")
        #expect(abs(state.providerSpend(.hetzner, month: month) - 0.7876) < 1e-9, "counted in euros")
        let account = state.countedAccount(.hetzner, on: Date())
        #expect(abs((account.amount("EUR") ?? 0) - (10 - 0.7876)) < 1e-9, "what is left of the monthly limit")
        #expect(abs((account.spendableUsd(state.rates) ?? 0) - (10 - 0.7876) * 1.1) < 1e-9)

        // Claude Code: Messages are bridged, Hetzner's `reasoning` becomes a thinking block.
        let (messages, messagesBody) = try await post("/v1/messages", #"{"model":"glm","max_tokens":100,"stream":true,"messages":[{"role":"user","content":"Hi"}]}"#)
        #expect(messages == 200 && messagesBody.contains("thinking") && messagesBody.contains(#""text":"Moin""#))
        try await Task.sleep(for: .milliseconds(200))
        state = await manager.state()
        #expect(abs(state.providerSpend(.hetzner, month: month) - 2 * 0.7876) < 1e-9)

        // The token's monthly limit at Hetzner: a spending limit, not a rate limit.
        let (limit, limitBody) = try await post("/v1/chat/completions", #"{"model":"glm","messages":[{"role":"user","content":"limit"}]}"#)
        #expect(limit == 402 && limitBody.contains("provider_key_limit"))
        // 401 is a refused token or an unknown model name; the agent's own key was fine.
        let (unknown, unknownBody) = try await post("/v1/chat/completions", #"{"model":"glm","messages":[{"role":"user","content":"unknown"}]}"#)
        #expect(unknown == 502 && unknownBody.contains("provider_auth") && unknownBody.contains("case-sensitive"))

        // No legacy completions at Hetzner.
        let (legacy, _) = try await post("/v1/completions", #"{"model":"glm","prompt":"Hi"}"#)
        #expect(legacy == 404)

        // A daily limit set in euros is compared at the rate: 1.50 € = 1.65 $, and 1.73 $ were spent today.
        _ = try await manager.store.update { $0.settings.currency = .eur; $0.settings.dailyLimit = 1.5 }
        let before = await log.count
        let (limited, limitedBody) = try await post("/v1/chat/completions", #"{"model":"glm","messages":[{"role":"user","content":"Hi"}]}"#)
        #expect(limited == 429 && limitedBody.contains("spend_limit"), "1.73 $ spent is more than 1.50 € = 1.65 $")
        #expect(await log.count == before)
    }
}

@Suite("Hetzner catalog")
struct HetznerCatalogTests {
    @Test func bundledCopyMatchesTheSpec() throws {
        let spec = try Data(contentsOf: Spec.root.appendingPathComponent("data/hetzner-models.json"))
        #expect(spec == (try HetznerClient.bundledCatalog()), "copy spec/data/hetzner-models.json to Sources/ModlightEngine/Resources/hetzner-models.json")
    }

    @Test func theCatalogIsWhatHetznerServesNow() async throws {
        let list = #"{"object":"list","data":[{"id":"Qwen/Qwen4-35B-A3B"},{"id":"Example/Neu-2","max_model_len":262144}]}"#
        let client = HetznerClient(apiKey: "t", transport: FakeTransport([.status(200, list), .status(503, "try later")]))
        let offers = try await client.catalog()
        #expect(offers.map(\.providerModelId) == ["Qwen/Qwen4-35B-A3B", "Example/Neu-2"])
        #expect(offers.map(\.isUnpriced) == [false, true])
        // Hetzner unreachable: an error, not the bundled list, which may be out of date.
        await #expect(throws: HetznerError.self) { try await client.catalog() }
        // Without a token there is only the bundled one.
        #expect(try await HetznerClient(apiKey: nil, transport: FakeTransport([])).catalog().count == 6)
    }

    /// The published list with another price for GLM 5.3 and a model the app was not shipped with.
    private func published(pricedAt: String = "2099-01-01") throws -> String {
        var json = try #require(try JSONSerialization.jsonObject(with: HetznerClient.bundledCatalog()) as? [String: Any])
        var models = try #require(json["models"] as? [[String: Any]])
        models[0]["pricing"] = ["input": 0.5, "cacheRead": 0.1, "output": 2]
        models.append(["id": "Example/Neu-2", "name": "Neu 2", "contextTokens": 262_144, "pricing": ["input": 0.2, "output": 0.8]])
        json["models"] = models
        json["pricedAt"] = pricedAt
        return String(decoding: try JSONSerialization.data(withJSONObject: json), as: UTF8.self)
    }

    @Test func publishedPricesReachTheAppWithoutAnUpdate() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("modlight-prices-\(UUID())/hetzner-models.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let web = FakeTransport([.status(200, try published())])
        let list = HetznerPriceList(file: file, transport: web)
        let served = #"{"data":[{"id":"zai-org/GLM-5.3"},{"id":"Example/Neu-2"}]}"#
        let client = HetznerClient(apiKey: "secret", transport: FakeTransport([.status(200, served), .status(200, served)]), priceList: list)
        for _ in 0..<2 {
            let offers = try await client.catalog()
            #expect(offers.map(\.pricing.input) == [0.5, 0.2])
            #expect(offers.allSatisfy { !$0.isUnpriced })
        }
        // Once an hour is enough, and modlight.ai never sees the Hetzner token.
        let requests = await web.requests
        #expect(requests.count == 1 && requests[0].url == HetznerPriceList.published)
        #expect(requests[0].value(forHTTPHeaderField: "Authorization") == nil)
        // The next start without internet goes on with the last download.
        let offline = HetznerPriceList(file: file, transport: FakeTransport([]))
        #expect(try await HetznerClient(apiKey: nil, priceList: offline).catalog().count == 7)
    }

    @Test func aPriceListThatIsDownOrBrokenLeavesTheBundledOne() async throws {
        let bundled = try HetznerClient.bundledCatalog()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let web = FakeTransport([.status(404, "nope"), .status(200, "<html>"), .status(200, try published(pricedAt: "2020-01-01")), .status(200, try published())])
        let list = HetznerPriceList(file: nil, transport: web)
        #expect(try await list.current(now: now) == bundled)
        #expect(try await list.current(now: now.addingTimeInterval(60)) == bundled)
        #expect(await web.requests.count == 1, "a failure is not repeated at once")
        #expect(try await list.current(now: now.addingTimeInterval(301)) == bundled)
        #expect(try await list.current(now: now.addingTimeInterval(700)) == bundled, "older than the app's own")
        #expect(try await list.current(now: now.addingTimeInterval(4400)) != bundled)
    }

    @Test func settingsFromBeforeCurrenciesKeepDollars() throws {
        let old = #"{"dailyLimitUsd":5,"monthlyLimitUsd":50}"#
        let settings = try JSONDecoder().decode(ModlightSettings.self, from: Data(old.utf8))
        #expect(settings.currency == .usd && settings.dailyLimit == 5 && settings.providerMonthlyLimits.isEmpty)
        let written = try JSONEncoder().encode(settings)
        let again = try JSONDecoder().decode(ModlightSettings.self, from: written)
        #expect(again == settings)
    }

    @Test func switchingTheCurrencyConvertsTheLimits() {
        var settings = ModlightSettings()
        settings.currency = .usd
        settings.dailyLimit = 20
        settings.monthlyLimit = nil
        settings.switchCurrency(to: .eur, rates: ExchangeRates(usdPerEur: 1.25, date: "2026-12-07"))
        #expect(settings.currency == .eur && settings.dailyLimit == 16 && settings.monthlyLimit == nil)
        // Small limits stay at least 1, as on the server.
        settings.dailyLimit = 0.4
        settings.switchCurrency(to: .usd, rates: ExchangeRates(usdPerEur: 1.25, date: nil))
        #expect(settings.currency == .usd && settings.dailyLimit == 1)
        settings.switchCurrency(to: .usd, rates: .fallback)
        #expect(settings.dailyLimit == 1)
    }
}
