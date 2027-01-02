import AppKit
import Observation
import ModlightEngine

/// Where a model lives and runs: this Mac, or one of the Modlight servers the app controls.
enum Source: Hashable, Sendable {
    case local
    case server(UUID)
}

/// What the app knows about one server: its entry, the last state it reported and whether it
/// answers. Polled every few seconds while the app runs.
@MainActor
@Observable
final class ServerMirror: Identifiable {
    enum Status: Equatable {
        case connecting
        case online
        case unreachable(String)
        /// Known only by its address under modlight.cloud, which is not this server's (any more).
        case noDevice
        /// At its address under modlight.cloud, but its tunnel there is down.
        case tunnelDown
        /// The server refused this app's device token (revoked, or the server was reset).
        case notPaired
    }

    var entry: ServerEntry {
        didSet { if !entry.addresses.contains(reachedAt) { reachedAt = entry.baseURL } }
    }
    /// The address that answered last. The app changes over by itself when it stops answering.
    private(set) var reachedAt: URL
    var viaCloud: Bool { entry.isCloud(reachedAt) }
    /// Hosts under modlight.cloud that other devices of this app have now.
    fileprivate var taken: Set<String> = []
    private(set) var snapshot: ServerSnapshot?
    private(set) var status: Status = .connecting
    private(set) var lastContact: Date?
    var tokens: [ClientToken] = []
    /// The access keys this Mac can show, from the keychain.
    fileprivate(set) var knownKeys = AccessKeys()
    /// The active access keys, with their text where this Mac knows it.
    var accessKeys: [ClientToken] { knownKeys.merged(with: tokens) }
    /// "Connect to ModLight Cloud" under way. Kept here so it goes on while another page is open.
    fileprivate(set) var cloudLink: CloudLinkProgress?
    fileprivate var cloudLinkTask: Task<Void, Never>?

    nonisolated var id: UUID { entryID }
    private let entryID: UUID

    init(entry: ServerEntry) {
        self.entry = entry
        self.reachedAt = entry.baseURL
        self.entryID = entry.id
    }

    func client(_ keychain: KeychainStore) -> ServerClient {
        ServerClient(baseURL: reachedAt, token: try? keychain.read(.serverToken(entry.id)))
    }

    func refresh(_ keychain: KeychainStore) async {
        let asked = entry
        let answer = await ServerReach.read(asked, first: reachedAt, taken: taken, token: try? keychain.read(.serverToken(entry.id)))
        // Its addresses changed meanwhile: this answer is about the old ones.
        guard asked.addresses == entry.addresses else { return }
        switch answer {
        case .success(let answer):
            reachedAt = answer.url
            snapshot = answer.snapshot
            status = .online
            lastContact = .now
        case .failure(.server(.notPaired)): status = .notPaired
        case .failure(.server(let error)): status = .unreachable(Describe.serverError(error))
        case .failure(.noDevice): status = .noDevice
        case .failure(.tunnelDown): status = .tunnelDown
        }
    }

    /// Reaches it at its own address, if that answers: before the one under modlight.cloud goes.
    fileprivate func leaveCloudAddress(_ keychain: KeychainStore) async -> Bool {
        guard viaCloud else { return true }
        guard let own = entry.ownURL,
              let state = try? await ServerClient(baseURL: own, token: try? keychain.read(.serverToken(entry.id))).state() else { return false }
        (reachedAt, snapshot) = (own, state)
        return true
    }

    func showCloudForSnapshots(_ cloud: CloudStatus, link: CloudLinkProgress?, status: Status = .online) {
        snapshot?.cloud = cloud
        cloudLink = link
        self.status = status
    }

    /// Sample data for the help snapshots; never used against a real server.
    func showForSnapshots(_ sample: ServerSnapshot, tokens: [ClientToken], known: [ClientToken] = []) {
        snapshot = sample
        self.tokens = tokens
        knownKeys = AccessKeys(known: known)
        status = .online
    }

    func run(_ id: UUID) -> ModelRun { snapshot?.run(id) ?? ModelRun() }
    var models: [ModlightModel] { snapshot?.models ?? [] }
    var canStart: Bool { status == .online && snapshot?.settings.hasRunpodKey == true }
    /// The server has a key for a per-token provider, so that provider's models can be added there.
    func accepts(_ provider: ModelProvider) -> Bool { status == .online && snapshot?.settings.hasKey(provider) == true }
    var acceptsAnyAPI: Bool { ModelProvider.apiProviders.contains(where: accepts) }
}

enum CloudLinkProgress: Equatable {
    case starting
    /// The user confirms in the browser.
    case waiting(CloudLink)
    /// Confirmed; the device is activating.
    case activating
    /// Confirmed, but this app cannot reach the server: the user runs this code on it.
    case onServer(code: String)
    case failed(String)
}

