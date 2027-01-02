import Charts
import ModlightEngine
import SwiftUI

/// What every device costs together, or one of them, and the limits that stop each of them.
struct CostsView: View {
    @Environment(AppModel.self) private var model
    /// One device only; nil for all.
    @State private var filter: Source?

    init(filter: Source? = nil) { _filter = State(initialValue: filter) }

    private var sources: [Source] {
        if let filter, model.sources.contains(filter) { return [filter] }
        return model.sources
    }

    private var keptDisks: [KeptDisk] { sources.flatMap { model.keptDisks(in: $0) } }
    private var models: [ModlightModel] { sources.flatMap { model.models(in: $0) } }
    private var apiModels: [ModlightModel] { models.filter { !$0.isPod } }
    private var podModels: [ModlightModel] { models.filter(\.isPod) }
    /// What API models cost per hour at the moment, from the last 15 minutes.
    private var apiPerHour: Double { apiModels.map { model.apiSummary($0.id).usdPerHour }.reduce(0, +) }

    /// The per-token providers these devices use: with a key or with a model.
    private var providers: [ModelProvider] {
        ModelProvider.apiProviders.filter { p in sources.contains { model.hasKey(p, in: $0) } || apiModels.contains { $0.provider == p } }
    }

    var body: some View {
        let split = sources.reduce(into: [String: (pods: Double, api: Double)]()) { sum, source in
            for (day, part) in model.spendSplitByDay(in: source) {
                sum[day] = ((sum[day]?.pods ?? 0) + part.pods, (sum[day]?.api ?? 0) + part.api)
            }
        }
        let byProvider = sources.reduce(into: [String: [ModelProvider: Double]]()) { sum, source in
            for (day, part) in model.apiSpendByDay(in: source) { sum[day, default: [:]].merge(part, uniquingKeysWith: +) }
        }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                tiles
                CardSection("Spending limits") {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(sources, id: \.self) { DeviceLimits(source: $0, named: !model.servers.isEmpty) }
                    }
                } accessory: {
                    InfoButton("A limit covers all models of a device together. When it is reached, the device stops its running models, does not start them again and refuses requests to ready models until the next day or month.")
                }
                CardSection("Last 30 days") {
                    thirtyDays(split, byProvider)
                } accessory: {
                    InfoButton("ModLight's own count: your own GPUs as price per hour × running time, ready models from the cost or tokens in each answer, euro prices at the day's ECB rate. Your provider accounts show the exact charges, including use outside ModLight.")
                }
                if !apiModels.isEmpty {
                    CardSection("Ready models this month") { apiRanking }
                }
                if !podModels.isEmpty {
                    CardSection("Models on your own GPU") {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(podModels) { item in
                                ModelCostRow(item: item, run: model.run(item.id), keptGB: keptDisks.first { $0.id == item.id }?.gb)
                            }
                            if !keptDisks.isEmpty {
                                Divider()
                                HStack {
                                    Text("Kept disks (\(keptDisks.gb) GB)")
                                    Spacer()
                                    Text(Format.keptDisk(perHour: keptDisks.perHour, perMonth: keptDisks.perMonth)).monospacedDigit()
                                }
                            }
                        }
                    } accessory: {
                        InfoButton("Running models are billed for the GPU and their storage. A stopped model costs nothing unless it keeps its disk: RunPod bills that disk by the hour (0.20 USD per GB and month) until ModLight deletes it after \(model.deleteStoppedAfterDays(in: sources[0])) days without use. These costs are included in the figures above.")
                    }
                }
                HStack(spacing: 16) {
                    Link("Open RunPod billing", destination: Links.runpodBilling)
                    ForEach(providers, id: \.self) { provider in
                        Link("Open \(provider.displayName)", destination: provider.keysPage)
                    }
                }
                .font(.callout)
            }
            .padding(20)
            .frame(maxWidth: 980, alignment: .leading)
        }
        .navigationTitle("Costs")
        .toolbar {
            if !model.servers.isEmpty { ToolbarItem { DevicePicker(selection: $filter) } }
        }
        .task { await model.refreshBalance(); await model.refreshAccounts() }
    }

    /// A spend bar split into pods and each per-token provider; empty while only pods spent.
    static func segments(pods: Double, api: [ModelProvider: Double]) -> [MeterRow.Segment] {
        let used = ModelProvider.apiProviders.filter { (api[$0] ?? 0) > 0 }
        guard !used.isEmpty else { return [] }
        return [.init(String(localized: "Own GPU"), value: pods, color: .green)]
            + used.map { .init($0.displayName, value: api[$0] ?? 0, color: Color(nsColor: $0.activityColor)) }
    }

    /// What is left at a provider, per device that has a key. Devices sharing one account report the
    /// same amount: shown once.
    private func leftPerDevice<T>(_ value: (Source) -> T?, same: (T, T) -> Bool) -> [(source: Source, value: T)] {
        sources.reduce(into: []) { list, source in
            guard let value = value(source), !list.contains(where: { same($0.value, value) }) else { return }
            list.append((source, value))
        }
    }

    private struct AccountEntry: Identifiable {
        let id: String
        let provider: ModelProvider
        let account: APIAccount
        let device: String?
    }

    /// Every provider account of these devices, as one flat list: nested lists leave gaps in the grid.
    private var accounts: [AccountEntry] {
        providers.flatMap { provider in
            let found = leftPerDevice({ model.account(provider, in: $0) }) { a, b in
                // Counted against an entered limit, each device has figures of its own.
                !provider.usesEnteredMonthlyLimit && APIText.balances(a) == APIText.balances(b)
            }
            return found.map { AccountEntry(id: "\(provider.rawValue)-\($0.source)", provider: provider, account: $0.value,
                                            device: found.count > 1 ? model.name(of: $0.source) : nil) }
        }
    }

    private var tiles: some View {
        let spends = sources.map { model.spend(in: $0) }
        let podsPerHour = sources.map { model.costPerHour(in: $0) }.reduce(0, +)
        let credits = leftPerDevice({ ProviderRegistry.runpodBalance(in: $0, model: model) }) { abs($0.usd - $1.usd) < 0.5 }
        return MetricGrid(minimumTileWidth: 150) {
            MetricTile("Cost per hour now", value: Format.perHour(podsPerHour + apiPerHour), symbol: "speedometer",
                       caption: String(localized: "GPU \(Format.money(podsPerHour)) · ready \(Format.money(apiPerHour))"))
            MetricTile("Today", value: Format.money(spends.map(\.todayUsd).reduce(0, +)), symbol: "calendar")
            MetricTile("This month", value: Format.money(spends.map(\.monthUsd).reduce(0, +)), symbol: "calendar.badge.clock")
            ForEach(credits, id: \.source) { source, balance in
                MetricTile(credits.count > 1 ? String(localized: "RunPod credit · \(model.name(of: source))") : String(localized: "RunPod credit"),
                           value: Format.money(balance.usd), symbol: "cpu",
                           caption: balance.hoursLeft.map { String(localized: "lasts about \(APIModelDetailView.runway($0))") }
                                    ?? String(localized: "nothing running"),
                           status: (balance.hoursLeft ?? .infinity) < 24 ? .warning : .normal, tint: .green)
            }
            ForEach(accounts) { entry in
                ProviderBalanceTile(provider: entry.provider, account: entry.account, perHour: perHour(entry.provider), device: entry.device)
            }
        }
    }

    static func limitStatus(_ spent: Double, _ limit: Double?) -> MetricStatus {
        guard let limit, limit > 0 else { return .normal }
        return spent >= limit ? .critical : spent >= limit * 0.8 ? .warning : .normal
    }

    private struct DayPart: Identifiable {
        var id: String { "\(date.timeIntervalSince1970)-\(kind)" }
        let date: Date
        let kind: String
        let usd: Double
    }

    /// What one provider's models cost per hour at the moment.
    private func perHour(_ provider: ModelProvider) -> Double {
        apiModels.filter { $0.provider == provider }.map { model.apiSummary($0.id).usdPerHour }.reduce(0, +)
    }

    private func thirtyDays(_ split: [String: (pods: Double, api: Double)], _ byProvider: [String: [ModelProvider: Double]]) -> some View {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: .now)
        let shown = providers
        let parts: [DayPart] = (0..<30).reversed().flatMap { offset -> [DayPart] in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: start) else { return [] }
            let key = ModlightState.dayKey(date)
            let pods = DayPart(date: date, kind: String(localized: "Own GPU"), usd: split[key]?.pods ?? 0)
            return [pods] + shown.map { DayPart(date: date, kind: $0.displayName, usd: byProvider[key]?[$0] ?? 0) }
        }
        let total = parts.map(\.usd).reduce(0, +)
        let kinds = [String(localized: "Own GPU")] + shown.map(\.displayName)
        let colors = [Color.green] + shown.map { Color(nsColor: $0.activityColor) }
        return Chart(parts) { part in
            BarMark(x: .value("Day", part.date, unit: .day), y: .value("Cost", Format.display(part.usd)))
                .foregroundStyle(by: .value("Kind", part.kind))
        }
        .chartForegroundStyleScale(domain: kinds, range: colors)
        .chartLegend(position: .top, alignment: .leading)
        .chartYAxis { AxisMarks { AxisValueLabel(format: .currency(code: Format.currency.code)); AxisGridLine() } }
        .frame(height: 170)
        .accessibilityLabel(Text("Spending per day, last 30 days, by provider"))
        .accessibilityValue(Text("Total \(Format.money(total))"))
    }

    private var apiRanking: some View {
        let rows = apiModels.map { ($0, model.apiTotals($0.id, period: AppModel.monthKey)) }.sorted { $0.1.usd > $1.1.usd }
        let top = max(rows.first?.1.usd ?? 0, 0.0001)
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(rows, id: \.0.id) { item, totals in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Image(systemName: item.provider.symbol).foregroundStyle(Color(nsColor: item.provider.activityColor)).accessibilityHidden(true)
                        Text(item.name)
                        Spacer()
                        Text(Format.smallMoney(totals.usd)).monospacedDigit()
                    }
                    GeometryReader { geo in
                        Capsule().fill(Color(nsColor: item.provider.activityColor))
                            .frame(width: max(2, geo.size.width * totals.usd / top), height: 6)
                    }
                    .frame(height: 6)
                    .accessibilityHidden(true)
                    Text(totals.requests == 0 ? String(localized: "No requests this month")
                         : String(localized: "\(totals.requests) requests · \(Format.tokenCount(totals.promptTokens + totals.completionTokens)) tokens · cache \(APIModelDetailView.percent(totals.promptTokens > 0 ? Double(totals.cachedTokens) / Double(totals.promptTokens) : 0))"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct ModelCostRow: View {
    let item: ModlightModel
    let run: ModelRun
    let keptGB: Int?

    private var isActive: Bool { run.managedBy == nil && [.creating, .loading, .ready, .stopping].contains(run.phase) }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: isActive ? "lightbulb.max.fill" : "lightbulb")
                .foregroundStyle(isActive ? Color.green : Color.secondary).frame(width: 18).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                Text(caption).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Group {
                if isActive, let price = run.pricePerHour {
                    Text(Format.perHour(price + (run.storagePerHour ?? 0)))
                } else if let keptGB {
                    Text(Format.keptDisk(gb: keptGB))
                } else {
                    Text("nothing")
                }
            }
            .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private var caption: String {
        if let other = run.managedBy { return String(localized: "Managed by \(PodOwner.displayName(of: other))") }
        if isActive {
            if let price = run.pricePerHour, let storage = run.storagePerHour, storage > 0 {
                return String(localized: "Running · \(Format.perHour(price)) GPU + \(Format.storagePerHour(storage)) storage")
            }
            return String(localized: "Running")
        }
        if let keptGB { return String(localized: "Stopped · disk kept (\(keptGB) GB)") }
        return item.keepDisk
            ? String(localized: "Stopped · nothing on disk right now")
            : String(localized: "Stopped · disk not kept")
    }
}

/// What is left at a per-token provider: its balance, or for one counted against an entered monthly
/// limit (Hetzner), that limit less this month's use; with how long it lasts at the current rate.
struct ProviderBalanceTile: View {
    @Environment(AppModel.self) private var model
    let provider: ModelProvider
    let account: APIAccount
    /// What the provider's models cost per hour now, in US dollars.
    let perHour: Double
    /// Named when several devices have an account of their own.
    var device: String?

    var body: some View {
        let left = account.spendableUsd(model.state.rates)
        let hours = left.flatMap { perHour > 0 ? $0 / perHour : nil }
        MetricTile([APIText.balanceTitle(provider), device].compactMap { $0 }.joined(separator: " · "), value: value, symbol: provider.symbol,
                   caption: caption(hours),
                   status: status(hours),
                   tint: Color(nsColor: provider.activityColor))
    }

    private var value: String {
        guard provider.usesEnteredMonthlyLimit, let spent = account.spentThisMonth else { return APIText.balances(account) }
        let currency = Currency(rawValue: spent.currency) ?? .usd
        return Format.money(spent.amount, in: currency)
    }

    private func caption(_ hours: Double?) -> String {
        if provider.usesEnteredMonthlyLimit {
            guard let limit = account.monthlyLimit else { return String(localized: "no limit entered") }
            let currency = Currency(rawValue: limit.currency) ?? .usd
            let left = Format.money(account.amount(limit.currency) ?? 0, in: currency)
            if let hours { return String(localized: "\(left) left · about \(APIModelDetailView.runway(hours))") }
            return String(localized: "\(left) of \(Format.money(limit.amount, in: currency)) left")
        }
        if let hours { return String(localized: "lasts about \(APIModelDetailView.runway(hours))") }
        return String(localized: "nothing in use")
    }

    private func status(_ hours: Double?) -> MetricStatus {
        if provider.usesEnteredMonthlyLimit, let limit = account.monthlyLimit, let spent = account.spentThisMonth, limit.amount > 0 {
            if spent.amount >= limit.amount { return .critical }
            if spent.amount >= limit.amount * 0.8 { return .warning }
        }
        return (hours ?? .infinity) < 2 ? .warning : .normal
    }
}

/// One device's spending today and this month against its limits, and changing them right here.
struct DeviceLimits: View {
    @Environment(AppModel.self) private var model
    let source: Source
    /// Shows the device's name: with more than one device, each has its own limits.
    let named: Bool
    @State private var editing = false

    var body: some View {
        let spend = model.spend(in: source)
        let split = model.spendSplitByDay(in: source)
        let byProvider = model.apiSpendByDay(in: source)
        let month = split.filter { $0.key.hasPrefix(AppModel.monthKey) }.values.map(\.pods).reduce(0, +)
        let monthAPI = byProvider.filter { $0.key.hasPrefix(AppModel.monthKey) }.values
            .reduce(into: [ModelProvider: Double]()) { sum, day in sum.merge(day, uniquingKeysWith: +) }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if named { Label(model.name(of: source), systemImage: source == .local ? "desktopcomputer" : "server.rack").font(.subheadline.weight(.semibold)) }
                Spacer()
                Button("Change Limits…") { editing = true }
                    .disabled(source != .local && source.serverID.flatMap { model.server($0) }?.status != .online)
                    .popover(isPresented: $editing, arrowEdge: .bottom) { LimitsForm(source: source).environment(model) }
            }
            MeterRow("Today", value: spend.todayUsd, limit: spend.dailyLimitUsd,
                     segments: CostsView.segments(pods: split[AppModel.todayKey]?.pods ?? 0, api: byProvider[AppModel.todayKey] ?? [:]))
            MeterRow("This month", value: spend.monthUsd, limit: spend.monthlyLimitUsd, segments: CostsView.segments(pods: month, api: monthAPI))
        }
    }
}

