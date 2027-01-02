import AppKit
import Foundation
import Observation
import ModlightEngine
import ServiceManagement

/// The app's state and actions, shared by every window and the menu bar.
@MainActor
@Observable
final class AppModel {
    let keychain: KeychainStore
    let manager: PodManager
    /// ModLight Cloud on this Mac: its listener, its tunnel and the reports to modlight.cloud.
    let cloud: MacCloud
    let notifier = Notifier()

    private(set) var state = ModlightState()
    /// The latest telemetry per model on this Mac whose pod runs, from the pod's watchdog.
    private(set) var localTelemetry: [UUID: PodTelemetry] = [:]
    /// Requests the gateway on this Mac is answering right now, per model.
    private(set) var localInFlight: [UUID: Int] = [:]
    /// Each local API model's requests of the last half hour and its provider's latest rate limit.
    private(set) var localAPISamples: [UUID: [APIRequestSample]] = [:]
    private(set) var localAPIRateLimits: [UUID: APIRateLimit] = [:]
    /// Venice's public figures per model id (uptime, first token, speed), read every five minutes.
    private(set) var venicePerformance: [String: VenicePerformance] = [:]
    private var venicePerformanceAt: Date?
    /// Ticks with the state reload, so "answered a moment ago" goes out on time.
    private(set) var now = Date.now
    /// Modlight pods in the RunPod account that another Mac manages, offered for taking over.
    private(set) var otherMacsPods: [ForeignPod] = []
    /// Pods being taken over right now, for a progress indicator on their row.
    private(set) var takingOver: Set<String> = []
    /// When the account was last searched for other Macs' models, and why that failed, if it did.
    private(set) var otherMacsCheckedAt: Date?
    private(set) var otherMacsError: String?
    /// The RunPod account's credit, read with this Mac's key; nil without a key or an answer.
    private(set) var localBalance: RunpodBalance?
    /// Telemetry for the screenshots, instead of live pods.
    var sampleTelemetry: [UUID: [PodTelemetry]]?
    private(set) var hasRunpodKey = false
    /// The per-token providers with a key in this Mac's keychain.
    private(set) var providerKeys: Set<ModelProvider> = []
    /// The account behind each provider key that reports one (Venice: balances, tier, key expiry,
    /// rate limits). A provider without a balance API is counted from `state` instead, see `account(_:)`.
    private var reportedAccounts: [ModelProvider: APIAccount] = [:]
    private var accountCheckedAt: [ModelProvider: Date] = [:]
    /// Each provider's catalog, read when the add sheet or a price check needs it.
    /// Whose key a per-token provider's catalog was read with: it decides which models are listed.
    struct CatalogKey: Hashable { var provider: ModelProvider; var source: Source }
    private var catalogs: [CatalogKey: [APIModelOffer]] = [:]
    private var catalogLoadedAt: [CatalogKey: Date] = [:]
    /// When the ECB's rate was last asked for.
    private var ratesCheckedAt: Date?
    private(set) var hasHuggingFaceToken = false
    private(set) var gatewayKey: String?
    /// The key for agents from anywhere; nil until this Mac is connected to ModLight Cloud.
    private(set) var cloudGatewayKey: String?
    private(set) var cloudTunnel = CloudTunnelStatus()
    /// Connecting this Mac through the browser, see `connectMacCloud`.
    var cloudLink: CloudLinkProgress?
    @ObservationIgnored var cloudLinkTask: Task<Void, Never>?
    enum GatewayStatus: Equatable { case starting, running, failed(String) }
    private(set) var gatewayStatus: GatewayStatus = .starting
    /// The address the gateway listens on right now (127.0.0.1 or 0.0.0.0).
    private(set) var gatewayHost = "127.0.0.1"
    /// One-line message about the last action that went wrong, shown where it happened.
    var actionError: String?
    var showingSetup = false
    var showingAddModel = false
    var editingModel: ModlightModel?
    var startingModel: ModlightModel?
    /// The start sheet builds a new pod on a new card (after "the machine's card is busy").
    var startingOnNewCard = false
    /// A model just added with "Add and Start…": its start sheet opens when the add sheet is gone.
    var startAfterAdding: UUID?
    /// Where the add sheet puts a new model.
    var addingTo: Source = .local
    var showingAddServer = false
    /// What the feedback window is about: this Mac, or the server whose settings opened it.
    var feedbackAbout: Source = .local
    /// The "Bring This Mac's Setup Along" sheet, for one server.
    var transfer: TransferRequest?
    /// The server paired a moment ago, for the transfer offer once the pairing sheet is gone.
    var justPaired: UUID?
    /// The Modlight servers this app controls, in the order the user added them.
    var servers: [ServerMirror] = []
    var selection: SidebarItem?
    /// The device whose models the list shows; nil for all.
    var modelFilter: Source?
    /// The model chosen on the Agents page.
    var agentModelID: UUID?
    /// Set by any view that has SwiftUI's openWindow action, so the Dock and the menu bar can
    /// bring the main window back after it was closed.
    var openMainWindow: (() -> Void)?