extension AppModel {
    // MARK: ModLight Cloud

    /// Connects a server to ModLight Cloud: opens the browser to sign in and confirm, waits for that,
    /// and activates the server with the code it gets. A server this app cannot reach is no obstacle:
    /// the user then gets a command to run on it. `address` is the one to use, e.g. when it moves here.
    func connectCloud(_ id: UUID, address: URL? = nil) {
        guard let server = server(id) else { return }
        server.cloudLinkTask?.cancel()
        server.cloudLinkTask = linkCloud(name: server.entry.name, address: address ?? lastCloudAddress(.server(id)),
                                         progress: { server.cloudLink = $0 }) { [weak self] approval in
            guard let self else { return nil }
            if server.status != .online {
                await rememberCloudAddress(approval.address, of: id)
                return .onServer(code: approval.code)
            }
            if let problem = await activateCloud(id, code: approval.code, address: approval.address) { return .failed(problem) }
            return nil
        }
    }

    /// Activates a server this app reaches. Returns what went wrong.
    func activateCloud(_ id: UUID, code: String, address: URL? = nil) async -> String? {
        guard let server = server(id) else { return nil }
        do {
            _ = try await server.client(keychain).activateCloud(code: code)
        } catch {
            // Reached through the very tunnel that changes with this: the answer may be lost with it.
            guard server.viaCloud, address != nil, Self.lostWithTheTunnel(error) else { return Describe.serverError(error) }
        }
        await rememberCloudAddress(address, of: id)
        await refreshServer(id)
        return nil
    }

    private static func lostWithTheTunnel(_ error: ServerError) -> Bool {
        switch error {
        case .unreachable, .refused(status: 402, _, _), .refused(status: 502...504, _, _): true
        default: false
        }
    }

    enum CloudDisconnect: Equatable {
        case done
        /// This app would lose the server: it knows no other address that answers.
        case onlyWay
        case failed(String)
    }

    /// Lets go of a server's address under modlight.cloud. When this app uses it too, it changes
    /// over to the server's own address first; without one it asks (`onlyWay`) unless `anyway`.
    func disconnectCloud(_ id: UUID, anyway: Bool = false) async -> CloudDisconnect {
        guard let server = server(id) else { return .done }
        if !(await server.leaveCloudAddress(keychain)), !anyway { return .onlyWay }
        do {
            try await server.client(keychain).disconnectCloud()
        } catch {
            guard server.viaCloud, Self.lostWithTheTunnel(error) else { return .failed(Describe.serverError(error)) }
        }
        cancelCloudLink(id)
        await refreshServer(id)
        return .done
    }

    // MARK: Which device has which address

    /// A device's address under modlight.cloud, while its subscription carries it.
    private func cloudHold(_ source: Source) -> (host: String, since: Date)? {
        let url: String?, since: Date?
        switch source {
        case .local: (url, since) = (state.cloud?.gatewayURL == nil ? nil : state.cloud?.url, state.cloud?.activatedAt)
        case .server(let id): (url, since) = (server(id)?.snapshot?.cloud?.reachableURL, server(id)?.snapshot?.cloud?.activatedAt)
        }
        return url.flatMap(URL.init(string:))?.host().map { ($0, since ?? .distantPast) }
    }

    /// The device connected last at an address. The one before learns of it only minutes later.
    func cloudHolder(of host: String) -> Source? {
        ([Source.local] + servers.map { .server($0.id) })
            .compactMap { source in cloudHold(source).map { (source, $0) } }
            .filter { $0.1.host == host }.max { $0.1.since < $1.1.since }?.0
    }

    /// The other device of this app that has this device's address now.
    func cloudMovedTo(_ source: Source) -> Source? {
        guard let host = lastKnownCloudHost(source), let holder = cloudHolder(of: host), holder != source else { return nil }
        return holder
    }

    func lastKnownCloudHost(_ source: Source) -> String? {
        switch source {
        case .local: state.cloud?.config.hostname
        case .server(let id):
            server(id).flatMap { s in
                s.snapshot?.cloud?.url.flatMap(URL.init(string:))?.host() ?? s.entry.addresses.last(where: s.entry.isCloud)?.host()
            }
        }
    }

    /// The address to offer when a device connects again: the one it had, unless it has moved on.
    private func lastCloudAddress(_ source: Source) -> URL? {
        guard cloudMovedTo(source) == nil else { return nil }
        return lastKnownCloudHost(source).flatMap { URL(string: "https://\($0)") }
    }

    func markTakenAddresses() {
        for server in servers {
            let taken = Set(server.entry.addresses.filter(server.entry.isCloud).compactMap { $0.host() }.filter {
                cloudHolder(of: $0).map { $0 != .server(server.id) } ?? false
            })
            if taken != server.taken { server.taken = taken }
        }
    }

