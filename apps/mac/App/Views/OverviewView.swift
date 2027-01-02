import ModlightEngine
import SwiftUI

/// The first thing the app shows. Until a model is there: three steps and nothing else. After that:
/// what needs the user, what runs, and what it costs. Everything else has its own page.
struct OverviewView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            if steps.contains(where: { !$0.done }) { stepsSection }
            if !model.allModels.isEmpty || model.servers.contains(where: { $0.status != .online }) {
                let notices = model.notices
                if !notices.isEmpty {
                    Section("Needs your attention") { ForEach(notices) { NoticeRow(notice: $0) } }
                }
                runningSection
                costSection
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Overview")
    }

    // MARK: First steps

    private struct Step: Identifiable {
        let id: Int
        let title: LocalizedStringKey
        let detail: LocalizedStringKey
        let done: Bool
        let action: LocalizedStringKey
        let run: @MainActor () -> Void
    }

    /// Done counts on this Mac or on any server: someone who works through a server has connected a
    /// provider, added a model and connected an agent there.
    private var steps: [Step] {
        let snapshots = model.servers.compactMap(\.snapshot)
        let agentSeen = model.state.lastClientRequestAt != nil || snapshots.contains { $0.lastClientRequestAt != nil }
        return [
            Step(id: 1, title: "Connect a provider", detail: "RunPod rents you a GPU by the hour. Venice and Hetzner have ready models, billed by use.",
                 done: model.canAddAnywhere, action: "Connect…") { model.showingSetup = true },
            Step(id: 2, title: "Add a model", detail: "ModLight shows what each one costs before you decide.",
                 done: !model.allModels.isEmpty, action: "Add Model…") { model.addModel() },
            Step(id: 3, title: "Connect your agent", detail: "Choose your agent and copy the finished text.",
                 done: agentSeen, action: "Connect Agent…") { model.selection = .agents },
        ]
    }

    private var stepsSection: some View {
        let next = steps.first { !$0.done }?.id
        return Section {
            ForEach(steps) { step in
                HStack(spacing: 12) {
                    Image(systemName: step.done ? "checkmark.circle.fill" : "\(step.id).circle")
                        .font(.title2)
                        .foregroundStyle(step.done ? AnyShapeStyle(.green) : step.id == next ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .accessibilityLabel(step.done ? Text("Done") : Text("Step \(step.id)"))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(step.title).font(.headline)
                        if !step.done { Text(step.detail).font(.callout).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    // One clear thing to do: only the next step has a button.
                    if step.id == next { Button(step.action) { step.run() }.buttonStyle(.borderedProminent) }
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text("Get started in three steps")
        }
    }

    // MARK: Running

    private var runningSection: some View {
        let active = model.allActiveRuns
        let answering = model.activeAPIModels
        return Section("Running now") {
            if active.isEmpty && answering.isEmpty {
                HStack {
                    Label("Nothing is running.", systemImage: "moon.zzz").foregroundStyle(.secondary)
                    Spacer()
                    startMenu
                }
            }
            ForEach(active, id: \.1.id) { source, item, run in
                HStack(spacing: 12) {
                    Button { model.selection = .model(item.id) } label: {
                        HStack(spacing: 8) {
                            PhaseIcon(phase: run.phase)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 8) {
                                    Text(item.name).font(.headline)
                                    DeviceLabel(source: source)
                                }
                                Text(line(run)).font(.callout).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    ModelActions(item: item, run: run).fixedSize()
                }
                .padding(.vertical, 2)
            }
            ForEach(answering, id: \.model.id) { entry in
                APIActivityRow(source: entry.source, item: entry.model, inFlight: entry.inFlight)
            }
        }
    }

    private func line(_ run: ModelRun) -> String {
        var parts = [PhaseText.summary(run)]
        if let price = run.pricePerHour {
            parts.append(Format.perHour(price))
            if let started = run.startedAt {
                parts.append(String(localized: "\(Format.money(GPUSuggestion.cost(pricePerHour: price, from: started, until: .now))) so far"))
            }
        }
        return parts.joined(separator: " · ")
    }

    /// The stopped models that can start right away.
    @ViewBuilder private var startMenu: some View {
        let stopped = model.allModels.filter { model.canStart($0.item) && [.stopped, .failed].contains(model.run($0.item.id).phase) }
        if stopped.count == 1, let only = stopped.first {
            Button("Start \(only.item.name)…") { model.startingModel = only.item }
        } else if !stopped.isEmpty {
            Menu("Start a Model") {
                ForEach(stopped, id: \.item.id) { entry in
                    Button(model.servers.isEmpty ? entry.item.name : "\(entry.item.name) · \(model.name(of: entry.source))") { model.startingModel = entry.item }
                }
            }
            .fixedSize()
        }
    }

    // MARK: Costs

    private var costSection: some View {
        let spends = model.sources.map { model.spend(in: $0) }
        let apiPerHour = model.allModels.filter { !$0.item.isPod }.map { model.apiSummary($0.item.id).usdPerHour }.reduce(0, +)
        return Section {
            MetricGrid(minimumTileWidth: 140) {
                MetricTile("Right now", value: Format.perHour(model.totalCostPerHour + apiPerHour), symbol: "speedometer")
                MetricTile("Today", value: Format.money(spends.map(\.todayUsd).reduce(0, +)), symbol: "calendar",
                           caption: limit(spends, \.dailyLimitUsd), status: status(spends, \.todayUsd, \.dailyLimitUsd))
                MetricTile("This month", value: Format.money(spends.map(\.monthUsd).reduce(0, +)), symbol: "calendar.badge.clock",
                           caption: limit(spends, \.monthlyLimitUsd), status: status(spends, \.monthUsd, \.monthlyLimitUsd))
            }
            .padding(.vertical, 4)
        } header: {
            HStack {
                Text("Costs")
                Spacer()
                Button("Details and Limits") { model.selection = .costs }.buttonStyle(.link).font(.callout)
            }
        }
    }

    /// "of 20 €" for a single device; several have a limit each, shown with the costs.
    private func limit(_ spends: [Spend], _ path: KeyPath<Spend, Double?>) -> String? {
        guard spends.count == 1 else { return spends.contains { $0[keyPath: path] != nil } ? nil : String(localized: "no limit") }
        return spends[0][keyPath: path].map { String(localized: "of \(Format.money($0))") } ?? String(localized: "no limit")
    }

    /// The device closest to its limit decides the colour.
    private func status(_ spends: [Spend], _ spent: KeyPath<Spend, Double>, _ limit: KeyPath<Spend, Double?>) -> MetricStatus {
        let all = spends.map { CostsView.limitStatus($0[keyPath: spent], $0[keyPath: limit]) }
        return all.contains(.critical) ? .critical : all.contains(.warning) ? .warning : .normal
    }
}

// MARK: Notices

/// Something that needs the user, with the one place to settle it.
struct Notice: Identifiable {
    let id: String
    var serious = false
    let text: String
    let action: LocalizedStringKey
    let run: @MainActor () -> Void
}

extension AppModel {
    /// Everything that keeps models from working or is about to, most pressing first.
    var notices: [Notice] {
        var list: [Notice] = []
        if case .failed = gatewayStatus {
            list.append(Notice(id: "gateway", serious: true, text: String(localized: "Agents cannot connect to this Mac: its port is taken."),
                               action: "Show Device") { self.selection = .device(.local) })
        }
        for server in servers {
            let name = server.entry.name
            let text: String? = switch server.status {
            case .online, .connecting: nil
            case .notPaired: String(localized: "\(name) no longer accepts this Mac.")
            case .unreachable, .noDevice, .tunnelDown: String(localized: "\(name) cannot be reached.")
            }
            if let text { list.append(Notice(id: "server-\(server.id)", serious: true, text: text, action: "Show Device") { self.selection = .device(.server(server.id)) }) }
        }
        for source in sources {
            let spend = spend(in: source)
            let reached = CostsView.limitStatus(spend.todayUsd, spend.dailyLimitUsd) == .critical || CostsView.limitStatus(spend.monthUsd, spend.monthlyLimitUsd) == .critical
            let near = CostsView.limitStatus(spend.todayUsd, spend.dailyLimitUsd) == .warning || CostsView.limitStatus(spend.monthUsd, spend.monthlyLimitUsd) == .warning
            if reached || near {
                let text = servers.isEmpty
                    ? (reached ? String(localized: "A spending limit is reached: nothing starts until the next day or month.") : String(localized: "A spending limit is nearly reached."))
                    : (reached ? String(localized: "\(name(of: source)): a spending limit is reached, nothing starts until the next day or month.")
                               : String(localized: "\(name(of: source)): a spending limit is nearly reached."))
                list.append(Notice(id: "limit-\(source)", serious: reached, text: text, action: "Show Costs") { self.selection = .costs })
            }
            for entry in ProviderCategory.allCases.flatMap(\.entries) {
                guard case .provider(let provider) = entry else { continue }
                let needed = models(in: source).contains { $0.provider == provider }
                switch ProviderRegistry.status(of: entry, in: source, model: self) {
                case .warning(let text), .problem(let text):
                    list.append(Notice(id: "provider-\(source)-\(entry.id)", text: servers.isEmpty ? "\(entry.name): \(text)" : "\(entry.name) · \(name(of: source)): \(text)",
                                       action: "Show Device") { self.selection = .device(source) })
                case .notSetUp where needed && (source == .local || source.serverID.flatMap { server($0) }?.snapshot != nil):
                    list.append(Notice(id: "provider-\(source)-\(entry.id)", serious: true,
                                       text: servers.isEmpty ? String(localized: "Your \(entry.name) models need a key.")
                                                             : String(localized: "The \(entry.name) models on \(name(of: source)) need a key."),
                                       action: "Add Key…") { self.selection = .device(source) })
                default: break
                }
            }
        }
        for (_, item) in allModels {
            if run(item.id).phase == .failed {
                list.append(Notice(id: "failed-\(item.id)", serious: true, text: String(localized: "\(item.name) could not start."),
                                   action: "Show Model") { self.selection = .model(item.id) })
            }
            if let removes = item.api?.removesAt {
                list.append(Notice(id: "retires-\(item.id)", text: String(localized: "\(item.provider.displayName) retires \(item.name) on \(removes.formatted(date: .long, time: .omitted))."),
                                   action: "Show Model") { self.selection = .model(item.id) })
            }
        }
        return list.sorted { $0.serious && !$1.serious }
    }
}

private struct NoticeRow: View {
    let notice: Notice

    var body: some View {
        HStack {
            Label {
                Text(notice.text).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: notice.serious ? "exclamationmark.triangle.fill" : "exclamationmark.circle")
                    .foregroundStyle(notice.serious ? .red : .orange)
            }
            Spacer()
            Button(notice.action) { notice.run() }
        }
    }
}

/// An API model answering now: its live token flow, requests in flight and what it costs per hour.
struct APIActivityRow: View {
    @Environment(AppModel.self) private var model
    let source: Source
    let item: ModlightModel
    let inFlight: Int

    var body: some View {
        let live = model.apiSummary(item.id)
        let tint = Color(nsColor: item.provider.activityColor)
        Button { model.selection = .model(item.id) } label: {
            HStack(spacing: 12) {
                Image(systemName: "sparkles").foregroundStyle(tint).frame(width: 20).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.name).font(.headline)
                        DeviceLabel(source: source)
                    }
                    Text(line(live)).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Sparkline(values: live.minutes.map { Double($0.newInput + $0.cachedInput + $0.output) }, color: tint)
                    .frame(width: 120, height: 28)
                StatusPill(inFlight > 0 ? .active(inFlight) : .ready, tint: tint,
                           label: inFlight > 0 ? String(localized: "\(inFlight) requests running") : String(localized: "just used"))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private func line(_ live: APITelemetrySummary) -> String {
        var parts = [item.provider.displayName]
        if live.usdPerHour > 0 { parts.append(Format.perHour(live.usdPerHour)) }
        if let speed = live.tokensPerSecondMedian { parts.append(String(localized: "\(Int(speed.rounded())) tok/s")) }
        if let cache = live.cacheShare { parts.append(String(localized: "cache \(APIModelDetailView.percent(cache))")) }
        return parts.joined(separator: " · ")
    }
}
