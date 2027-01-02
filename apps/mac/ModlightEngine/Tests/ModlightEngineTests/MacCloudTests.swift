import CryptoKit
import Foundation
import Testing
@testable import ModlightEngine

private let hubKey = Data(repeating: 7, count: 32).base64EncodedString()

private func activationAnswer(hostname: String = "blue-falcon.modlight.cloud", address: String = "10.88.0.7/32",
                              endpoint: String = "hub.modlight.cloud:51820", publicKey: String = hubKey) -> String {
    #"{"instanceId":"inst-1","instanceToken":"mlt-xxxxxxxxxxxxxxxxxxxx","hostname":"\#(hostname)","address":"\#(address)","hub":{"endpoint":"\#(endpoint)","publicKey":"\#(publicKey)"},"keepalive":25}"#
}

@Suite("ModLight Cloud on this Mac: pieces")
struct MacCloudPieceTests {
    @Test func codesAreForgivenCaseAndSpaces() {
        #expect(normalizedCloudCode(" mlc-ab12c-de34f-gh56j-k ") == "MLC-AB12C-DE34F-GH56J-K")
        for wrong in ["", "MLC", "ABC-12345-12345", "MLC-AB12C", "MLC-AB12C-DE34F;rm"] { #expect(normalizedCloudCode(wrong) == nil, "\(wrong)") }
    }

    @Test func anAnswerCannotBringALineIntoTheConfiguration() throws {
        _ = try JSONDecoder().decode(CloudActivation.self, from: Data(activationAnswer().utf8))
        for wrong in [activationAnswer(hostname: "a"), activationAnswer(hostname: #"a.b\nX = 1"#), activationAnswer(address: "10.88.0.7/24"),
                      activationAnswer(address: #"10.88.0.7/32\n"#), activationAnswer(endpoint: #"hub:1\n[Socks5]"#),
                      activationAnswer(endpoint: "hub.modlight.cloud"), activationAnswer(publicKey: "short"),
                      activationAnswer().replacingOccurrences(of: "mlt-xxxx", with: #"mlt\n-xxx"#)] {
            #expect(throws: DecodingError.self, "\(wrong)") { try JSONDecoder().decode(CloudActivation.self, from: Data(wrong.utf8)) }
        }
    }

    @Test func theConfigurationForwardsOnlyToThisListener() throws {
        let answer = try JSONDecoder().decode(CloudActivation.self, from: Data(activationAnswer().utf8))
        let text = Wireproxy.config(privateKey: "PRIV", answer.config, targetPort: 50123)
        #expect(text.contains("Address = 10.88.0.7/32\n") && text.contains("Endpoint = hub.modlight.cloud:51820\n"))
        #expect(text.contains("[TCPServerTunnel]\nListenPort = 8080\nTarget = 127.0.0.1:50123\n"))
        #expect(text.components(separatedBy: "[").count == 4, "three sections, no proxy into the network")
    }

    @Test func theNewestHandshakeCounts() {
        #expect(Wireproxy.lastHandshake("private_key=REDACTED\nlast_handshake_time_sec=0\n") == nil)
        #expect(Wireproxy.lastHandshake("last_handshake_time_sec=100\nx=1\nlast_handshake_time_sec=250\nlast_handshake_time_nsec=9\n")
                == Date(timeIntervalSince1970: 250))
    }

    @Test(arguments: [(401, CloudError.invalidCode), (400, .invalidCode), (402, .subscriptionInactive), (429, .rateLimited), (500, .unreachable), (200, .badAnswer)])
    func activationSaysWhatWentWrong(status: Int, expected: CloudError) async {
        let client = CloudClient(transport: FakeTransport([.status(status, "{}")]))
        await #expect(throws: expected) { try await client.activate(code: "MLC-A-B", publicKey: hubKey, version: "1") }
    }

    @Test func aReportCarriesTheTokenAndAnUnknownOneMeansConnectedElsewhere() async throws {
        let transport = FakeTransport([.status(200, activationAnswer().replacingOccurrences(of: "{\"instanceId\"", with: "{\"status\":\"grace\",\"instanceId\"")), .status(401, "{}"), .failure(URLError(.notConnectedToInternet))])
        let client = CloudClient(transport: transport)
        let report = try await client.heartbeat(token: "tok", version: "0.17.0", handshakeAt: Date(timeIntervalSince1970: 0))
        #expect(report.status == .grace && report.config.hostname == "blue-falcon.modlight.cloud")
        let request = try #require(await transport.requests.first)
        #expect(request.url?.absoluteString == "https://modlight.cloud/api/v1/instance/heartbeat")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer tok")
        #expect(String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains(#""handshakeAt":"1970-01-01T00:00:00Z""#))
        await #expect(throws: CloudError.unauthorized) { try await client.heartbeat(token: "tok", version: "1", handshakeAt: nil) }
        await #expect(throws: CloudError.unreachable) { try await client.heartbeat(token: "tok", version: "1", handshakeAt: nil) }
    }

    /// Keys in the login keychain, so only on a developer Mac.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CI"] == nil))
    func anotherAddressFreesTheOldOneAndALostTunnelAsksSoon() async throws {
        let keychain = KeychainStore(service: "app.modlight.tests.\(UUID().uuidString)")
        let folder = FileManager.default.temporaryDirectory.appending(path: "modlight-move-\(UUID())")
        defer {
            for item in [KeychainStore.Item.cloudGatewayKey, .cloudInstanceToken, .cloudWireguardKey] { try? keychain.delete(item) }
            try? FileManager.default.removeItem(at: folder)
        }
        final class Clock: @unchecked Sendable { var now = Date(timeIntervalSince1970: 1_800_000_000) }
        let clock = Clock()
        let second = activationAnswer(hostname: "wise-lynx.modlight.cloud").replacingOccurrences(of: "mlt-xxxx", with: "mlt-yyyy")
        let api = FakeTransport([.status(200, activationAnswer()), .status(200, second), .status(204, ""), .status(401, "{}"), .status(401, "{}"), .status(401, "{}")])
        let manager = PodManager(store: StateStore(url: folder.appending(path: "state.json")), keychain: keychain, transport: FakeTransport([]))
        // A program that never gets a handshake: the tunnel stays down.
        let cloud = MacCloud(manager: manager, keychain: keychain, client: CloudClient(transport: api),
                             tunnel: CloudTunnel(program: ["/bin/sh", "-c", "sleep 30"]), version: "0.17.0", now: { clock.now })
        try await cloud.activate(code: "MLC-AB12C-DE34F-GH56J-K")
        try await cloud.activate(code: "MLC-AB12C-DE34F-GH56J-K")
        #expect(await manager.state().cloud?.config.hostname == "wise-lynx.modlight.cloud")
        let freed = try #require(await api.requests.last)
        #expect(freed.url?.path() == "/api/v1/instance/disconnect")
        #expect(freed.value(forHTTPHeaderField: "Authorization") == "Bearer mlt-xxxxxxxxxxxxxxxxxxxx", "the old address, not the new one")

        await cloud.tick()
        #expect(await api.requests.count == 3, "just connected: give the tunnel its time")
        clock.now += 200
        await cloud.tick()
        #expect(await manager.state().cloud?.status == .replaced, "told within minutes, not after six hours")
        #expect(await api.requests.count == 4)

        // ModLight starts again after the address moved meanwhile: the first look asks at once.
        _ = try await manager.store.update { $0.cloud?.status = .active; $0.cloud?.lastHeartbeatAt = clock.now }
        let again = MacCloud(manager: manager, keychain: keychain, client: CloudClient(transport: api),
                             tunnel: CloudTunnel(program: ["/bin/sh", "-c", "sleep 30"]), version: "0.17.0", now: { clock.now })
        await again.tick()
        #expect(await manager.state().cloud?.status == .replaced, "asked when it starts")
        // And at once when the app sees the address at another device.
        _ = try await manager.store.update { $0.cloud?.status = .active }
        await again.askNow()
        #expect(await manager.state().cloud?.status == .replaced)
        await again.askNow()
        #expect(await api.requests.count == 6, "known: nothing left to ask")
        await again.setEnabled(false)
        await cloud.setEnabled(false)
    }

    @Test func aStateFileFromBeforeStillLoadsAndOffIsTheDefault() throws {
        let old = try JSONDecoder().decode(ModlightState.self, from: Data(#"{"settings":{"allowLAN":true}}"#.utf8))
        #expect(old.cloud == nil && old.settings.cloudMayStartPods == false && old.settings.allowLAN)
        let broken = try JSONDecoder().decode(ModlightState.self, from: Data(#"{"cloud":{"instanceId":1},"deviceTag":"kept"}"#.utf8))
        #expect(broken.cloud == nil && broken.deviceTag == "kept")
    }

    // MARK: The program

    private func wait(_ seconds: Double = 10, until done: () async -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if await done() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return await done()
    }

    @Test func aProgramThatFailsIsReportedAndTriedAgain() async {
        let tunnel = CloudTunnel(program: ["/bin/sh", "-c", "echo peer endpoint could not be resolved >&2; exit 3"])
        await tunnel.start("x")
        #expect(await wait { await tunnel.status().state == .error })
        let error = await tunnel.status().error
        #expect(error?.contains("exit 3") == true && error?.contains("could not be resolved") == true, "\(error ?? "-")")
        await tunnel.stop()
        #expect(await tunnel.status() == CloudTunnelStatus())
    }

    /// Ending the guard's input is what happens to it when ModLight crashes.
    @Test func theProgramEndsWithModLight() async throws {
        let marker = "77\(Int.random(in: 100_000...999_999))"
        func running() -> Bool {
            let pgrep = Process()
            pgrep.executableURL = URL(filePath: "/usr/bin/pgrep")
            pgrep.arguments = ["-f", "^/bin/sleep \(marker)$"]
            pgrep.standardOutput = FileHandle.nullDevice
            try? pgrep.run()
            pgrep.waitUntilExit()
            return pgrep.terminationStatus == 0
        }
        let guarded = Process()
        let lifeline = Pipe()
        guarded.executableURL = URL(filePath: "/bin/sh")
        guarded.arguments = ["-c", Wireproxy.guardScript, "wireproxy", "/bin/sleep", marker]
        guarded.standardInput = lifeline
        try guarded.run()
        #expect(await wait { running() })
        try lifeline.fileHandleForWriting.close()
        #expect(await wait { !running() && !guarded.isRunning })
    }
}

/// The whole way from a request at the hub to a model on this Mac, with the real wireproxy at both
/// ends and nothing outside this Mac. Needs tools/wireproxy.sh and the login keychain.
private let wireproxy = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../Vendor/wireproxy").standardizedFileURL.path

@Suite("ModLight Cloud on this Mac: through the tunnel", .serialized,
       .enabled(if: ProcessInfo.processInfo.environment["CI"] == nil && FileManager.default.isExecutableFile(atPath: wireproxy),
                "uses the login keychain and wireproxy; runs on a developer Mac"))
struct MacCloudTunnelTests {
    /// modlight.cloud's API: remembers the Mac's public key and answers with the test's own hub.
    actor FakeCloud: HTTPTransport {
        let hubPort: Int, hubPublicKey: String
        var macPublicKey: String?
        var paths: [String] = []
        var heartbeat = 200
        init(hubPort: Int, hubPublicKey: String) { self.hubPort = hubPort; self.hubPublicKey = hubPublicKey }
        func set(heartbeat: Int) { self.heartbeat = heartbeat }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let path = request.url!.path()
            paths.append(path)
            let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any]
            var (status, text) = (200, activationAnswer(endpoint: "127.0.0.1:\(hubPort)", publicKey: hubPublicKey))
            switch path {
            case "/api/v1/activate": macPublicKey = body?["publicKey"] as? String
            case "/api/v1/instance/heartbeat":
                status = heartbeat
                text = text.replacingOccurrences(of: "{\"instanceId\"", with: "{\"status\":\"active\",\"instanceId\"")
            default: (status, text) = (204, "")
            }
            return (Data(text.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    private func wait(_ seconds: Double = 20, until done: () async -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if await done() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return await done()
    }

    @Test func aRequestFromOutsideReachesAModelAndNothingElse() async throws {
        let keychain = KeychainStore(service: "app.modlight.tests.\(UUID().uuidString)")
        let items = [KeychainStore.Item.runpodAPIKey, .gatewayKey, .cloudGatewayKey, .cloudInstanceToken, .cloudWireguardKey]
        try keychain.write("rp-test", for: .runpodAPIKey)
        try keychain.write("gw-local", for: .gatewayKey)
        let folder = FileManager.default.temporaryDirectory.appending(path: "modlight-hub-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let m = ModlightModel(name: "coder", repoId: "o/coder-AWQ", format: .awq, weightBytes: 19e9, nativeContextTokens: 262_144,
                              toolCallParser: nil, reasoningParser: nil, contextTokens: 32_768, keepDisk: true)
        defer { for item in items + [.podKey(m.id)] { try? keychain.delete(item) }; try? FileManager.default.removeItem(at: folder) }

        let enginePort = try #require(Wireproxy.freePort())
        let fake = FakeRunPod(catalog: PodLifecycleTests.catalog)
        let manager = PodManager(store: StateStore(url: folder.appending(path: "state.json")), keychain: keychain, transport: fake,
                                 podURL: { _, port in URL(string: "http://127.0.0.1:\(enginePort)\(port == PodPlan.watchdogPort ? "/wd" : "")")! })
        try await manager.save(m)
        let engine = Task { try await runFakeEngine(port: enginePort, podKey: { try? keychain.read(.podKey(m.id)) }) }
        defer { engine.cancel() }

        // Connect this Mac with a code.
        let hubPrivate = Curve25519.KeyAgreement.PrivateKey()
        let hubPort = Int.random(in: 52_000...58_000)
        let api = FakeCloud(hubPort: hubPort, hubPublicKey: hubPrivate.publicKey.rawRepresentation.base64EncodedString())
        let tunnel = CloudTunnel(program: [wireproxy], pollInterval: .milliseconds(300))
        let cloud = MacCloud(manager: manager, keychain: keychain, client: CloudClient(transport: api), tunnel: tunnel, version: "0.17.0")
        try await cloud.activate(code: "mlc-ab12c-de34f-gh56j-k")
        let macKey = try #require(await api.macPublicKey)

        // The hub: wireproxy the other way round, a port on this Mac that leads into the tunnel.
        let entry = try #require(Wireproxy.freePort())
        let config = folder.appending(path: "hub.conf")
        try Data("""
        [Interface]
        PrivateKey = \(hubPrivate.rawRepresentation.base64EncodedString())
        Address = 10.88.0.1/32
        ListenPort = \(hubPort)

        [Peer]
        PublicKey = \(macKey)
        AllowedIPs = 10.88.0.7/32

        [TCPClientTunnel]
        BindAddress = 127.0.0.1:\(entry)
        Target = 10.88.0.7:8080

        """.utf8).write(to: config)
        let hub = Process()
        hub.executableURL = URL(filePath: wireproxy)
        hub.arguments = ["-s", "-c", config.path]
        try hub.run()
        defer { hub.terminate() }
        let connected = await wait { await cloud.tunnelStatus().state == .connected }
        let seen = await cloud.tunnelStatus()
        #expect(connected, "\(seen)")

        func call(_ path: String, key: String?, body: String? = nil, port: Int? = nil) async -> (Int, String) {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port ?? entry)\(path)")!)
            request.timeoutInterval = 20
            if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
            if let body { request.httpMethod = "POST"; request.httpBody = Data(body.utf8) }
            guard let (data, response) = try? await URLSession.shared.data(for: request) else { return (0, "") }
            return ((response as? HTTPURLResponse)?.statusCode ?? 0, String(decoding: data, as: UTF8.self))
        }
        let outside = try #require(try keychain.read(.cloudGatewayKey))
        let chat = #"{"model":"coder","stream":true,"messages":[{"role":"user","content":"Hi"}]}"#

        // Its own key only; no address of this Mac given away without one.
        #expect(await call("/v1/models", key: outside).0 == 200)
        #expect(await call("/v1/models", key: "gw-local").0 == 401, "the key for this Mac does not work from outside")
        #expect(await call("/v1/models", key: nil).0 == 401)
        let root = await call("/", key: nil)
        #expect(root.0 == 200 && !root.1.contains("127.0.0.1"))
        #expect(await call("/admin/state", key: outside).0 == 404)

        // A stopped pod stays stopped until the user allows starts from outside.
        let refused = await call("/v1/chat/completions", key: outside, body: chat)
        #expect(refused.0 == 503 && refused.1.contains("from outside"), "\(refused)")
        #expect(await fake.created == 0)
        _ = try await manager.store.update { $0.settings.cloudMayStartPods = true }
        let answer = await call("/v1/chat/completions", key: outside, body: chat)
        #expect(answer.0 == 200 && answer.1.contains(#""content":"Hal""#) && answer.1.contains("[DONE]"), "\(answer)")
        #expect(await fake.created == 1)

        // A new key takes effect at once.
        try await cloud.renewGatewayKey()
        #expect(await call("/v1/models", key: outside).0 == 401)
        let renewed = try #require(try keychain.read(.cloudGatewayKey))
        #expect(await call("/v1/models", key: renewed).0 == 200)

        // Killed from outside: it comes back by itself.
        let killed = try #require(await tunnel.processID)
        kill(killed, SIGTERM)
        #expect(await wait { let id = await tunnel.processID; return id != nil && id != killed })
        #expect(await wait { await call("/v1/models", key: renewed).0 == 200 })

        // Switched off: neither the tunnel nor the listener is left.
        let port = try #require(await cloud.listenerPort)
        await cloud.setEnabled(false)
        #expect(await cloud.tunnelStatus().state == .off)
        #expect(await wait { await call("/", key: nil, port: port).0 == 0 }, "nothing listens any more")
        await cloud.setEnabled(true)
        #expect(await wait { await call("/v1/models", key: renewed).0 == 200 })

        // Connected elsewhere: the tunnel ends, and the state says why.
        await api.set(heartbeat: 401)
        await cloud.heartbeat()
        #expect(await manager.state().cloud?.status == .replaced)
        #expect(await manager.state().cloud?.gatewayURL == nil)
        #expect(await cloud.tunnelStatus().state == .off)

        await cloud.disconnect()
        #expect(await manager.state().cloud == nil)
        #expect(await api.paths.last == "/api/v1/instance/disconnect")
        #expect(!keychain.contains(.cloudWireguardKey) && !keychain.contains(.cloudInstanceToken) && !keychain.contains(.cloudGatewayKey))
    }
}