    /// Keeps the address a server has under modlight.cloud as the second way to it. Known only by
    /// such an address, it is then known by the new one.
    private func rememberCloudAddress(_ url: URL?, of id: UUID) async {
        guard let url, let old = server(id)?.entry else { return }
        var entry = old
        entry.cloudURL = url
        if old.ownURL == nil { entry.baseURL = url }
        await store(entry, was: old)
    }

    /// This Mac's address went to a server, or waits for one to take it with a command: this Mac asks
    /// modlight.cloud, so it does not go on claiming the address and keep the app from the server.
    private func askAboutMacAddress() async {
        guard let host = state.cloud?.config.hostname, state.cloud?.status != .replaced else { return }
        let leaving = cloudMovedTo(.local) != nil || servers.contains {
            if case .onServer = $0.cloudLink { $0.entry.cloudURL?.host() == host } else { false }
        }
        guard leaving, Date.now.timeIntervalSince(askedAboutMacAddress) > 15 else { return }
        askedAboutMacAddress = .now
        await cloud.askNow()
        await reloadState()
    }

    /// After looking at the servers: what each says about its own address.
    private func keepCloudAddresses() async {
        await askAboutMacAddress()
        for server in servers where server.status == .online {
            guard let cloud = server.snapshot?.cloud else { continue }
            if cloud.activated, case .onServer = server.cloudLink { server.cloudLink = nil }
            let moved = cloudMovedTo(.server(server.id)) != nil
            if let url = cloud.reachableURL.flatMap(URL.init(string:)), !moved {
                await rememberCloudAddress(url, of: server.id)
            } else if server.entry.cloudURL != nil {
                var entry = server.entry
                entry.cloudURL = nil
                await store(entry, was: server.entry)
            }
        }
    }

    private func store(_ entry: ServerEntry, was old: ServerEntry) async {
        guard entry != old else { return }
        _ = try? await manager.store.update { state in
            guard let index = state.servers.firstIndex(where: { $0.id == entry.id }) else { return }
            (state.servers[index].baseURL, state.servers[index].cloudURL) = (entry.baseURL, entry.cloudURL)
        }
        await reloadState()
    }

    /// Another address for a server, e.g. its own when this app knew only the one under modlight.cloud.
    /// The pairing stays: the device token belongs to the server, not the address. It is sent there
    /// only once a ModLight server has answered. Returns what went wrong.
    func changeAddress(_ id: UUID, to input: String) async -> String? {
        guard let server = server(id) else { return nil }
        let url: URL
        do { url = try ServerAddress.normalize(input) } catch { return Describe.address(error) }
        if ServerAddress.isCloud(url) {
            return String(localized: "This is an address of ModLight Cloud. Enter the one the server has without it, e.g. http://localhost:7636.")
        }
        do {
            _ = try await ServerClient(baseURL: url, token: nil).health()
            _ = try await ServerClient(baseURL: url, token: try? keychain.read(.serverToken(id))).state()
        } catch .notPaired {
            return String(localized: "A ModLight server answers there, but it does not know this Mac. Is it another server?")
        } catch {
            return Describe.serverError(error)
        }
        let old = server.entry
        var entry = old
        entry.baseURL = url
        if old.ownURL == nil, old.baseURL != url { entry.cloudURL = entry.cloudURL ?? old.baseURL }
        await store(entry, was: old)
        await refreshServer(id)
        return nil
    }

    /// A ModLight server on this Mac, e.g. in Docker: the address people most often look for.
    func serverOnThisMac() async -> String? {
        // 8080 is where servers installed before 0.17 listen.
        for address in ["http://localhost:7636", "http://localhost:8080"]
        where (try? await ServerClient(baseURL: URL(string: address)!, token: nil).health()) != nil { return address }
        return nil
    }

    /// The way through the browser, for a server and for this Mac. `activate` gets the code and says
    /// what is left to show; nil when all is done.
    private func linkCloud(name: String, address: URL?, progress: @escaping @MainActor (CloudLinkProgress?) -> Void,
                           activate: @escaping @MainActor (CloudLinkApproval) async throws -> CloudLinkProgress?) -> Task<Void, Never> {
        progress(.starting)
        return Task {
            do {
                let portal = CloudLinkClient(base: Self.cloudPortal)
                let link = try await portal.start(name: name, locale: Bundle.main.preferredLocalizations.first, address: address)
                guard !Task.isCancelled else { return }
                progress(.waiting(link))
                NSWorkspace.shared.open(link.url)
                let approval = try await portal.approval(for: link)
                guard !Task.isCancelled else { return }
                progress(.activating)
                progress(try await activate(approval))
            } catch {
                guard !Task.isCancelled else { return }
                let reason = switch error {
                case let error as CloudLinkError: Describe.cloudLinkError(error)
                case let error as CloudError: Describe.cloudError(error)
                case let error as ServerError: Describe.serverError(error)
                default: error.localizedDescription
                }
                progress(.failed(reason))
            }
        }
    }

