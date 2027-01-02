import AppKit
import ModlightEngine
import SwiftUI

/// Renders the main screens with sample data into PNG files, then quits:
///   Modlight.app/Contents/MacOS/Modlight -ModlightSnapshots /path/to/dir [-AppleLanguages "(de)"]
/// Used for the help pages and to check the interface without screen-recording permission.
/// Touches no real state: a throwaway store and keychain service, removed afterwards.
@MainActor
enum Snapshots {
    static var requestedDirectory: URL? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "-ModlightSnapshots"), i + 1 < args.count else { return nil }
        return URL(fileURLWithPath: args[i + 1], isDirectory: true)
    }

    static func run(into folder: URL) async {
        let service = "io.github.login-tb.modlight.snapshots"
        let storeURL = FileManager.default.temporaryDirectory.appendingPathComponent("modlight-snapshot-\(UUID()).json")
        let keychain = KeychainStore(service: service)
        try? keychain.write("rp-sample", for: .runpodAPIKey)
        try? keychain.write("ml-SampleKeyForScreenshotsOnly", for: .gatewayKey)
        try? keychain.write("VENICE_INFERENCE_KEY_sample", for: .veniceAPIKey)
        try? keychain.write("hetzner-sample", for: .hetznerAPIKey)
        try? keychain.write("ml-SampleKeyFromAnywhere", for: .cloudGatewayKey)
        defer {
            for item in [KeychainStore.Item.runpodAPIKey, .gatewayKey, .veniceAPIKey, .hetznerAPIKey, .cloudGatewayKey] { try? keychain.delete(item) }
            try? FileManager.default.removeItem(at: storeURL)
        }

        let store = StateStore(url: storeURL)
        let sample = sampleState()
        _ = try? await store.update { $0 = sample }
        let model = AppModel(storeURL: storeURL, keychainService: service)
        await model.reloadState()
        model.showGatewayForSnapshots()
        model.selection = model.state.models.first.map { .model($0.id) }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let running = model.state.models[0]
        model.sampleTelemetry = [running.id: sampleTelemetry(gpu: "NVIDIA L40S", memoryGB: 48)]
        model.showOtherMacsPodsForSnapshots(sampleOtherMacsPods())
        model.showBalanceForSnapshots(RunpodBalance(usd: 37.8, spendPerHourUsd: 1.21, spendLimitUsd: 80, checkedAt: .now))
        model.showProviderForSnapshots(.venice, account: sampleVeniceAccount(), catalog: sampleVeniceOffers())
        if let hetzner = try? HetznerClient.offers(catalog: HetznerClient.bundledCatalog(), served: nil) {
            model.showProviderForSnapshots(.hetzner, account: nil, catalog: hetzner)
        }
        if let venice = model.state.models.first(where: { !$0.isPod }), let pricing = venice.api?.pricing {
            model.showAPITelemetryForSnapshots(
                samples: [venice.id: sampleAPISamples(pricing: pricing)],
                rateLimits: [venice.id: APIRateLimit(limitRequests: 50, remainingRequests: 33, limitTokens: 1_000_000,
                                                     remainingTokens: 380_000, at: .now)],
                performance: [venice.api!.providerModelId: VenicePerformance(
                    uptime24hPercent: 99.6, deprecated: false,
                    lastHour: .init(ttftP50Ms: 1232, ttftP90Ms: 4461, tokensPerSecond: 200.8),
                    lastDay: .init(ttftP50Ms: 1232, ttftP90Ms: 4393, tokensPerSecond: 217))])
        }
        // Content views without the sidebar: its material does not render offscreen, and the help
        // pages are about the content anyway.
        render("overview", size: CGSize(width: 820, height: 760), into: folder) { NavigationStack { OverviewView() }.environment(model) }
        // The first visit: nothing set up, then a provider connected.
        let emptyService = service + ".empty"
        let emptyURL = storeURL.deletingPathExtension().appendingPathExtension("empty.json")
        let emptyKeychain = KeychainStore(service: emptyService)
        defer {
            for item in [KeychainStore.Item.gatewayKey, .runpodAPIKey] { try? emptyKeychain.delete(item) }
            try? FileManager.default.removeItem(at: emptyURL)
        }
        for (name, key) in [("first-steps", nil), ("first-steps-provider", "rp-sample")] {
            if let key { try? emptyKeychain.write(key, for: .runpodAPIKey) }
            let empty = AppModel(storeURL: emptyURL, keychainService: emptyService)
            await empty.reloadState()
            render(name, size: CGSize(width: 760, height: 360), into: folder) { NavigationStack { OverviewView() }.environment(empty) }
        }
        // The whole window on a page of its own: the sidebar entry and the way back.
        for (name, item) in [("window-overview", SidebarItem.overview), ("window-model", .model(running.id)), ("window-device", .device(.local))] {
            model.selection = item
            render(name, size: CGSize(width: 1080, height: 720), into: folder) { RootView().environment(model) }
        }
        render("model-stopped", size: CGSize(width: 720, height: 640), into: folder) {
            NavigationStack { ModelDetailView(item: model.state.models[1]) }.environment(model)
        }
        render("other-macs", size: CGSize(width: 720, height: 560), into: folder) {
            Form { OtherMacsSection() }.formStyle(.grouped).environment(model)
        }
        render("models", size: CGSize(width: 720, height: 560), into: folder) { NavigationStack { ModelDetailView(item: running) }.environment(model) }
        showTechnicalDetails(true)
        render("models-details", size: CGSize(width: 720, height: 1480), into: folder) { NavigationStack { ModelDetailView(item: running) }.environment(model) }
        showTechnicalDetails(false)
        render("agents", size: CGSize(width: 760, height: 1000), into: folder) { AgentsView(agent: .openCode).environment(model) }
        render("agents-claude", size: CGSize(width: 760, height: 1200), into: folder) { AgentsView(agent: .claudeCode).environment(model) }
        render("agents-codex", size: CGSize(width: 760, height: 1100), into: folder) { AgentsView(agent: .codex).environment(model) }
        render("agents-hermes", size: CGSize(width: 760, height: 1000), into: folder) { AgentsView(agent: .hermes).environment(model) }
        render("agents-openclaw", size: CGSize(width: 760, height: 1000), into: folder) { AgentsView(agent: .openClaw).environment(model) }
        render("agents-other", size: CGSize(width: 760, height: 760), into: folder) { AgentsView(agent: .other).environment(model) }
        render("costs", size: CGSize(width: 900, height: 1250), into: folder) { CostsView().environment(model) }
        render("start", size: CGSize(width: 460, height: 520), into: folder) { StartSheet(model: running).environment(model) }
        render("schedule", size: CGSize(width: 560, height: 760), into: folder) { ScheduleSheet(item: running).environment(model) }
        for (name, allowed) in [("other-cards", true), ("other-cards-none", false)] {
            render(name, size: CGSize(width: 620, height: 320), into: folder) {
                Form {
                    OtherCardsSection(rule: .constant(OtherCards(allowed: allowed, maxPricePerHour: 1.3)), draft: running,
                                      catalog: sampleCards, hosting: running.hosting ?? .anywhere)
                }.formStyle(.grouped)
            }
        }
        render("setup-key", size: CGSize(width: 600, height: 520), into: folder) {
            RunpodKeyStep(onDone: {}).environment(model).padding(24).frame(width: 600, height: 520)
        }
        render("menubar", size: CGSize(width: 300, height: 240), into: folder) { MenuBarView().environment(model) }
        render("settings", size: CGSize(width: 600, height: 620), into: folder) { GeneralSettings().environment(model) }
        render("models-list", size: CGSize(width: 760, height: 760), into: folder) { NavigationStack { ModelListView() }.environment(model) }
        render("devices", size: CGSize(width: 760, height: 360), into: folder) { NavigationStack { DeviceListView() }.environment(model) }
        render("device-mac", size: CGSize(width: 760, height: 1020), into: folder) {
            NavigationStack { DeviceView(source: .local, advanced: true) }.environment(model)
        }
        for (name, link) in [("mac-cloud", nil), ("mac-cloud-waiting", CloudLinkProgress.waiting(.sample))] {
            model.showCloudForSnapshots(CloudTunnelStatus(), link: link)
            render(name, size: CGSize(width: 780, height: 420), into: folder) {
                Form { MacCloudSection() }.formStyle(.grouped).environment(model)
            }
        }
        _ = try? await model.manager.store.update { $0.cloud = .sample }
        model.showCloudForSnapshots(CloudTunnelStatus(state: .connected, lastHandshakeAt: .now))
        await model.reloadState()
        render("mac-cloud-connected", size: CGSize(width: 780, height: 520), into: folder) {
            Form { MacCloudSection() }.formStyle(.grouped).environment(model)
        }
        render("agents-cloud", size: CGSize(width: 760, height: 1100), into: folder) { AgentsView(agent: .openCode, reach: .anywhere).environment(model) }
        _ = try? await model.manager.store.update { $0.cloud = nil }
        await model.reloadState()
        render("settings-hetzner", size: CGSize(width: 560, height: 620), into: folder) {
            ProviderDetailView(entry: .provider(.hetzner), source: .local).environment(model)
        }
        render("add-model", size: CGSize(width: 760, height: 600), into: folder) { AddModelSheet(editing: running).environment(model) }
        render("feedback", size: CGSize(width: 540, height: 620), into: folder) { FeedbackView().environment(model) }
        render("feedback-diagnostics", size: CGSize(width: 540, height: 860), into: folder) {
            FeedbackView(message: "The start ends with an error.", attach: true).environment(model)
        }
        render("move", size: CGSize(width: 460, height: 360), into: folder) { MoveToApplicationsView() }
        // Venice: a ready model, the catalog to add from, the key step.
        if let venice = model.state.models.first(where: { !$0.isPod }) {
            render("venice-model", size: CGSize(width: 900, height: 400), into: folder) {
                NavigationStack { APIModelDetailView(item: venice) }.environment(model)
            }
            showTechnicalDetails(true)
            render("venice-model-details", size: CGSize(width: 900, height: 1620), into: folder) {
                NavigationStack { APIModelDetailView(item: venice) }.environment(model)
            }
            showTechnicalDetails(false)
        }
        render("add-venice", size: CGSize(width: 760, height: 650), into: folder) { AddModelChooser(target: .local, initial: .api(.venice)).environment(model) }
        render("setup-venice", size: CGSize(width: 600, height: 520), into: folder) {
            APIKeyStep(provider: .venice, onDone: {}).environment(model).padding(24).frame(width: 600, height: 520)
        }
        render("add-hetzner", size: CGSize(width: 760, height: 650), into: folder) { AddModelChooser(target: .local, initial: .api(.hetzner)).environment(model) }
        // A model Hetzner serves before ModLight knows its price.
        let served = Data(#"{"data":[{"id":"zai-org/GLM-5.3"},{"id":"Example/New-Model-2","max_model_len":262144}]}"#.utf8)
        if let offers = try? HetznerClient.offers(catalog: HetznerClient.bundledCatalog(), served: served) {
            let known = model.catalog(.hetzner)
            model.showProviderForSnapshots(.hetzner, account: nil, catalog: offers)
            render("add-hetzner-unpriced", size: CGSize(width: 760, height: 600), into: folder) {
                AddAPIModelView(provider: .hetzner, target: .local, selected: offers.last?.id).environment(model)
            }
            model.showProviderForSnapshots(.hetzner, account: nil, catalog: known)
        }
        render("setup-hetzner", size: CGSize(width: 600, height: 520), into: folder) {
            APIKeyStep(provider: .hetzner, onDone: {}).environment(model).padding(24).frame(width: 600, height: 520)
        }
        // A model another Mac took over, as this Mac shows it.
        let released = model.state.models[1].id
        _ = try? await store.update { $0.runs[released, default: ModelRun()].managedBy = "studio-mac-7c1e" }
        let releasedModel = AppModel(storeURL: storeURL, keychainService: service)
        await releasedModel.reloadState()
        render("model-managed", size: CGSize(width: 720, height: 520), into: folder) {
            NavigationStack { ModelDetailView(item: releasedModel.state.models[1]) }.environment(releasedModel)
        }
        // A start waiting for the card on its machine, the disk kept.
        _ = try? await store.update {
            $0.runs[released, default: ModelRun()].managedBy = nil
            $0.runs[released, default: ModelRun()].lastReason = "host-busy"
            $0.runs[released, default: ModelRun()].waitingForCard = WaitingForCard(until: Date().addingTimeInterval(3600), runUntil: nil, manual: true)
        }
        let waitingModel = AppModel(storeURL: storeURL, keychainService: service)
        await waitingModel.reloadState()
        render("model-waiting", size: CGSize(width: 720, height: 640), into: folder) {
            NavigationStack { ModelDetailView(item: waitingModel.state.models[1]) }.environment(waitingModel)
        }
        // The chosen card taken, only pricier ones free: the start asks, the model waits within its price.
        let wanted = PricedChoice(choice: GPUChoice(gpuId: "NVIDIA GeForce RTX 4090", cloud: .community), name: "RTX 4090", pricePerHour: 0.34)
        let pricier = [PricedChoice(choice: GPUChoice(gpuId: "NVIDIA A100 80GB PCIe", cloud: .community), name: "A100 PCIe", pricePerHour: 1.19),
                       PricedChoice(choice: GPUChoice(gpuId: "NVIDIA H100 80GB HBM3", cloud: .secure), name: "H100 SXM", pricePerHour: 2.69)]
        let question = PriceQuestion(wanted: wanted, ceiling: 0.51, pricier: pricier, waitsUntil: Date().addingTimeInterval(7200))
        render("start-price", size: CGSize(width: 460, height: 560), into: folder) {
            StartSheet(model: model.state.models[1], question: question).environment(model)
        }
        _ = try? await store.update {
            $0.runs[released, default: ModelRun()].podId = nil
            $0.runs[released, default: ModelRun()].lastReason = "card-too-expensive"
            $0.runs[released, default: ModelRun()].waitingForCard = WaitingForCard(
                until: Date().addingTimeInterval(7200), runUntil: Date().addingTimeInterval(7200), manual: true,
                maxPricePerHour: 0.51, wanted: wanted, pricier: pricier)
        }
        let pricedModel = AppModel(storeURL: storeURL, keychainService: service)
        await pricedModel.reloadState()
        render("model-waiting-price", size: CGSize(width: 720, height: 640), into: folder) {
            NavigationStack { ModelDetailView(item: pricedModel.state.models[1]) }.environment(pricedModel)
        }
        // The same model when it waits for its own card only, started by its schedule.
        _ = try? await store.update {
            $0.models[1].otherCards = OtherCards(allowed: false)
            $0.runs[released, default: ModelRun()].lastReason = "card-busy"
        }
        let patientModel = AppModel(storeURL: storeURL, keychainService: service)
        await patientModel.reloadState()
        render("model-waiting-own", size: CGSize(width: 720, height: 640), into: folder) {
            NavigationStack { ModelDetailView(item: patientModel.state.models[1]) }.environment(patientModel)
        }

        // Server mode, with a sample server that is never contacted.
        let entry = ServerEntry(name: "Office", baseURL: URL(string: "https://modlight.example.com")!)
        _ = try? await model.manager.store.update { $0.servers = [entry] }
        await model.reloadState()
        if let server = model.server(entry.id), let sample = sampleServer() {
            var known = sample.1[0]
            known.token = "ml-4f8Zq2"
            server.showForSnapshots(sample.0, tokens: sample.1, known: [known])
            render("server-add", size: CGSize(width: 560, height: 720), into: folder) { AddServerSheet(expandedHelp: true).environment(model) }
            model.agentModelID = sample.0.models.first?.id
            render("agents-server", size: CGSize(width: 760, height: 860), into: folder) { AgentsView(agent: .openCode).environment(model) }
            render("agents-server-other", size: CGSize(width: 760, height: 860), into: folder) { AgentsView(agent: .other).environment(model) }
            render("key-new", size: CGSize(width: 480, height: 320), into: folder) { NewAccessKeySheet(server: server) { _ in }.environment(model) }
            server.showForSnapshots(sample.0, tokens: sample.1)
            if let busy = sample.0.models.first, let scheduled = sample.0.models.last {
                render("schedule-server", size: CGSize(width: 560, height: 700), into: folder) { ScheduleSheet(item: busy).environment(model) }
                render("model-scheduled", size: CGSize(width: 720, height: 800), into: folder) {
                    NavigationStack { ModelDetailView(item: scheduled) }.environment(model)
                }
            }
            render("agents-server-unknown", size: CGSize(width: 760, height: 860), into: folder) { AgentsView(agent: .claudeCode).environment(model) }
            server.showForSnapshots(sample.0, tokens: [])
            render("agents-server-first", size: CGSize(width: 760, height: 860), into: folder) { AgentsView(agent: .codex).environment(model) }
            render("agents-server-other-first", size: CGSize(width: 760, height: 860), into: folder) { AgentsView(agent: .other).environment(model) }
            render("key-enter", size: CGSize(width: 480, height: 320), into: folder) {
                EnterAccessKeySheet(server: server, baseURL: "", expected: nil) { _ in }.environment(model)
            }
            server.showForSnapshots(sample.0, tokens: sample.1)
            model.agentModelID = nil
            server.showCloudForSnapshots(CloudStatus(), link: nil)
            render("device-server", size: CGSize(width: 760, height: 1180), into: folder) {
                NavigationStack { DeviceView(source: .server(entry.id)) }.environment(model)
            }
            render("models-list-server", size: CGSize(width: 760, height: 860), into: folder) { NavigationStack { ModelListView() }.environment(model) }
            render("devices-server", size: CGSize(width: 760, height: 420), into: folder) { NavigationStack { DeviceListView() }.environment(model) }
            render("add-model-server", size: CGSize(width: 760, height: 720), into: folder) {
                AddModelChooser(target: .server(entry.id), initial: .pod).environment(model)
            }
            // ModLight Cloud: this Mac and a server side by side, connected, moved and lost.
            let held = CloudStatus(activated: true, url: "https://wise-lynx.modlight.cloud", status: .active, tunnel: .connected, activatedAt: .distantPast)
            _ = try? await model.manager.store.update { $0.cloud = .sample; $0.servers[0].cloudURL = URL(string: "https://wise-lynx.modlight.cloud") }
            model.showCloudForSnapshots(CloudTunnelStatus(state: .connected, lastHandshakeAt: .now))
            await model.reloadState()
            server.showCloudForSnapshots(held, link: nil)
            render("cloud-page", size: CGSize(width: 760, height: 900), into: folder) { cloudSections(entry.id).environment(model) }
            var moved = held
            moved.url = "https://blue-falcon.modlight.cloud"
            server.showCloudForSnapshots(moved, link: nil)
            render("cloud-page-moved", size: CGSize(width: 760, height: 900), into: folder) { cloudSections(entry.id).environment(model) }
            _ = try? await model.manager.store.update { $0.cloud = nil; $0.servers[0].baseURL = URL(string: "https://wise-lynx.modlight.cloud")! }
            await model.reloadState()
            server.showCloudForSnapshots(held, link: nil)
            render("cloud-page-only", size: CGSize(width: 760, height: 760), into: folder) { cloudSections(entry.id).environment(model) }
            server.showCloudForSnapshots(held, link: nil, status: .noDevice)
            render("cloud-page-lost", size: CGSize(width: 760, height: 760), into: folder) { cloudSections(entry.id).environment(model) }
            server.showCloudForSnapshots(held, link: .onServer(code: "MLC-7K3MQ-2XD4P-9TRWB-5"), status: .noDevice)
            render("cloud-page-command", size: CGSize(width: 760, height: 860), into: folder) { cloudSections(entry.id).environment(model) }
            render("server-address", size: CGSize(width: 480, height: 300), into: folder) { ServerAddressSheet(serverID: entry.id).environment(model) }
            _ = try? await model.manager.store.update { $0.servers = [entry] }
            await model.reloadState()
            for (name, link) in [("server-cloud", nil), ("server-cloud-waiting", CloudLinkProgress.waiting(.sample)),
                                 ("server-cloud-failed", .failed(Describe.cloudLinkError(.expired)))] {
                server.showCloudForSnapshots(CloudStatus(), link: link)
                render(name, size: CGSize(width: 720, height: 420), into: folder) {
                    Form { ServerCloudSection(serverID: entry.id) }.formStyle(.grouped).environment(model)
                }
            }
            server.showForSnapshots(sample.0, tokens: sample.1)
            render("overview-server", size: CGSize(width: 820, height: 760), into: folder) { NavigationStack { OverviewView() }.environment(model) }
            render("costs-server", size: CGSize(width: 900, height: 1400), into: folder) { CostsView().environment(model) }
            if let remote = sample.0.models.first {
                model.sampleTelemetry?[remote.id] = sampleTelemetry(gpu: "NVIDIA RTX A6000", memoryGB: 48, cards: 2)
                render("server-model", size: CGSize(width: 720, height: 1180), into: folder) {
                    NavigationStack { ModelDetailView(item: remote) }.environment(model)
                }
                render("server-start", size: CGSize(width: 460, height: 560), into: folder) { StartSheet(model: remote).environment(model) }
            }
            // Right after pairing a new server: bring this Mac's key, rules and models along.
            if let fresh = sampleServer(fresh: true) {
                server.showForSnapshots(fresh.0, tokens: fresh.1)
                render("server-transfer", size: CGSize(width: 560, height: 600), into: folder) {
                    TransferSheet(request: TransferRequest(serverID: entry.id, models: [model.state.models[1].id])).environment(model)
                }
            }
        }
    }

    /// Folds the technical details open or shut, as a launch argument would: nothing is saved.
    private static func showTechnicalDetails(_ on: Bool) {
        var arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments["technicalDetails"] = on
        UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
    }

    /// The cloud part of this Mac's and a server's page, one below the other.
    private static func cloudSections(_ server: UUID) -> some View {
        Form {
            MacCloudSection()
            ServerCloudSection(serverID: server)
        }
        .formStyle(.grouped)
    }

    private static var sampleCards: [RunpodGPUType] {
        let json = [("NVIDIA L40S", "L40S", 48, 0.86), ("NVIDIA A40", "A40", 48, 0.44), ("NVIDIA RTX A6000", "RTX A6000", 48, 0.49),
                    ("NVIDIA L40", "L40", 48, 0.69), ("NVIDIA A100 80GB PCIe", "A100 PCIe", 80, 1.19)].map { id, name, memory, price in
            #"{"id":"\#(id)","name":"\#(name)","manufacturer":"NVIDIA","memory":\#(memory),"secure":true,"community":false,"price":{"secure":\#(price)},"availability":"LOW"}"#
        }
        return (try? JSONDecoder().decode([RunpodGPUType].self, from: Data("[\(json.joined(separator: ","))]".utf8))) ?? []
    }

    /// A server with one running model, as `/admin/state` reports it.
    private static func sampleServer(fresh: Bool = false) -> (ServerSnapshot, [ClientToken])? {
        let started = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-25 * 60))
        let until = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3 * 3600))
        let last = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-90))
        let today = ModlightState.dayKey(.now)
        let json = """
        {"version":"0.18.0","serverTime":"\(started)",
         "models":[{"id":"6F1D2C1E-4E57-4D7B-9A57-7E3E1C1E0001","name":"coder-office","repoId":"Qwen/Qwen3-Coder-30B-A3B-Instruct-AWQ",
           "format":"awq","weightBytes":17400000000,"nativeContextTokens":262144,"toolCallParser":"qwen3_xml","contextTokens":131072,
           "concurrency":2,"goal":"balanced","preferredGPU":{"gpuId":"NVIDIA RTX A6000","cloud":"SECURE","count":2},"preferredGPUName":"2 × RTX A6000",
           "expectedPricePerHour":0.98,"schedule":{"enabled":false,"timezone":"Europe/Berlin","weekdays":[1,2,3,4,5],"startAt":"08:00","stopAt":"18:00","idleStopMinutes":30,"maxRuntimeHours":12},
           "createdAt":"2026-11-21T10:00:00Z","keepDisk":true,"hosting":{"region":"eu","secureOnly":true}},
          {"id":"6F1D2C1E-4E57-4D7B-9A57-7E3E1C1E0002","name":"small-office","repoId":"Qwen/Qwen3-8B-AWQ","format":"awq","weightBytes":6100000000,
           "nativeContextTokens":131072,"toolCallParser":"hermes","contextTokens":32768,"goal":"economical",
           "preferredGPU":{"gpuId":"NVIDIA RTX A6000","cloud":"SECURE","count":1},"expectedPricePerHour":0.49,
           "otherCards":{"allowed":true,"maxPricePerHour":0.75},
           "schedule":{"enabled":true,"timezone":"Europe/Berlin","weekdays":[1,2,3,4,5],"startAt":"08:00","stopAt":"18:00","idleStopMinutes":30,"maxRuntimeHours":12,"alwaysOn":true,"leadMinutes":30},
           "keepDisk":false}],
         "runs":{"6F1D2C1E-4E57-4D7B-9A57-7E3E1C1E0001":{"podId":"srv1","gpuName":"2 × RTX A6000","pricePerHour":0.98,"podStatus":"RUNNING",
           "phase":"ready","engineReady":true,"startedManually":true,"startedAt":"\(started)","runUntil":"\(until)","lastRequestAt":"\(last)",
           "dataCenterId":"EU-SE-1","storagePerHour":0.0137},
          "6F1D2C1E-4E57-4D7B-9A57-7E3E1C1E0002":{"phase":"stopped","engineReady":false,"startedManually":false,"lastReason":"idle-timeout"}},
         "settings":{"dailyLimitUsd":15,"monthlyLimitUsd":200,"heartbeatMinutes":15,"wakeWaitSeconds":600,"deleteStoppedAfterDays":3,
           "wakeOnRequest":true,"hostingRegion":"eu","secureCloudOnly":true,"timezone":"Europe/Berlin","fallbackPriceStepPercent":50,"hasRunpodKey":\(!fresh),"hasHuggingFaceToken":true},
         "spendByDay":{"\(today)":3.4},"spend":{"todayUsd":3.4,"monthUsd":41.2,"dailyLimitUsd":15,"monthlyLimitUsd":200},
         "costPerHour":0.98,"lastClientRequestAt":"\(last)",
         "balance":{"usd":37.8,"spendPerHourUsd":1.21,"spendLimitUsd":80,"checkedAt":"\(last)"}}
        """
        let tokensJSON = """
        [{"id":"t1","name":"OpenCode on the laptop","createdAt":"2026-11-21T10:05:00Z","lastUsedAt":"\(last)","revokedAt":null,"models":null},
         {"id":"t2","name":"n8n","createdAt":"2026-11-21T10:06:00Z","lastUsedAt":null,"revokedAt":null,
          "models":["6F1D2C1E-4E57-4D7B-9A57-7E3E1C1E0002"]}]
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let snapshot = try? decoder.decode(ServerSnapshot.self, from: Data(json.utf8)),
              let tokens = try? decoder.decode([ClientToken].self, from: Data(tokensJSON.utf8)) else { return nil }
        return (snapshot, tokens)
    }

    private static func render<V: View>(_ name: String, size: CGSize, into folder: URL, @ViewBuilder _ view: () -> V) {
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -20_000, y: -20_000), size: size),
                              styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        let host = NSHostingView(rootView: view().frame(width: size.width, height: size.height))
        window.contentView = host
        window.orderFrontRegardless()
        // Lists, tables and forms fill in over a few run-loop passes.
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name).png"))
        window.orderOut(nil)
    }

    /// 30 minutes of a pod at work: bursts of requests with idle gaps, as an agent session looks.
    nonisolated static func sampleTelemetry(gpu: String, memoryGB: Double, cards: Int = 1) -> [PodTelemetry] {
        let now = Date().timeIntervalSince1970
        return (0..<PodTelemetry.historyLimit).map { i in
            // Counted from the end, so the latest sample is in the middle of work.
            let busy = ((PodTelemetry.historyLimit - 1 - i) / 12) % 3 != 2
            let wave = (sin(Double(i) / 2.3) + 1) / 2
            let load = busy ? 55 + 40 * wave : 2
            return PodTelemetry(
                time: now - Double(PodTelemetry.historyLimit - 1 - i) * 10,
                cpuPercent: busy ? 9 + 6 * wave : 1.5,
                memoryUsedBytes: 11.2e9, memoryTotalBytes: 62e9,
                diskUsedBytes: 21.4e9, diskTotalBytes: 40e9,
                gpus: (0..<cards).map { card in
                    PodTelemetry.GPU(index: card, name: gpu, utilPercent: (load - Double(card) * 6).rounded(),
                                     memoryUsedBytes: memoryGB * (0.93 - Double(card) * 0.02) * 1e9, memoryTotalBytes: memoryGB * 1e9,
                                     temperatureC: busy ? 61 - Double(card) * 3 : 38, powerW: busy ? 210 + 80 * wave : 32, powerLimitW: 300)
                },
                engine: PodTelemetry.Engine(running: busy ? 1 + Int(wave * 2) : 0, waiting: 0, kvCachePercent: busy ? 18 + 30 * wave : 0,
                                            promptTokensPerSecond: busy ? 900 * wave : 0, generationTokensPerSecond: busy ? 48 + 14 * wave : 0,
                                            promptTokensTotal: 412_000 + i * 2_400, generationTokensTotal: 18_300 + i * 90,
                                            promptCacheHitPercent: 91.4, promptSpeed: 2_740, generationSpeed: 81))
        }
    }

    /// Two of another Mac's models: one running, one stopped with its disk kept.
    nonisolated static func sampleOtherMacsPods() -> [ForeignPod] {
        func pod(_ id: String, _ name: String, _ status: String, gpu: String, cost: Double, disk: Int) -> ForeignPod? {
            let json = """
            {"id":"\(id)","name":"modlight-\(name)@studio-mac-7c1e","status":"\(status)","cloud":"SECURE","cost":\(cost),"disk":30,
             "gpu":{"id":"\(gpu)","count":1},"mounts":{"persistent":{"size":\(disk),"path":"/workspace"}},
             "env":{"MODLIGHT_API_KEY":"sample","MODLIGHT_MODEL":"Qwen/Qwen3-32B-AWQ","MODLIGHT_SERVED_NAME":"\(name)",
                    "MODLIGHT_ENGINE":"vllm","MODLIGHT_MAX_LEN":"32768"}}
            """
            return (try? JSONDecoder().decode(RunpodPod.self, from: Data(json.utf8))).flatMap(ForeignPod.init)
        }
        // A model the other Mac has set up but not running: no pod, only its record.
        var stopped = ModlightModel(name: "huihui-qwen3.8-27b", repoId: "huihui-ai/Qwen3.8-27B-GGUF", format: .gguf,
                                    weightBytes: 17e9, nativeContextTokens: 262_144, toolCallParser: "qwen3_coder",
                                    reasoningParser: nil, contextTokens: 131_072,
                                    preferredGPU: GPUChoice(gpuId: "NVIDIA A40", cloud: .secure))
        stopped.expectedPricePerHour = 0.44
        let record = RunpodTemplate(id: "t1", name: ModelRecord.name(model: stopped.name, owner: "studio-mac-7c1e"),
                                    env: ModelRecord.env(model: stopped, podKey: "sample", podId: nil))
        return [pod("s1", "qwen3-32b", "RUNNING", gpu: "NVIDIA A40", cost: 0.44, disk: 30),
                pod("s2", "gemma3-27b", "EXITED", gpu: "NVIDIA RTX A6000", cost: 0.49, disk: 26),
                ForeignPod(record: record, pod: nil)].compactMap { $0 }
    }

    nonisolated static func sampleVeniceOffers() -> [APIModelOffer] {
        func offer(_ id: String, _ name: String, _ privacy: APIPrivacy, _ caps: [String], context: Int, input: Double, output: Double,
                   cached: Double? = nil, traits: [String] = []) -> APIModelOffer {
            APIModelOffer(provider: .venice, providerModelId: id, displayName: name, description: nil, contextTokens: context,
                          maxCompletionTokens: 32_768, privacy: privacy, capabilities: caps, traits: traits,
                          pricing: APIPricing(input: input, output: output, cacheRead: cached), removesAt: nil,
                          suggestedName: ModlightModel.suggestedName(for: id))
        }
        return [
            offer("qwen3-coder-480b", "Qwen3 Coder 480B", .private, ["tools", "code"], context: 262_144, input: 0.75, output: 3, cached: 0.375, traits: ["default_code"]),
            offer("zai-org-glm-5-3", "GLM 5.3", .private, ["tools", "reasoning", "code"], context: 202_752, input: 0.6, output: 2.2, cached: 0.11),
            offer("kimi-k3", "Kimi K3", .private, ["tools", "reasoning", "vision"], context: 262_144, input: 0.6, output: 2.5, traits: ["default_reasoning"]),
            offer("qwen-3-8-27b", "Qwen 3.8 27B", .private, ["tools", "vision"], context: 131_072, input: 0.15, output: 0.6),
            offer("venice-uncensored-1-2", "Venice Uncensored 1.2", .private, [], context: 32_768, input: 0.2, output: 0.9),
            offer("claude-sonnet-5-5", "Claude Sonnet 5.5", .anonymized, ["tools", "reasoning", "vision", "code"], context: 1_000_000, input: 3.6, output: 18, cached: 0.36),
        ]
    }

    /// Half an hour of an agent on a Venice model: requests every few seconds with idle gaps, a
    /// growing conversation, the cache catching on in the last ten minutes.
    nonisolated static func sampleAPISamples(pricing: APIPricing) -> [APIRequestSample] {
        let now = Date()
        return (0..<160).compactMap { i in
            let secondsAgo = Double(160 - i) * 11
            if Int(secondsAgo / 60) % 9 == 4 { return nil }
            let prompt = 40_000 + i * 380
            let cached = secondsAgo < 600 ? Int(Double(prompt) * 0.82) : Int(Double(prompt) * 0.08)
            let output = 250 + (i * 37) % 900
            let usage = APIUsage(promptTokens: prompt, completionTokens: output, cachedTokens: cached)
            let ttft = 900 + (i * 53) % 1400
            let speed = 160.0 + Double((i * 17) % 60)
            return APIRequestSample(time: now.addingTimeInterval(-secondsAgo), promptTokens: prompt, cachedTokens: cached,
                                    completionTokens: output, usd: APICost.of(usage, pricing: pricing).usd,
                                    ttftMs: ttft, durationMs: ttft + Int(Double(output) / speed * 1000),
                                    status: i == 97 ? 429 : 200, streamed: true)
        }
    }

    nonisolated static func sampleVeniceAccount() -> APIAccount {
        APIAccount(balances: [.init(currency: "USD", amount: 18.42), .init(currency: "DIEM", amount: 2), .init(currency: "BUNDLED_CREDITS", amount: 0)],
                   tier: "paid", keyExpiration: nil, nextEpochBegins: Calendar.current.startOfDay(for: .now).addingTimeInterval(86_400),
                   rateLimits: [.init(model: "zai-org-glm-5-3", type: "RPM", amount: 50), .init(model: "zai-org-glm-5-3", type: "TPM", amount: 1_000_000)])
    }

    nonisolated static func sampleState() -> ModlightState {
        var state = ModlightState()
        let coder = ModlightModel(name: "qwen3-coder-30b", repoId: "Qwen/Qwen3-Coder-30B-A3B-Instruct-AWQ", format: .awq,
                                  weightBytes: 17.4e9, nativeContextTokens: 262_144, toolCallParser: "qwen3_xml",
                                  reasoningParser: nil, contextTokens: 65_536,
                                  preferredGPU: GPUChoice(gpuId: "NVIDIA L40S", cloud: .secure))
        var small = ModlightModel(name: "qwen3-8b", repoId: "Qwen/Qwen3-8B-AWQ", format: .awq, weightBytes: 6.1e9,
                                  nativeContextTokens: 131_072, toolCallParser: "hermes", reasoningParser: "qwen3",
                                  contextTokens: 32_768, preferredGPU: GPUChoice(gpuId: "NVIDIA GeForce RTX 4090", cloud: .community))
        small.expectedPricePerHour = 0.34
        small.keepDisk = true
        // A ready model at Venice, with a morning of use.
        let glm = sampleVeniceOffers()[1].model(named: "glm-5.3", at: Date().addingTimeInterval(-3600))
        state.models = [coder, small, glm]
        var glmRun = ModelRun()
        glmRun.lastRequestAt = Date().addingTimeInterval(-2)
        state.runs[glm.id] = glmRun
        var run = ModelRun()
        run.podId = "sample"
        run.gpuName = "L40S"
        run.pricePerHour = 0.86
        run.storagePerHour = PodPlan.storagePerHour(for: coder)
        run.podStatus = .running
        run.phase = .ready
        run.engineReady = true
        run.startedAt = Date().addingTimeInterval(-38 * 60)
        run.runUntil = Date().addingTimeInterval(102 * 60)
        run.lastRequestAt = Date().addingTimeInterval(-40)
        state.runs[coder.id] = run
        var stopped = ModelRun()
        stopped.phase = .stopped
        stopped.lastReason = "idle-timeout"
        // Stopped with its disk kept, as the costs view and the overview show it.
        stopped.podId = "sample-kept"
        stopped.podStatus = .exited
        stopped.persistentGB = PodPlan.persistentGB(for: small)
        state.runs[small.id] = stopped
        let calendar = Calendar.current
        for offset in 0..<30 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: .now) else { continue }
            let weekday = calendar.component(.weekday, from: day)
            let amount = weekday == 1 || weekday == 7 ? 0 : [1.2, 2.6, 0.9, 3.4, 1.8][offset % 5]
            state.spendByDay[ModlightState.dayKey(day)] = amount
        }
        for (offset, requests) in [(0, 640), (1, 1200), (2, 180)] {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: .now) else { continue }
            let start = calendar.startOfDay(for: day).addingTimeInterval(8 * 3600)
            let span = max(3600, (offset == 0 ? Date.now : start.addingTimeInterval(10 * 3600)).timeIntervalSince(start))
            for i in 0..<requests {
                let usage = APIUsage(promptTokens: 60_000 + (i % 40) * 1_000, completionTokens: 700, cachedTokens: i % 3 == 0 ? 50_000 : 4_000)
                let at = start.addingTimeInterval(span * Double(i) / Double(requests))
                state.recordAPIUsage(usage, cost: APICost.of(usage, pricing: glm.api!.pricing), model: glm.id, at: at)
            }
        }
        return state
    }
}
