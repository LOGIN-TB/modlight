import CryptoKit
import Foundation

extension KeychainStore.Item {
    /// The private half of this Mac's WireGuard key. It never leaves the Mac.
    public static let cloudWireguardKey = KeychainStore.Item("cloud-wireguard-key")
    /// What this Mac reports to modlight.cloud with.
    public static let cloudInstanceToken = KeychainStore.Item("cloud-instance-token")
    /// The key agents use from outside. The key for this Mac is not accepted there, nor this one here.
    public static let cloudGatewayKey = KeychainStore.Item("cloud-gateway-key")
}

/// ModLight Cloud on this Mac: activation with a code from modlight.ai, a listener of its own that
/// only the tunnel reaches, the tunnel kept to match, a report every six hours.
public actor MacCloud {
    static let heartbeatEvery: TimeInterval = 6 * 3600
    static let retryAfter: TimeInterval = 600
    /// Without a tunnel for this long, modlight.cloud is asked why: the address may have moved.
    static let askWhenDownFor: TimeInterval = 180

    private let store: StateStore
    private let keychain: KeychainStore
    private let client: CloudClient
    private let tunnel: CloudTunnel
    private let manager: PodManager
    private let version: String
    private let now: @Sendable () -> Date

    private var listener: Task<Void, Never>?
    /// Counts listeners, so a late word from an old one changes nothing.
    private var generation = 0
    private var port: Int?
    /// Keeps macOS from slowing ModLight down in the background while it is reachable. The Mac may
    /// still go to sleep.
    private var awake: NSObjectProtocol?
    private var lastAttempt = Date.distantPast
    /// An activation or a disconnect is under way: `tick` waits with its report.
    private var changing = false
    /// modlight.cloud was asked since ModLight started. Until then this Mac only believes that the
    /// address is its own: it may have moved while ModLight was closed.
    private var asked = false

    public init(manager: PodManager, keychain: KeychainStore, client: CloudClient = CloudClient(), tunnel: CloudTunnel,
                version: String, now: @escaping @Sendable () -> Date = { .now }) {
        self.store = manager.store
        self.keychain = keychain
        self.client = client
        self.tunnel = tunnel
        self.manager = manager
        self.version = version
        self.now = now
    }

    public func tunnelStatus() async -> CloudTunnelStatus { await tunnel.status() }

    /// For tests: where the listener for the tunnel answers on this Mac.
    var listenerPort: Int? { port }

    /// Activates with a code: a new key pair, the public half to the cloud, the answer stored. A Mac
    /// already activated is activated again; a failure keeps the old state untouched.
    public func activate(code input: String) async throws(CloudError) {
        guard let code = normalizedCloudCode(input) else { throw .invalidCode }
        changing = true
        defer { changing = false }
        let old = (host: await store.current().cloud?.config.hostname, token: try? keychain.read(.cloudInstanceToken))
        let pair = Curve25519.KeyAgreement.PrivateKey()
        let answer = try await client.activate(code: code, publicKey: pair.publicKey.rawRepresentation.base64EncodedString(), version: version)
        do {
            try keychain.write(pair.rawRepresentation.base64EncodedString(), for: .cloudWireguardKey)
            try keychain.write(answer.instanceToken, for: .cloudInstanceToken)
            if !keychain.contains(.cloudGatewayKey) { try keychain.write("ml-" + PodManager.randomKey(), for: .cloudGatewayKey) }
        } catch { throw .keychain }
        let t = now()
        let state = MacCloudState(instanceId: answer.instanceId, config: answer.config, activatedAt: t, lastHeartbeatAt: t)
        _ = try? await store.update { $0.cloud = state }
        asked = true
        await reconcile()
        // At another address now: the one before is free again, instead of waiting for a Mac that left.
        if let token = old.token, let host = old.host, host != answer.config.hostname { try? await client.disconnect(token: token) }
    }

    /// Lets go of the address: the tunnel stops at once, the cloud is told if it answers, the keys go.
    public func disconnect() async {
        changing = true
        defer { changing = false }
        let token = try? keychain.read(.cloudInstanceToken)
        _ = try? await store.update { $0.cloud = nil }
        await reconcile()
        // Before the call: a new activation may already write its own while the cloud is slow.
        for item in [KeychainStore.Item.cloudWireguardKey, .cloudInstanceToken, .cloudGatewayKey] { try? keychain.delete(item) }
        if let token { try? await client.disconnect(token: token) }
    }

    public func setEnabled(_ on: Bool) async {
        _ = try? await store.update { $0.cloud?.enabled = on }
        await reconcile()
    }

    /// A new key for agents from outside; the old one stops working at once.
    public func renewGatewayKey() throws {
        try keychain.write("ml-" + PodManager.randomKey(), for: .cloudGatewayKey)
    }

    /// Every few seconds: listener and tunnel to match the stored state, and the report when due.
    public func tick() async {
        guard !changing else { return }
        await reconcile()
        guard let state = await store.current().cloud, state.status != .replaced else { return }
        let t = now()
        let down = state.enabled ? await tunnel.status().state != .connected : false
        let due = t.timeIntervalSince(state.lastHeartbeatAt ?? .distantPast) >= (down ? Self.askWhenDownFor : Self.heartbeatEvery)
        guard !asked || due, t.timeIntervalSince(lastAttempt) >= Self.retryAfter else { return }
        lastAttempt = t
        await heartbeat()
    }

    /// Another device took this Mac's address a moment ago: modlight.cloud confirms it, so this Mac
    /// stops claiming it.
    public func askNow() async {
        guard !changing, await store.current().cloud?.status != .replaced else { return }
        await heartbeat()
    }

    func heartbeat() async {
        guard let before = await store.current().cloud, let token = try? keychain.read(.cloudInstanceToken) else { return }
        asked = true
        let change: @Sendable (inout MacCloudState) -> Void
        do {
            let report = try await client.heartbeat(token: token, version: version, handshakeAt: await tunnel.status().lastHandshakeAt)
            let t = now()
            change = { $0.status = report.status; $0.config = report.config; $0.lastHeartbeatAt = t; $0.lastError = nil }
        } catch {
            // Unreachable for now: the tunnel keeps running, the next try is in ten minutes.
            change = { $0.lastError = error; if error == .unauthorized { $0.status = .replaced } }
        }
        _ = try? await store.update {
            // Connected anew or disconnected meanwhile: this answer is about the old address.
            guard var state = $0.cloud, state.instanceId == before.instanceId else { return }
            change(&state)
            $0.cloud = state
        }
        await reconcile()
    }

    /// Starts, changes or stops listener and tunnel to match the stored state. The tunnel runs only
    /// while the listener does, so it never forwards to a port that is not ModLight's.
    func reconcile() async {
        guard let state = await store.current().cloud, state.enabled, state.gatewayURL != nil,
              let privateKey = try? keychain.read(.cloudWireguardKey) else {
            await tunnel.stop()
            stopListener()
            return
        }
        if listener == nil { startListener() }
        if let port {
            await tunnel.start(Wireproxy.config(privateKey: privateKey, state.config, targetPort: port))
        } else {
            await tunnel.stop()
        }
    }

    private func startListener() {
        generation += 1
        awake = awake ?? ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Reachable through ModLight Cloud")
        let mine = generation
        let keychain = keychain
        // Port 0: the system picks a free one. Only the tunnel needs to know it.
        let gateway = LocalGateway(port: 0, access: .cloud, manager: manager, key: { try? keychain.read(.cloudGatewayKey) })
        listener = Task { [weak self] in
            try? await gateway.run(onReady: { [weak self] port in Task { [weak self] in await self?.listening(mine, on: port) } })
            await self?.listenerEnded(mine)
        }
    }

    private func stopListener() {
        generation += 1
        awake.map(ProcessInfo.processInfo.endActivity)
        awake = nil
        listener?.cancel()
        listener = nil
        port = nil
    }

    private func listening(_ which: Int, on port: Int) async {
        guard which == generation else { return }
        self.port = port
        await reconcile()
    }

    /// It stopped by itself: the tunnel goes first, the next `tick` starts both again.
    private func listenerEnded(_ which: Int) async {
        guard which == generation else { return }
        port = nil
        await tunnel.stop()
        if which == generation { listener = nil }
    }
}