    func cancelCloudLink(_ id: UUID) {
        guard let server = server(id) else { return }
        server.cloudLinkTask?.cancel()
        server.cloudLinkTask = nil
        server.cloudLink = nil
    }

    /// Another portal for tests: `-ModlightCloudPortal http://localhost:3000/account`.
    private static var cloudPortal: URL { testCloudPortal ?? CloudLinkClient.portal }
    private static var testCloudPortal: URL? {
        UserDefaults.standard.string(forKey: "ModlightCloudPortal").flatMap(URL.init(string:))
    }
    /// The same app answers at modlight.cloud, so a test portal is the cloud's API too.
    static var cloudAPI: URL { testCloudPortal ?? CloudClient.base }

    // MARK: ModLight Cloud on this Mac

    func connectMacCloud(address: URL? = nil) {
        cloudLinkTask?.cancel()
        cloudLinkTask = linkCloud(name: Host.current().localizedName ?? "Mac", address: address ?? lastCloudAddress(.local),
                                  progress: { [weak self] in self?.cloudLink = $0 }) { [weak self] approval in
            try await self?.cloud.activate(code: approval.code)
            await self?.reloadState()
            return nil
        }
    }

    func connectCloud(_ source: Source, address: URL? = nil) {
        switch source {
        case .local: connectMacCloud(address: address)
        case .server(let id): connectCloud(id, address: address)
        }
    }

    func cancelMacCloudLink() {
        cloudLinkTask?.cancel()
        cloudLinkTask = nil
        cloudLink = nil
    }

    /// Activates with a typed code. Returns what went wrong.
    func activateMacCloud(code: String) async -> String? {
        do { try await cloud.activate(code: code) } catch { return Describe.cloudError(error) }
        cancelMacCloudLink()
        await reloadState()
        return nil
    }

    func disconnectMacCloud() async {
        cancelMacCloudLink()
        await cloud.disconnect()
        await reloadState()
    }

    func setCloudEnabled(_ on: Bool) async {
        await cloud.setEnabled(on)
        await reloadState()
    }

    func newCloudGatewayKey() {
        Task {
            try? await cloud.renewGatewayKey()
            refreshSecrets()
        }
    }

    /// The address agents use from anywhere, while this Mac is connected and switched on.
    var cloudBaseURL: String? { state.cloud?.enabled == true ? state.cloud?.gatewayURL : nil }

    /// Configurations for agents elsewhere: the same models, the key for access from anywhere.
    var cloudAgentConfigs: AgentConfigs { AgentConfigs(key: cloudGatewayKey ?? "", models: state.models) }

    // MARK: Sources

    func source(of modelId: UUID) -> Source {
        if state.models.contains(where: { $0.id == modelId }) { return .local }
        if let server = servers.first(where: { $0.models.contains { $0.id == modelId } }) { return .server(server.id) }
        return .local
    }

    func server(_ id: UUID) -> ServerMirror? { servers.first { $0.id == id } }

    func models(in source: Source) -> [ModlightModel] {
        switch source {
        case .local: state.models
        case .server(let id): server(id)?.models ?? []
        }
    }

    func run(_ modelId: UUID) -> ModelRun {
        switch source(of: modelId) {
        case .local: state.run(modelId)
        case .server(let id): server(id)?.run(modelId) ?? ModelRun()
        }
    }

    /// The latest sample from a model's pod, on this Mac or a server.
    func telemetry(_ modelId: UUID) -> PodTelemetry? {
        if let sample = sampleTelemetry?[modelId]?.last { return sample }
        switch source(of: modelId) {
        case .local: return localTelemetry[modelId]
        case .server(let id): return server(id)?.snapshot?.telemetry[modelId]
        }
    }

    /// The last 30 minutes of a model's pod, oldest first.
    func telemetryHistory(_ modelId: UUID) async -> [PodTelemetry] {
        if let samples = sampleTelemetry?[modelId] { return samples }
        switch source(of: modelId) {
        case .local: return await manager.telemetry(for: modelId)
        case .server(let id):
            guard let server = server(id) else { return [] }
            return (try? await server.client(keychain).telemetry(modelId)) ?? []
        }
    }

    func model(_ id: UUID) -> ModlightModel? {
        state.models.first { $0.id == id } ?? servers.lazy.compactMap { $0.models.first { $0.id == id } }.first
    }

    func canStart(in source: Source) -> Bool {
        switch source {
        case .local: hasRunpodKey
        case .server(let id): server(id)?.canStart ?? false
        }
    }

    /// Starting fails only for want of a key here, not because a server is out of reach.
    func needsRunpodKey(_ source: Source) -> Bool {
        switch source {
        case .local: !hasRunpodKey
        case .server(let id): server(id)?.snapshot?.settings.hasRunpodKey == false
        }
    }