    /// For the help snapshots: the tunnel's state is a sample.
    private var showsSampleCloud = false
    /// When this Mac last asked modlight.cloud whether its address is still its own.
    var askedAboutMacAddress = Date.distantPast
    /// Hetzner's models and prices as modlight.ai publishes them.
    private let hetznerPrices: HetznerPriceList
    private var gatewayTask: Task<Void, Never>?
    private var loops: [Task<Void, Never>] = []

    /// Apart from the user's own data, for trying a build next to the installed ModLight:
    /// `-ModlightTestData <name>` takes its own folder and its own keychain entries.
    convenience init(testData name: String?) {
        guard let name, name.wholeMatch(of: /[a-z0-9-]{1,30}/) != nil else { self.init(); return }
        let folder = StateStore.defaultURL().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Modlight-test-\(name)")
        self.init(storeURL: folder.appending(path: "state.json"), keychainService: "io.github.login-tb.modlight.test-\(name)")
    }

    init(storeURL: URL = StateStore.defaultURL(), keychainService: String = "io.github.login-tb.modlight") {
        keychain = KeychainStore(service: keychainService)
        manager = PodManager(store: StateStore(url: storeURL), keychain: keychain)
        hetznerPrices = HetznerPriceList(file: storeURL.deletingLastPathComponent().appending(path: "hetzner-models.json"))
        cloud = MacCloud(manager: manager, keychain: keychain, client: CloudClient(base: Self.cloudAPI),
                         tunnel: CloudTunnel(program: CloudTunnel.bundled), version: Format.appVersion)
        refreshSecrets()
        if gatewayKey == nil {
            let key = "ml-" + PodManager.randomKey()
            try? keychain.write(key, for: .gatewayKey)
            gatewayKey = key
        }
        showingSetup = !hasAnyProvider
    }

    /// Any provider set up on this Mac: RunPod for pods, or a per-token provider for API models.
    var hasAnyProvider: Bool { hasRunpodKey || !providerKeys.isEmpty }

    /// Whether this Mac has a key for a per-token provider.
    func hasKey(_ provider: ModelProvider) -> Bool { providerKeys.contains(provider) }

    /// The account behind a provider key: as the provider reports it, or for one that reports
    /// nothing (Hetzner), the monthly limit set here less what Modlight counted this month.
    func account(_ provider: ModelProvider) -> APIAccount? {
        guard hasKey(provider) else { return nil }
        return provider.reportsBalance ? reportedAccounts[provider] : state.countedAccount(provider, on: now)
    }