/// The two limits of one device. A server's limits have their own currency, this Mac's follow the app's.
struct LimitsForm: View {
    @Environment(AppModel.self) private var model
    let source: Source

    var body: some View {
        let limits = model.limitSettings(in: source)
        Form {
            LimitField(title: "Per day", value: limits.daily, currency: limits.currency) { v in await save(daily: .some(v)) }
            LimitField(title: "Per month", value: limits.monthly, currency: limits.currency) { v in await save(monthly: .some(v)) }
            if case .server(let id) = source {
                Picker("Currency", selection: Binding(get: { limits.currency }, set: { currency in
                    Task {
                        var change = ServerSettingsChange()
                        change.currency(currency)
                        model.actionError = await model.updateServer(id, change)
                    }
                })) {
                    Text("Euro (€)").tag(Currency.eur)
                    Text("US dollar ($)").tag(Currency.usd)
                }
            }
            Text("Leave a field empty for no limit.").font(.caption).foregroundStyle(.secondary)
            if let error = model.actionError { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
        }
        .formStyle(.grouped)
        .frame(width: 320)
    }

    private func save(daily: Double?? = .none, monthly: Double?? = .none) async {
        switch source {
        case .local:
            await model.updateSettings { settings in
                if let daily { settings.dailyLimit = daily }
                if let monthly { settings.monthlyLimit = monthly }
            }
        case .server(let id):
            var change = ServerSettingsChange()
            if let daily { change.dailyLimit(daily) }
            if let monthly { change.monthlyLimit(monthly) }
            model.actionError = await model.updateServer(id, change)
        }
    }
}