    func canStart(_ model: ModlightModel) -> Bool { model.isPod && canStart(in: source(of: model.id)) && run(model.id).managedBy == nil }

    /// A model can be added here: pods need RunPod, API models their provider's key.
    func canAdd(in source: Source) -> Bool {
        switch source {
        case .local: hasAnyProvider
        case .server(let id): canStart(in: source) || server(id)?.acceptsAnyAPI == true
        }
    }

    func defaultHosting(in source: Source) -> HostingPolicy {
        switch source {
        case .local: state.settings.hosting
        case .server(let id): server(id)?.snapshot?.settings.hosting ?? .anywhere
        }
    }

    func heartbeatMinutes(in source: Source) -> Int {
        switch source {
        case .local: state.settings.heartbeatMinutes
        case .server(let id): server(id)?.snapshot?.settings.heartbeatMinutes ?? 15
        }
    }

    func deleteStoppedAfterDays(in source: Source) -> Int {
        switch source {
        case .local: state.settings.deleteStoppedAfterDays
        case .server(let id): server(id)?.snapshot?.settings.deleteStoppedAfterDays ?? 3
        }
    }

    func spend(in source: Source) -> Spend {
        switch source {
        case .local: state.spend(on: .now)
        case .server(let id):
            server(id)?.snapshot?.spend ?? Spend(todayUsd: 0, monthUsd: 0, dailyLimitUsd: nil, monthlyLimitUsd: nil)
        }
    }

    /// A source's spending limits as set, in the currency they are set in.
    func limitSettings(in source: Source) -> (daily: Double?, monthly: Double?, currency: Currency) {
        switch source {
        case .local:
            let s = state.settings
            return (s.dailyLimit, s.monthlyLimit, s.currency)
        case .server(let id):
            let s = server(id)?.snapshot?.settings
            return (s?.dailyLimitUsd, s?.monthlyLimitUsd, s?.limitCurrency ?? .usd)
        }
    }

    func costPerHour(in source: Source) -> Double {
        switch source {
        case .local: state.costPerHour
        case .server(let id): server(id)?.snapshot?.costPerHour ?? 0
        }
    }

    func activeRuns(in source: Source) -> [(ModlightModel, ModelRun)] {
        switch source {
        case .local: state.activeRuns
        case .server(let id): server(id)?.snapshot?.activeRuns ?? []
        }
    }

    /// Everything running anywhere, with where it runs.
    var allActiveRuns: [(Source, ModlightModel, ModelRun)] {
        state.activeRuns.map { (.local, $0.0, $0.1) }
            + servers.flatMap { s in (s.snapshot?.activeRuns ?? []).map { (.server(s.id), $0.0, $0.1) } }
    }

    /// Stopped pods whose disk is kept: RunPod bills them by the hour until the pod is deleted.
    func keptDisks(in source: Source) -> [KeptDisk] {
        models(in: source).compactMap { item in
            let run = run(item.id)
            guard run.podId != nil, run.managedBy == nil, run.phase == .stopped, let gb = run.persistentGB, gb > 0 else { return nil }
            return KeptDisk(source: source, model: item, gb: gb)
        }
    }

    var allKeptDisks: [KeptDisk] {
        sources.flatMap { keptDisks(in: $0) }
    }

    var totalCostPerHour: Double { state.costPerHour + servers.compactMap(\.snapshot?.costPerHour).reduce(0, +) }

    func name(of source: Source) -> String {
        switch source {
        case .local: String(localized: "This Mac")
        case .server(let id): server(id)?.entry.name ?? String(localized: "Server")
        }
    }

    /// The card catalog for setting up a model: RunPod's, through the server's key for a server.
    func gpuCatalog(for source: Source) async throws -> [RunpodGPUType] {
        switch source {
        case .local:
            guard let client = runpod() else { throw ModlightError.missingRunpodKey }
            return try await client.gpuCatalog()
        case .server(let id):
            guard let server = server(id) else { throw ServerError.unreachable("") }
            return try await server.client(keychain).gpuCatalog()
        }
    }

    /// Opens the add sheet for a model on `source`.
    func addModel(to source: Source) {
        addingTo = source
        showingAddModel = true
    }

    // MARK: Server actions

    func syncServers() {
        let entries = state.servers
        var mirrors: [ServerMirror] = []
        for entry in entries {
            if let existing = servers.first(where: { $0.id == entry.id }) {
                existing.entry = entry
                mirrors.append(existing)
            } else {
                mirrors.append(ServerMirror(entry: entry))
            }
        }
        if mirrors.map(\.id) != servers.map(\.id) { servers = mirrors }
    }