    /// Starts the gateway and the two loops: a fast one that mirrors state for the interface and
    /// a slower one that asks RunPod and applies the rules.
    func launch() {
        guard loops.isEmpty else { return }
        notifier.onExtend = { [weak self] id in
            guard let self, let model = self.state.models.first(where: { $0.id == id }) else { return }
            Task { await self.extend(model, by: 3600) }
        }
        // Whoever only uses a server has set up everything there is; the welcome would come at every start.
        loops.append(Task { [weak self] in
            guard let self, !(await self.manager.state().servers.isEmpty) else { return }
            self.showingSetup = false
        })
        loops.append(Task { [weak self] in
            await self?.reloadState()
            self?.startGateway()
            while !Task.isCancelled {
                await self?.reloadState()
                try? await Task.sleep(for: .seconds(1))
            }
        })
        loops.append(Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.cloud.tick()
                try? await Task.sleep(for: .seconds(10))
            }
        })
        // Servers run their own rules; the app only mirrors what they report.
        loops.append(Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refreshServers()
                try? await Task.sleep(for: .seconds(5))
            }
        })
        // Other Macs' pods and the account's credit: one request each a minute.
        loops.append(Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refreshOtherMacsPods()
                await self.refreshBalance()
                await self.refreshRates()
                await self.refreshAccounts()
                await self.refreshPrices()
                await self.refreshVenicePerformance()
                try? await Task.sleep(for: .seconds(60))
            }
        })
        // Apart from the tick, which can wait minutes on a start: let go of deleted pods at once.
        loops.append(Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.manager.reconcile()
                try? await Task.sleep(for: .seconds(10))
            }
        })
        loops.append(Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.keepAwakeForSchedules()
                await self.manager.tick()
                let busy = self.state.activeRuns.contains { $0.1.phase != .ready }
                try? await Task.sleep(for: .seconds(busy ? 10 : 20))
            }
        })
    }

    // MARK: Schedules

    static let keepAwakeKey = "keepAwakeForSchedules"
    /// Held while a schedule's window of this Mac is open and the user wants it awake for that.
    @ObservationIgnored private var scheduleActivity: NSObjectProtocol?

    func keepAwakeForSchedules() {
        let wanted = UserDefaults.standard.bool(forKey: Self.keepAwakeKey)
            && state.podModels.contains { state.run($0.id).managedBy == nil && Scheduler.scheduleWindow($0.schedule, now: .now) != nil }
        if wanted, scheduleActivity == nil {
            scheduleActivity = ProcessInfo.processInfo.beginActivity(options: .idleSystemSleepDisabled, reason: "A model is scheduled to be ready")
        } else if !wanted, let activity = scheduleActivity {
            ProcessInfo.processInfo.endActivity(activity)
            scheduleActivity = nil
        }
    }

    /// A server before 0.18 would drop a schedule's and a price rule's new fields without a word.
    func supportsSchedules(_ source: Source) -> Bool {
        guard case .server(let id) = source else { return true }
        guard let version = server(id)?.snapshot?.version else { return false }
        return version.compare("0.18.0", options: .numeric) != .orderedAscending
    }

    /// A server before 0.19 would drop the chosen engine and start the usual one.
    func supportsEngineChoice(_ source: Source) -> Bool {
        guard case .server(let id) = source else { return true }
        guard let version = server(id)?.snapshot?.version else { return false }
        return version.compare("0.19.0", options: .numeric) != .orderedAscending
    }

    /// A server before 0.20 does not know the list Codex asks for.
    func supportsCodexModels(_ source: Source) -> Bool {
        guard case .server(let id) = source else { return true }
        guard let version = server(id)?.snapshot?.version else { return false }
        return version.compare("0.20.0", options: .numeric) != .orderedAscending
    }

    func reloadState() async {
        let previous = state
        state = await manager.state()
        let telemetry = await manager.latestTelemetry()
        if telemetry != localTelemetry { localTelemetry = telemetry }
        let inFlight = await manager.inFlightCounts()
        if inFlight != localInFlight { localInFlight = inFlight }
        let live = await manager.apiTelemetryByModel()
        if live.samples != localAPISamples { localAPISamples = live.samples }
        if live.rateLimits != localAPIRateLimits { localAPIRateLimits = live.rateLimits }
        if !showsSampleCloud {
            let tunnel = state.cloud == nil ? CloudTunnelStatus() : await cloud.tunnelStatus()
            if tunnel != cloudTunnel { cloudTunnel = tunnel }
        }
        if previous.cloud?.instanceId != state.cloud?.instanceId { refreshSecrets() }
        now = .now
        Format.show(in: state.settings.currency, rates: state.rates)
        syncServers()
        notifier.compare(previous: previous, current: state)
        // A request to a model of a provider with a balance was booked: read the balance again
        // soon, so it follows use.
        if previous.apiUsage != state.apiUsage {
            for provider in ModelProvider.apiProviders where provider.reportsBalance && hasKey(provider)
                && (accountCheckedAt[provider].map { Date.now.timeIntervalSince($0) > 5 } ?? true) {
                Task { await refreshAccount(provider) }
            }
        }
        if selection == nil || !isValid(selection) { selection = .overview }
    }

    /// Opens the start sheet for a model added with "Add and Start…".
    func addSheetDismissed() {
        guard let id = startAfterAdding else { return }
        startAfterAdding = nil
        startingModel = model(id)
    }

    var selectedModel: ModlightModel? {
        guard case .model(let id) = selection else { return nil }
        return model(id)
    }

    func refreshSecrets() {
        hasRunpodKey = keychain.contains(.runpodAPIKey)
        providerKeys = Set(ModelProvider.apiProviders.filter { keychain.contains($0.keychainItem) })
        hasHuggingFaceToken = keychain.contains(.huggingFaceToken)
        gatewayKey = try? keychain.read(.gatewayKey)
        cloudGatewayKey = try? keychain.read(.cloudGatewayKey)
    }

    // MARK: Gateway

    /// For the help snapshots: the connection works, without opening a port.
    func showGatewayForSnapshots() { gatewayStatus = .running }

    var gatewayPort: Int { state.settings.gatewayPort }
    var localBaseURL: String { "http://127.0.0.1:\(gatewayPort)/v1" }

    /// Addresses for other computers, when the local network may connect.
    var networkBaseURLs: [String] {
        guard state.settings.allowLAN else { return [] }
        let names = [NetworkAddresses.bonjourName()].compactMap { $0 } + NetworkAddresses.lanIPv4()
        return names.map { "http://\($0):\(gatewayPort)/v1" }
    }

    func startGateway() {
        gatewayTask?.cancel()
        gatewayStatus = .starting
        let manager = manager
        let keychain = keychain
        let port = state.settings.gatewayPort
        let host = state.settings.allowLAN ? "0.0.0.0" : "127.0.0.1"
        gatewayHost = host
        gatewayTask = Task { [weak self] in
            // A cancelled server, or the copy that just relaunched us, may still hold the port for a
            // moment: try a few times before reporting it as taken.
            for attempt in 1...5 {
                try? await Task.sleep(for: .milliseconds(attempt == 1 ? 300 : 1000))
                if Task.isCancelled { return }
                do {
                    let gateway = LocalGateway(port: port, host: host, manager: manager, key: { try? keychain.read(.gatewayKey) })
                    try await gateway.run(onReady: { _ in
                        Task { @MainActor in self?.gatewayStatus = .running }
                    })
                    return
                } catch is CancellationError {
                    return
                } catch {
                    if attempt == 5 { await MainActor.run { self?.gatewayStatus = .failed(error.localizedDescription) } }
                }
            }
        }
    }

    func restartGateway() async {
        await reloadState()
        startGateway()
    }

    // MARK: Feedback

    /// This Mac's diagnostics, for the feedback window.
    func diagnostics() -> String {
        var keys = providerKeys
        if hasRunpodKey { keys.insert(.runpod) }
        let gateway = switch gatewayStatus {
        case .starting: "starting"
        case .running: "running"
        case .failed(let message): "failed (\(message))"
        }
        return Diagnostics.mac(state: state, version: Format.appVersion, os: Self.systemVersion, keys: keys,
                               hasHuggingFaceToken: hasHuggingFaceToken, gateway: gateway)
    }

    /// `macOS 26.1 arm64`
    static let systemVersion: String = {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        return "macOS \(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "") + " \(arch)"
    }()

    // MARK: Secrets

    func saveRunpodKey(_ key: String) throws {
        try keychain.write(key, for: .runpodAPIKey)
        refreshSecrets()
    }

    func saveHuggingFaceToken(_ token: String) throws {
        if token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try keychain.delete(.huggingFaceToken)
        } else {
            try keychain.write(token, for: .huggingFaceToken)
        }
        refreshSecrets()
    }

    /// Checks a provider key and saves it when the provider accepts it.
    func saveKey(_ key: String, for provider: ModelProvider) async -> APIKeyCheck {
        guard let client = APIProviderClients.client(for: provider, apiKey: key) else { return .invalid }
        let outcome = await client.checkKey()
        if case .valid(let account) = outcome {
            do {
                try keychain.write(key, for: provider.keychainItem)
            } catch {
                return .unreachable(error.localizedDescription)
            }
            refreshSecrets()
            reportedAccounts[provider] = account
            accountCheckedAt[provider] = .now
            // Hetzner narrows its catalog to what the key may use: read it again with the key.
            catalogLoadedAt[CatalogKey(provider: provider, source: .local)] = nil
        }
        return outcome
    }

    func removeKey(for provider: ModelProvider) {
        try? keychain.delete(provider.keychainItem)
        refreshSecrets()
        reportedAccounts[provider] = nil
        accountCheckedAt[provider] = nil
    }

    /// A client for a per-token provider with this Mac's key, if there is one.
    func client(_ provider: ModelProvider) -> (any APIProviderClient)? {
        APIProviderClients.client(for: provider, apiKey: try? keychain.read(provider.keychainItem), priceList: hetznerPrices)
    }

    /// Reads a provider's balance. A failure keeps the last answer (it shows its time).
    func refreshAccount(_ provider: ModelProvider) async {
        guard hasKey(provider) else { reportedAccounts[provider] = nil; return }
        guard provider.reportsBalance, let client = client(provider) else { return }
        accountCheckedAt[provider] = .now
        if let account = try? await client.account() { reportedAccounts[provider] = account }
    }

    func refreshAccounts() async {
        for provider in ModelProvider.apiProviders { await refreshAccount(provider) }
    }

    /// When a provider's balance was last asked for.
    func accountChecked(_ provider: ModelProvider) -> Date? { accountCheckedAt[provider] }

    /// Hetzner lists what a key may use, so for a server the server asks with its own key (from
    /// 0.16; older ones know only the models of their time). Venice lists the same for everyone.
    private func catalogKey(_ provider: ModelProvider, for target: Source) -> CatalogKey {
        if provider == .hetzner, case .server(let id) = target, let snapshot = server(id)?.snapshot, snapshot.settings.hasKey(provider),
           snapshot.version.compare("0.16", options: .numeric) != .orderedAscending {
            return CatalogKey(provider: provider, source: target)
        }
        return CatalogKey(provider: provider, source: .local)
    }

    /// A provider's catalog as last read, for models added to `target`.
    func catalog(_ provider: ModelProvider, for target: Source = .local) -> [APIModelOffer] {
        catalogs[catalogKey(provider, for: target)] ?? []
    }

    /// When that was.
    func catalogRead(_ provider: ModelProvider, for target: Source = .local) -> Date? {
        catalogLoadedAt[catalogKey(provider, for: target)]
    }

    /// Reads a provider's catalog. Without `force`, one read within the last hour is good enough.
    @discardableResult
    func loadCatalog(_ provider: ModelProvider, for target: Source = .local, force: Bool = false) async throws -> [APIModelOffer] {
        let key = catalogKey(provider, for: target)
        let cached = catalogs[key] ?? []
        if !force, let at = catalogLoadedAt[key], Date.now.timeIntervalSince(at) < 3600, !cached.isEmpty { return cached }
        let catalog: [APIModelOffer]
        if case .server(let id) = key.source, let server = server(id) {
            catalog = try await server.client(keychain).catalog(provider)
        } else {
            guard let client = client(provider) else { return [] }
            catalog = try await client.catalog()
        }
        catalogs[key] = catalog
        catalogLoadedAt[key] = .now
        return catalog
    }

    /// Providers change prices now and then: once a day each API model on this Mac takes the
    /// catalog's current ones, so costs are counted right.
    func refreshPrices() async {
        var changed = false
        for provider in ModelProvider.apiProviders {
            let stale = state.models.filter { $0.provider == provider && ($0.api.map { Date.now.timeIntervalSince($0.pricedAt) > 86_400 } ?? false) }
            guard !stale.isEmpty, let catalog = try? await loadCatalog(provider) else { continue }
            for var item in stale {
                guard let offer = catalog.first(where: { $0.providerModelId == item.api?.providerModelId }), !offer.isUnpriced else { continue }
                item.api?.pricing = offer.pricing
                item.api?.pricedAt = .now
                item.api?.removesAt = offer.removesAt
                try? await manager.save(item)
                changed = true
            }
        }
        if changed { await reloadState() }
    }

    /// The ECB's euro rate, once a day (it changes on working days). Kept in the state, so a Mac
    /// without internet goes on with the last one.
    func refreshRates(force: Bool = false) async {
        let today = Self.ecbDay.string(from: .now)
        if !force, state.exchangeRates?.date == today { return }
        if !force, let at = ratesCheckedAt, Date.now.timeIntervalSince(at) < 6 * 3600 { return }
        ratesCheckedAt = .now
        guard let rates = try? await ExchangeRates.fetch() else { return }
        _ = try? await manager.store.update { $0.exchangeRates = rates }
        await reloadState()
    }

    private static let ecbDay: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Europe/Berlin")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// The currency money is shown in. Limits are kept in it, so they are converted with it.
    func setCurrency(_ currency: Currency) async {
        let rates = state.rates
        await updateSettings { $0.switchCurrency(to: currency, rates: rates) }
    }

    /// Venice's public per-model figures, when a Venice model is set up here or on a server.
    func refreshVenicePerformance(force: Bool = false) async {
        let anyVenice = state.models.contains { $0.provider == .venice } || servers.contains { $0.models.contains { $0.provider == .venice } }
        guard anyVenice else { return }
        if !force, let at = venicePerformanceAt, Date.now.timeIntervalSince(at) < 300 { return }
        venicePerformanceAt = .now
        if let figures = try? await VeniceClient(apiKey: nil).performance() { venicePerformance = figures }
    }

    /// For the help snapshots: live figures without a gateway.
    func showAPITelemetryForSnapshots(samples: [UUID: [APIRequestSample]], rateLimits: [UUID: APIRateLimit],
                                      performance: [String: VenicePerformance]) {
        localAPISamples = samples
        localAPIRateLimits = rateLimits
        venicePerformance = performance
    }

    /// A provider's rate limits for one model, from the account.
    func rateLimits(_ provider: ModelProvider, for providerModelId: String) -> [APIAccount.RateLimit] {
        account(provider)?.rateLimits.filter { $0.model == providerModelId } ?? []
    }

    func newGatewayKey() {
        let key = "ml-" + PodManager.randomKey()
        try? keychain.write(key, for: .gatewayKey)
        refreshSecrets()
    }

    var huggingFace: HuggingFaceClient { HuggingFaceClient(token: try? keychain.read(.huggingFaceToken)) }

    func runpod() -> RunpodClient? {
        guard let key = try? keychain.read(.runpodAPIKey) else { return nil }
        return RunpodClient(apiKey: key)
    }

    // MARK: Models

    /// Saves a model where it lives; a new one goes to `source` (the add sheet's target).
    /// Returns false when it could not be saved; the reason is in `actionError`.
    @discardableResult
    func save(_ model: ModlightModel, to target: Source? = nil) async -> Bool {
        let where_ = target ?? source(of: model.id)
        do {
            switch where_ {
            case .local:
                try await manager.save(model)
                await reloadState()
            case .server(let id):
                guard let server = server(id) else { return false }
                try await server.client(keychain).save(model)
                await server.refresh(keychain)
            }
            actionError = nil
            selection = .model(model.id)
            return true
        } catch {
            actionError = Describe.error(error)
            return false
        }
    }

    func remove(_ model: ModlightModel) async {
        let where_ = source(of: model.id)
        do {
            switch where_ {
            case .local:
                try await manager.remove(model.id)
                await reloadState()
            case .server(let id):
                guard let server = server(id) else { return }
                try await server.client(keychain).remove(model.id)
                await server.refresh(keychain)
            }
            if selection == .model(model.id) { selection = .models }
        } catch {
            actionError = Describe.error(error)
        }
    }

    /// Starts a model. Returns a question when the chosen card is taken and only pricier ones are
    /// free: nothing was booked, and the user decides. `maxPricePerHour` is that decision.
    @discardableResult
    func start(_ model: ModlightModel, until: Date, newPod: Bool = false, maxPricePerHour: Double? = nil) async -> PriceQuestion? {
        actionError = nil
        notifier.requestPermissionOnce()
        var question: PriceQuestion?
        do {
            switch source(of: model.id) {
            case .local:
                try await manager.start(model.id, until: until, manual: true, newPod: newPod, maxPricePerHour: maxPricePerHour)
            case .server(let id):
                guard let server = server(id) else { return nil }
                try await server.client(keychain).start(model.id, until: until, newPod: newPod, maxPricePerHour: maxPricePerHour)
                await server.refresh(keychain)
            }
        } catch ModlightError.hostBusy {
            // The model's page shows the waiting and what the user can do instead.
        } catch ModlightError.cardTooExpensive(let wanted, let ceiling, let pricier) {
            question = PriceQuestion(wanted: wanted, ceiling: ceiling, pricier: pricier,
                                     waitsUntil: state.run(model.id).waitingForCard?.until)
        } catch ServerError.refused(_, _, "host_busy") {
            if case .server(let id) = source(of: model.id) { await server(id)?.refresh(keychain) }
        } catch ServerError.refused(_, let message, "card_too_expensive") {
            if case .server(let id) = source(of: model.id), let server = server(id) {
                await server.refresh(keychain)
                if let waiting = server.snapshot?.run(model.id).waitingForCard, let ceiling = waiting.maxPricePerHour {
                    question = PriceQuestion(wanted: waiting.wanted, ceiling: ceiling, pricier: waiting.pricier ?? [],
                                             waitsUntil: waiting.until)
                } else {
                    actionError = message
                }
            }
        } catch {
            actionError = Describe.error(error)
        }
        await reloadState()
        return question
    }

    // MARK: Refresh

    private(set) var refreshing = false

    /// "Refresh": asks RunPod now, here and on every server, instead of at the next round.
    func refreshNow() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.manager.reconcile() }
            for server in servers {
                let keychain = keychain
                group.addTask {
                    try? await server.client(keychain).refresh()
                    await server.refresh(keychain)
                }
            }
        }
        await reloadState()
        await refreshOtherMacsPods()
        await refreshBalance()
    }

    // MARK: Account

    /// Sample credit for the help snapshots.
    func showBalanceForSnapshots(_ balance: RunpodBalance) { localBalance = balance }

    /// A sample account and catalog for the help snapshots.
    func showProviderForSnapshots(_ provider: ModelProvider, account: APIAccount?, catalog: [APIModelOffer]) {
        reportedAccounts[provider] = account
        accountCheckedAt[provider] = .now
        let key = CatalogKey(provider: provider, source: .local)
        catalogs[key] = catalog
        catalogLoadedAt[key] = .now
    }

    /// Reads the account's credit. A failure keeps the last answer (it shows its time).
    func refreshBalance() async {
        guard let client = runpod() else { localBalance = nil; return }
        if var balance = try? await client.balance() {
            balance.checkedAt = .now
            localBalance = balance
        }
    }

    // MARK: Other Macs

    func refreshOtherMacsPods() async {
        guard hasRunpodKey else { otherMacsPods = []; return }
        do {
            otherMacsPods = try await manager.podsFromOtherMacs()
            otherMacsError = nil
        } catch {
            otherMacsError = Describe.error(error)
        }
        otherMacsCheckedAt = .now
    }

    /// Takes another Mac's model over; that Mac lets go when it next looks. With `thenStart`, the
    /// start sheet opens right after, so "Start…" on another Mac's model is one step.
    func takeOver(_ pod: ForeignPod, thenStart: Bool = false) async {
        actionError = nil
        takingOver.insert(pod.id)
        defer { takingOver.remove(pod.id) }
        do {
            let id = try await manager.takeOver(pod)
            await reloadState()
            selection = .model(id)
            let phase = run(id).phase
            if thenStart, phase == .stopped || phase == .failed, let item = state.models.first(where: { $0.id == id }) {
                startingModel = item
            }
        } catch {
            actionError = Describe.error(error)
        }
        await refreshOtherMacsPods()
    }

    /// Takes a model back that another Mac took over.
    func takeBack(_ model: ModlightModel) async {
        actionError = nil
        do { try await manager.takeBack(model.id) } catch { actionError = Describe.error(error) }
        await reloadState()
        await refreshOtherMacsPods()
    }

    /// For screenshots only.
    func showOtherMacsPodsForSnapshots(_ pods: [ForeignPod]) { otherMacsPods = pods }

    func stop(_ model: ModlightModel) async {
        do {
            switch source(of: model.id) {
            case .local:
                try await manager.stop(model.id, reason: "manual")
            case .server(let id):
                guard let server = server(id) else { return }
                try await server.client(keychain).stop(model.id)
                await server.refresh(keychain)
            }
        } catch {
            actionError = Describe.error(error)
        }
        await reloadState()
    }

    func extend(_ model: ModlightModel, by interval: TimeInterval) async {
        let base = max(run(model.id).runUntil ?? .now, .now)
        let until = base.addingTimeInterval(interval)
        switch source(of: model.id) {
        case .local:
            try? await manager.extend(model.id, until: until)
        case .server(let id):
            guard let server = server(id) else { return }
            do { try await server.client(keychain).extend(model.id, until: until) } catch { actionError = Describe.error(error) }
            await server.refresh(keychain)
        }
        await reloadState()
    }

    func updateSettings(_ change: @escaping @Sendable (inout ModlightSettings) -> Void) async {
        _ = try? await manager.store.update { change(&$0.settings) }
        await reloadState()
    }

    // MARK: Costs

    /// The hourly price of the pod the model has, or else of the card it would start on. A run keeps
    /// the price of its last pod after that is deleted, which may have been on another card.
    func hourlyPrice(of model: ModlightModel) -> Double? {
        let run = run(model.id)
        return run.podId != nil && !buildsNewPod(model) ? run.pricePerHour ?? model.expectedPricePerHour : model.expectedPricePerHour ?? run.pricePerHour
    }

    /// The model was given another engine: its next start builds a new pod on the chosen card and
    /// downloads again, instead of resuming the old one.
    func buildsNewPod(_ model: ModlightModel) -> Bool {
        let run = run(model.id)
        return (run.phase == .stopped || run.phase == .failed) && PodPlan.isForOtherEngine(run, than: model)
    }

    /// What a run of `model` until `end` costs at most: cards plus storage.
    func maximumCost(of model: ModlightModel, until end: Date) -> Double? {
        let run = run(model.id)
        guard let price = hourlyPrice(of: model) else { return nil }
        let storage = buildsNewPod(model) ? PodPlan.storagePerHour(for: model) : run.storagePerHour ?? PodPlan.storagePerHour(for: model)
        return GPUSuggestion.cost(pricePerHour: price + storage, from: .now, until: end)
    }

    /// The same on the most expensive card the model may take by itself; nil when that is its own.
    func maximumCostOnOtherCard(of model: ModlightModel, until end: Date) -> Double? {
        guard let rule = model.otherCards, rule.allowed, let most = rule.maxPricePerHour, let own = model.expectedPricePerHour,
              most > own + 0.005 else { return nil }
        return GPUSuggestion.cost(pricePerHour: most + PodPlan.storagePerHour(for: model), from: .now, until: end)
    }

    /// Size of the disk a model keeps while its pod is stopped, if it keeps one: the pod's own
    /// once it has one, else the planned size.
    func keptDiskGB(_ model: ModlightModel) -> Int? {
        guard model.keepDisk else { return nil }
        return buildsNewPod(model) ? PodPlan.persistentGB(for: model) : run(model.id).persistentGB ?? PodPlan.persistentGB(for: model)
    }

    // MARK: Quit

    var runningLocalPods: [(ModlightModel, ModelRun)] { state.activeRuns }

    func stopAllAndQuit() {
        Task {
            await manager.stopAll(reason: "app-quit")
            NSApp.reply(toApplicationShouldTerminate: true)
        }
    }

    /// Sample data for the help snapshots; never connected to anything.
    func showCloudForSnapshots(_ tunnel: CloudTunnelStatus, link: CloudLinkProgress? = nil) {
        showsSampleCloud = true
        cloudTunnel = tunnel
        cloudLink = link
    }

    // MARK: Login item

    var launchesAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                actionError = error.localizedDescription
            }
        }
    }

    // MARK: Configuration files for agents

    /// The ready-made agent configurations for this Mac's gateway.
    var localAgentConfigs: AgentConfigs { AgentConfigs(key: gatewayKey ?? "", models: state.models) }

    func openCodeConfig(baseURL: String) -> String { localAgentConfigs.openCode(baseURL: baseURL) }

    /// Claude Code needs at least this much context to work; below it compacts constantly.
    static let claudeCodeMinimumContext = AgentConfigs.claudeCodeMinimumContext
}

/// The chosen card is taken and only pricier ones are free: what to show the user.
struct PriceQuestion: Equatable {
    var wanted: PricedChoice?
    /// The most a card may cost without asking.
    var ceiling: Double
    /// Cards that may be free, cheapest first.
    var pricier: [PricedChoice]
    /// Modlight keeps trying within the price until then; nil when it does not wait.
    var waitsUntil: Date?

    /// "+240 %" against the chosen card, or nil without its price.
    func extra(_ option: PricedChoice) -> String? {
        guard let base = wanted?.pricePerHour, base > 0 else { return nil }
        let percent = Int(((option.pricePerHour / base - 1) * 100).rounded())
        return percent < 0 ? "−\(-percent) %" : "+\(percent) %"
    }
}