    func refreshServers() async {
        markTakenAddresses()
        await withTaskGroup(of: Void.self) { group in
            for server in servers {
                let keychain = keychain
                group.addTask { await server.refresh(keychain) }
            }
        }
        await keepCloudAddresses()
    }

    func refreshServer(_ id: UUID) async {
        markTakenAddresses()
        await server(id)?.refresh(keychain)
        await keepCloudAddresses()
    }

    /// Pairs with a server and remembers it. The device token goes to the keychain.
    func addServer(name: String, address: String, code: String) async throws -> UUID {
        let url: URL
        do { url = try ServerAddress.normalize(address) } catch { throw error }
        let anonymous = ServerClient(baseURL: url, token: nil)
        _ = try await anonymous.health()
        let deviceName = Host.current().localizedName ?? "Mac"
        let paired = try await anonymous.pair(code: code, deviceName: deviceName)
        let entry = ServerEntry(name: name.trimmingCharacters(in: .whitespaces).isEmpty ? (url.host() ?? "Server") : name,
                                baseURL: url)
        try keychain.write(paired.token, for: .serverToken(entry.id))
        _ = try await manager.store.update { $0.servers.append(entry) }
        await reloadState()
        await refreshServer(entry.id)
        justPaired = entry.id
        return entry.id
    }

    /// After pairing: offer to bring this Mac's key, rules and models along, when there is any.
    func offerTransferAfterPairing() {
        guard let id = justPaired else { return }
        justPaired = nil
        guard hasRunpodKey || !state.models.isEmpty else { return }
        transfer = TransferRequest(serverID: id)
    }

    /// Forgets a server. Its pods keep running under the server's own rules.
    func removeServer(_ id: UUID) async {
        cancelCloudLink(id)
        try? keychain.delete(.serverToken(id))
        try? keychain.delete(.accessKeys(id))
        _ = try? await manager.store.update { $0.servers.removeAll { $0.id == id } }
        if selection == .device(.server(id)) { selection = .devices }
        if modelFilter == .server(id) { modelFilter = nil }
        await reloadState()
    }

    func renameServer(_ id: UUID, to name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        _ = try? await manager.store.update { state in
            if let index = state.servers.firstIndex(where: { $0.id == id }) { state.servers[index].name = trimmed }
        }
        await reloadState()
    }

    /// Changes the server's settings; returns an error sentence, or nil.
    @discardableResult
    func updateServer(_ id: UUID, _ change: ServerSettingsChange) async -> String? {
        guard let server = server(id) else { return nil }
        do {
            _ = try await server.client(keychain).update(change)
            await server.refresh(keychain)
            return nil
        } catch {
            return Describe.serverError(error)
        }
    }

    // MARK: From this Mac to a server

    /// Copies this Mac's provider keys and Hugging Face token (`keys`) and its limits, currency and rules
    /// (`rules`) to a server, so nothing is typed twice. Returns an error sentence, or nil.
    func copyFromThisMac(to id: UUID, keys: Bool, rules: Bool) async -> String? {
        var change = ServerSettingsChange()
        if keys {
            if let key = try? keychain.read(.runpodAPIKey), !key.isEmpty { change.runpodApiKey(key) }
            if let token = try? keychain.read(.huggingFaceToken), !token.isEmpty { change.huggingFaceToken(token) }
            for provider in ModelProvider.apiProviders {
                if let key = try? keychain.read(provider.keychainItem), !key.isEmpty { change.apiKey(key, for: provider) }
            }
        }
        if rules {
            let s = state.settings
            change.currency(s.currency)
            change.dailyLimit(s.dailyLimit)
            change.monthlyLimit(s.monthlyLimit)
            if !s.providerMonthlyLimits.isEmpty { change.providerMonthlyLimits(s.providerMonthlyLimits) }
            // The server's ranges are narrower than what an old state file may hold.
            change.heartbeatMinutes(min(60, max(5, s.heartbeatMinutes)))
            change.wakeWaitSeconds(min(900, max(30, s.wakeWaitSeconds)))
            change.deleteStoppedAfterDays(min(30, max(1, s.deleteStoppedAfterDays)))
            change.wakeOnRequest(s.wakeOnRequest)
            change.hosting(s.hosting)
            change.timezone(TimeZone.current.identifier)
            change.fallbackPriceStepPercent(s.fallbackPriceStepPercent)
        }
        guard !change.values.isEmpty else { return nil }
        return await updateServer(id, change)
    }

    /// Models of this Mac that can move to a server right now: not managed elsewhere, and not
    /// starting, stopping or waiting for a card.
    var modelsReadyToHandOver: [ModlightModel] {
        state.models.filter { item in
            let run = state.run(item.id)
            return run.managedBy == nil && run.waitingForCard == nil && run.replacing == nil
                && [.stopped, .failed, .ready].contains(run.phase)
        }
    }

    /// Hands one model of this Mac to a server, with its pod and disk. Returns an error sentence, or nil.
    func handOver(_ modelId: UUID, to serverId: UUID) async -> String? {
        guard let server = server(serverId) else { return nil }
        // An older server would start the pod with a script that does not know the engine.
        if let item = state.models.first(where: { $0.id == modelId }), item.engine.isExperimental, !supportsEngineChoice(.server(serverId)) {
            return String(localized: "\(item.engine.title) needs ModLight server 0.19 or later. Update the server first.")
        }
        let client = server.client(keychain)
        do {
            try await manager.handOver(modelId, toServer: server.entry.name) { model, key, podId in
                try await client.adopt(model, podKey: key, podId: podId)
            }
        } catch let error as ServerError {
            await reloadState()
            return Describe.handOverRefused(error)
        } catch {
            await reloadState()
            return Describe.error(error)
        }
        await reloadState()
        await server.refresh(keychain)
        return nil
    }

    func loadTokens(_ id: UUID) async {
        guard let server = server(id) else { return }
        if server.knownKeys.known.isEmpty { server.knownKeys = keychain.accessKeys(of: id) }
        let asked = Set(server.knownKeys.known.map(\.id))
        guard let tokens = try? await server.client(keychain).clientTokens() else { return }
        server.tokens = tokens
        var keys = server.knownKeys
        keys.update(from: tokens, asked: asked)
        if keys != server.knownKeys { keep(keys, for: server) }
    }

    private func keep(_ keys: AccessKeys, for server: ServerMirror) {
        server.knownKeys = keys
        try? keychain.write(keys, of: server.id)
    }

    /// Creates an access key at a server and keeps it in this Mac's keychain, so it can be shown again.
    func createAccessKey(on server: ServerMirror, name: String, models: [UUID]?) async throws(ServerError) -> ClientToken {
        let key = try await server.client(keychain).createClientToken(name: name, models: models)
        remember(key, for: server)
        await loadTokens(server.id)
        return key
    }

    func remember(_ key: ClientToken, for server: ServerMirror) {
        var keys = server.knownKeys
        keys.remember(key)
        keep(keys, for: server)
    }
}

/// A stopped pod's kept disk and what it costs.
struct KeptDisk: Identifiable {
    let source: Source
    let model: ModlightModel
    let gb: Int
    var id: UUID { model.id }
    var perHour: Double { StoragePricing.stoppedPerHour(volumeGB: gb) }
    var perMonth: Double { StoragePricing.stoppedPerMonth(volumeGB: gb) }
}

extension Array where Element == KeptDisk {
    var gb: Int { map(\.gb).reduce(0, +) }
    var perHour: Double { map(\.perHour).reduce(0, +) }
    var perMonth: Double { map(\.perMonth).reduce(0, +) }
}

// MARK: API models

extension AppModel {
    /// One API model's tokens and cost for a day (`yyyy-MM-dd`) or a month (`yyyy-MM`), wherever it lives.
    func apiTotals(_ id: UUID, period: String) -> APIUsageTotals {
        switch source(of: id) {
        case .local: state.apiTotals(id, period: period)
        case .server(let server): self.server(server)?.snapshot?.apiTotals(id, period: period) ?? APIUsageTotals()
        }
    }

    /// What all API models of a source cost in a day or month.
    func apiSpend(in source: Source, period: String) -> Double {
        switch source {
        case .local: state.apiSpend(period: period)
        case .server(let id): server(id)?.snapshot?.apiSpend(period: period) ?? 0
        }
    }

    /// The account that pays for a source's models at a per-token provider.
    func account(_ provider: ModelProvider, in source: Source) -> APIAccount? {
        switch source {
        case .local: account(provider)
        case .server(let id): server(id)?.snapshot?.account(provider)
        }
    }

    func hasKey(_ provider: ModelProvider, in source: Source) -> Bool {
        switch source {
        case .local: hasKey(provider)
        case .server(let id): server(id)?.snapshot?.settings.hasKey(provider) == true
        }
    }

    /// Per-token providers with a key in a source.
    func apiProviders(in source: Source) -> [ModelProvider] {
        ModelProvider.apiProviders.filter { hasKey($0, in: source) }
    }

    /// `yyyy-MM-dd` of today and `yyyy-MM` of this month, as the usage is kept.
    static var todayKey: String { ModlightState.dayKey(.now) }
    static var monthKey: String { String(todayKey.prefix(7)) }
}

// MARK: Activity for the menu bar

extension AppModel {
    /// How long after its last request an API model still counts as in use: short requests fall
    /// between two looks at the state otherwise.
    static let apiActivityWindow: TimeInterval = 8

    /// API models answering now or a moment ago, on this Mac and on every server, with the
    /// requests in flight (known on this Mac only).
    var activeAPIModels: [(source: Source, model: ModlightModel, inFlight: Int)] {
        func recent(_ run: ModelRun) -> Bool {
            run.lastRequestAt.map { now.timeIntervalSince($0) < Self.apiActivityWindow } ?? false
        }
        let local = state.models.filter { !$0.isPod }.compactMap { item -> (Source, ModlightModel, Int)? in
            let flying = localInFlight[item.id] ?? 0
            return flying > 0 || recent(state.run(item.id)) ? (.local, item, flying) : nil
        }
        let remote = servers.flatMap { server -> [(Source, ModlightModel, Int)] in
            guard let snapshot = server.snapshot else { return [] }
            return snapshot.models.filter { !$0.isPod && recent(snapshot.run($0.id)) }.map { (.server(server.id), $0, 0) }
        }
        return (local + remote).map { (source: $0.0, model: $0.1, inFlight: $0.2) }
    }

    /// What the menu bar bulb shows right now.
    var menuBarLamp: MenuBarLamp {
        if let preview = MenuBarLamp.preview { return preview }
        var providers: [ModelProvider] = []
        for entry in activeAPIModels where !providers.contains(entry.model.provider) { providers.append(entry.model.provider) }
        return MenuBarLamp(podActive: !allActiveRuns.isEmpty, apiProviders: providers)
    }
}

// MARK: Live figures of API models

extension AppModel {
    /// An API model's requests of the last half hour, wherever it lives.
    func apiSamples(_ id: UUID) -> [APIRequestSample] {
        switch source(of: id) {
        case .local: localAPISamples[id] ?? []
        case .server(let server): self.server(server)?.snapshot?.apiSamples[id] ?? []
        }
    }

    /// The provider's rate limit for an API model, from its latest answer.
    func apiRateLimit(_ id: UUID) -> APIRateLimit? {
        switch source(of: id) {
        case .local: localAPIRateLimits[id]
        case .server(let server): self.server(server)?.snapshot?.apiRateLimits[id]
        }
    }

    /// The half-hour summary of an API model, with the runway of the balance that pays for it.
    func apiSummary(_ id: UUID) -> APITelemetrySummary {
        let source = source(of: id)
        let provider = model(id)?.provider ?? .venice
        return APITelemetry.summary(apiSamples(id), now: now, balanceUsd: account(provider, in: source)?.spendableUsd(state.rates))
    }

    /// Cost per hour of today for an API model (or all of a source's API models with nil), 0…23.
    func apiCostByHour(_ id: UUID?, in source: Source) -> [(hour: Int, usd: Double)] {
        let byHour: [String: [String: APIUsageTotals]] = switch source {
        case .local: state.apiUsageByHour
        case .server(let server): self.server(server)?.snapshot?.apiUsageByHour ?? [:]
        }
        let today = AppModel.todayKey
        return (0..<24).map { hour in
            let key = String(format: "%@T%02d", today, hour)
            let entries = byHour[key] ?? [:]
            let usd = id.map { entries[$0.uuidString]?.usd ?? 0 } ?? entries.values.map(\.usd).reduce(0, +)
            return (hour, usd)
        }
    }

    /// What a source spent per day, split into pods and API models (pods are the rest of the day's spend).
    func spendSplitByDay(in source: Source) -> [String: (pods: Double, api: Double)] {
        let total: [String: Double]
        let api: [String: [String: APIUsageTotals]]
        switch source {
        case .local:
            total = state.spendByDay
            api = state.apiUsage
        case .server(let id):
            total = server(id)?.snapshot?.spendByDay ?? [:]
            api = server(id)?.snapshot?.apiUsage ?? [:]
        }
        var out: [String: (pods: Double, api: Double)] = [:]
        for (day, usd) in total {
            let apiUsd = api[day]?.values.map(\.usd).reduce(0, +) ?? 0
            out[day] = (max(0, usd - apiUsd), apiUsd)
        }
        return out
    }

    /// What a source's API models cost per day, by provider. A model removed since counts for
    /// Venice, the only per-token provider before 0.14.
    func apiSpendByDay(in source: Source) -> [String: [ModelProvider: Double]] {
        let api: [String: [String: APIUsageTotals]] = switch source {
        case .local: state.apiUsage
        case .server(let id): server(id)?.snapshot?.apiUsage ?? [:]
        }
        let providers = Dictionary(models(in: source).map { ($0.id.uuidString, $0.provider) }, uniquingKeysWith: { a, _ in a })
        var out: [String: [ModelProvider: Double]] = [:]
        for (day, entries) in api {
            for (id, totals) in entries { out[day, default: [:]][providers[id] ?? .venice, default: 0] += totals.usd }
        }
        return out
    }

    /// Venice's public figures for an API model.
    func performance(of item: ModlightModel) -> VenicePerformance? {
        guard item.provider == .venice, let id = item.api?.providerModelId else { return nil }
        return venicePerformance[id]
    }
}
