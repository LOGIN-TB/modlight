import ModlightEngine
import SwiftUI

// Settings → Providers: a list by category on the left, one provider's details on the right. The
// same detail view serves this Mac and each server (`source`), so a provider looks the same
// wherever its key lives. A new provider appears here once `ModelProvider` has a case for it.

// MARK: Registry

/// One row of the provider list.
enum ProviderEntry: Hashable, Identifiable {
    case provider(ModelProvider)
    /// Not a provider that runs models: where pods download weights from. Listed with the others
    /// because it is set up the same way, with a token.
    case huggingFace

    var id: String {
        switch self {
        case .provider(let p): p.rawValue
        case .huggingFace: "huggingface"
        }
    }

    var name: String {
        switch self {
        case .provider(let p): p.displayName
        case .huggingFace: "Hugging Face"
        }
    }

    var symbol: String {
        switch self {
        case .provider(let p): p.symbol
        case .huggingFace: "shippingbox"
        }
    }

    var tint: Color {
        switch self {
        case .provider(let p): Color(nsColor: p.activityColor)
        case .huggingFace: .yellow
        }
    }

    var tagline: String {
        switch self {
        case .provider(let p): p.tagline
        case .huggingFace: String(localized: "Where pods download model weights. A token is recommended and needed for gated models.")
        }
    }

    var keyName: String {
        switch self {
        case .provider(.runpod): String(localized: "RunPod API key")
        case .provider(let p): p.keyName
        case .huggingFace: String(localized: "Hugging Face token")
        }
    }
}

/// The list's groups, in order.
enum ProviderCategory: CaseIterable, Identifiable {
    case inferenceAPI, gpuContainer, modelSource

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .inferenceAPI: "Inference APIs"
        case .gpuContainer: "GPU & Containers"
        case .modelSource: "Model Sources"
        }
    }

    var entries: [ProviderEntry] {
        switch self {
        case .inferenceAPI: ModelProvider.allCases.filter { $0.category == .inferenceAPI }.map { .provider($0) }
        case .gpuContainer: ModelProvider.allCases.filter { $0.category == .gpuContainer }.map { .provider($0) }
        case .modelSource: [.huggingFace]
        }
    }
}

/// How a provider stands, shown as symbol, colour and text together (never colour alone).
enum ProviderStatus: Equatable {
    case connected
    case notSetUp(optional: Bool)
    case warning(String)
    case problem(String)

    var text: String {
        switch self {
        case .connected: String(localized: "Connected")
        case .notSetUp(let optional): optional ? String(localized: "Optional") : String(localized: "Not set up")
        case .warning(let text), .problem(let text): text
        }
    }

    var symbol: String {
        switch self {
        case .connected: "checkmark.circle.fill"
        case .notSetUp: "circle.dashed"
        case .warning: "exclamationmark.triangle.fill"
        case .problem: "xmark.octagon.fill"
        }
    }

    var color: Color {
        switch self {
        case .connected: .green
        case .notSetUp: .secondary
        case .warning: .orange
        case .problem: .red
        }
    }
}

@MainActor
enum ProviderRegistry {
    static func hasKey(_ entry: ProviderEntry, in source: Source, model: AppModel) -> Bool {
        let settings = source.serverID.flatMap { model.server($0)?.snapshot?.settings }
        switch entry {
        case .huggingFace: return source == .local ? model.hasHuggingFaceToken : settings?.hasHuggingFaceToken == true
        case .provider(.runpod): return source == .local ? model.hasRunpodKey : settings?.hasRunpodKey == true
        case .provider(let p): return model.hasKey(p, in: source)
        }
    }

    static func runpodBalance(in source: Source, model: AppModel) -> RunpodBalance? {
        switch source {
        case .local: model.localBalance
        case .server(let id): model.server(id)?.snapshot?.balance
        }
    }

    static func status(of entry: ProviderEntry, in source: Source, model: AppModel) -> ProviderStatus {
        guard hasKey(entry, in: source, model: model) else {
            return .notSetUp(optional: entry == .huggingFace)
        }
        switch entry {
        case .huggingFace:
            return .connected
        case .provider(.runpod):
            if let hours = runpodBalance(in: source, model: model)?.hoursLeft, hours < 24 { return .warning(String(localized: "Credit low")) }
            return .connected
        case .provider(let p):
            guard let account = model.account(p, in: source) else { return .connected }
            if p.usesEnteredMonthlyLimit, let limit = account.monthlyLimit, let spent = account.spentThisMonth, limit.amount > 0 {
                if spent.amount >= limit.amount { return .problem(String(localized: "Limit reached")) }
                if spent.amount >= limit.amount * 0.8 { return .warning(String(localized: "Limit nearly reached")) }
            }
            if p.reportsBalance, let usd = account.spendableUsd(model.state.rates), usd < 1 {
                return .warning(String(localized: "Credit low"))
            }
            return .connected
        }
    }
}

extension Source {
    var serverID: UUID? {
        if case .server(let id) = self { return id }
        return nil
    }
}

struct ProviderStatusBadge: View {
    let status: ProviderStatus

    var body: some View {
        // Image and text side by side rather than a Label: a sidebar list tints a Label's icon.
        HStack(spacing: 4) {
            Image(systemName: status.symbol).accessibilityHidden(true)
            Text(status.text)
        }
        .foregroundStyle(status.color)
    }
}

// MARK: List and detail

/// Settings → Providers on this Mac: the list beside the chosen provider's details.
struct ProvidersPane: View {
    @Environment(AppModel.self) private var model
    let source: Source
    @AppStorage("settingsProvider") private var selectedID = ModelProvider.apiProviders[0].rawValue

    private var all: [ProviderEntry] { ProviderCategory.allCases.flatMap(\.entries) }
    private var selection: Binding<ProviderEntry?> {
        Binding(get: { all.first { $0.id == selectedID } ?? all.first },
                set: { if let id = $0?.id { selectedID = id } })
    }

    var body: some View {
        HStack(spacing: 0) {
            List(selection: selection) {
                ForEach(ProviderCategory.allCases) { category in
                    Section(category.title) {
                        ForEach(category.entries) { entry in
                            ProviderRow(entry: entry, status: ProviderRegistry.status(of: entry, in: source, model: model))
                                .tag(entry)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .frame(width: 220)
            Divider()
            if let entry = selection.wrappedValue {
                ProviderDetailView(entry: entry, source: source).id(entry)
            }
        }
    }
}

struct ProviderRow: View {
    let entry: ProviderEntry
    let status: ProviderStatus

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: entry.symbol).foregroundStyle(entry.tint).frame(width: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.name)
                ProviderStatusBadge(status: status).font(.caption)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// Everything about one provider: its status, its key, what is left, its own options and links.
struct ProviderDetailView: View {
    @Environment(AppModel.self) private var model
    let entry: ProviderEntry
    let source: Source
    @State private var editingKey = false
    @State private var confirmingRemove = false
    @State private var message: String?

    private var hasKey: Bool { ProviderRegistry.hasKey(entry, in: source, model: model) }
    private var serverSettings: ServerSettings? { source.serverID.flatMap { model.server($0)?.snapshot?.settings } }

    var body: some View {
        Form {
            Section {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: entry.symbol).font(.title).foregroundStyle(entry.tint).frame(width: 34).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.name).font(.title2.weight(.semibold))
                        Text(entry.tagline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    ProviderStatusBadge(status: ProviderRegistry.status(of: entry, in: source, model: model))
                }
            }
            keySection
            if hasKey { accountSection }
            if entry == .provider(.runpod) { RunpodOptions(source: source) }
            linksSection
        }
        .formStyle(.grouped)
        .sheet(isPresented: $editingKey) { keySheet }
        .confirmationDialog("Remove the \(entry.keyName)?", isPresented: $confirmingRemove) {
            Button("Remove", role: .destructive) { Task { await removeKey() } }
        } message: {
            Text(removeMessage)
        }
    }

    // MARK: Key

    private var keySection: some View {
        Section {
            LabeledContent(entry.keyName, value: hasKey
                           ? (source == .local ? String(localized: "Saved in the keychain") : String(localized: "Saved on the server"))
                           : (entry == .huggingFace ? String(localized: "Not set (optional)") : String(localized: "Not set")))
            HStack {
                Button(hasKey ? "Replace…" : "Add…") { editingKey = true }
                    .disabled(source != .local && model.server(source.serverID!)?.status != .online)
                // RunPod's key stays: without it Modlight could not stop the pods it started.
                if hasKey && entry != .provider(.runpod) {
                    Button("Remove…", role: .destructive) { confirmingRemove = true }
                }
            }
            if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
        } header: {
            Text("Key")
        } footer: {
            Text(source == .local
                 ? "Stored in this Mac's keychain and only ever sent to \(entry.name)."
                 : "Stored encrypted on the server. Modlight on this Mac never reads it back.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var keySheet: some View {
        switch (source, entry) {
        case (.local, .provider(.runpod)):
            KeySheet(onCancel: { editingKey = false }) { RunpodKeyStep(onDone: { editingKey = false }) }
        case (.local, .provider(let p)):
            KeySheet(onCancel: { editingKey = false }) { APIKeyStep(provider: p, onDone: { editingKey = false }) }
        case (.local, .huggingFace):
            KeySheet(onCancel: nil) { HuggingFaceStep(onDone: { editingKey = false }) }
        case (.server(let id), _):
            ServerKeyEntry(entry: entry, serverID: id, onDone: { result in
                editingKey = false
                message = result
            })
        }
    }

    private var removeMessage: String {
        switch entry {
        case .huggingFace: String(localized: "Pods download without an account again, and gated models cannot be loaded.")
        case .provider(let p): String(localized: "\(p.displayName) models stay in Modlight but answer agents with an error until a key is added again.")
        }
    }

    private func removeKey() async {
        switch (source, entry) {
        case (.local, .huggingFace): try? model.saveHuggingFaceToken("")
        case (.local, .provider(let p)): model.removeKey(for: p)
        case (.server(let id), .huggingFace):
            var change = ServerSettingsChange()
            change.huggingFaceToken("")
            message = await model.updateServer(id, change) ?? String(localized: "Removed.")
        case (.server(let id), .provider(let p)):
            var change = ServerSettingsChange()
            change.apiKey("", for: p)
            message = await model.updateServer(id, change) ?? String(localized: "Removed.")
        }
    }

    // MARK: Account

    @ViewBuilder private var accountSection: some View {
        switch entry {
        case .provider(.runpod):
            if let balance = ProviderRegistry.runpodBalance(in: source, model: model) {
                Section("Account") {
                    LabeledContent("Credit", value: Format.money(balance.usd))
                    if let hours = balance.hoursLeft {
                        LabeledContent("Lasts", value: String(localized: "about \(APIModelDetailView.runway(hours)) at the current rate"))
                    }
                }
            }
        case .provider(let p) where p.usesEnteredMonthlyLimit:
            MonthlyLimitSection(provider: p, source: source)
        case .provider(let p):
            if let account = model.account(p, in: source) {
                Section("Account") {
                    LabeledContent("Balance", value: APIText.balances(account))
                    if let tier = account.tier { LabeledContent("Tier", value: tier) }
                    if let expiry = account.keyExpiration { LabeledContent("Key expires", value: Format.time(expiry)) }
                    if source == .local {
                        HStack {
                            if let at = model.accountChecked(p) {
                                Text("Checked \(Format.time(at))").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Check Now") { Task { await model.refreshAccount(p) } }
                        }
                    }
                }
            }
        case .huggingFace:
            EmptyView()
        }
    }

    // MARK: Links

    private var linksSection: some View {
        Section("Links") {
            switch entry {
            case .provider(.runpod):
                Link("Open RunPod settings", destination: Links.runpodAPIKeys)
                Link("Open RunPod billing", destination: Links.runpodBilling)
            case .provider(let p):
                Link("Open \(p.displayName)", destination: p.keysPage)
                if let pricing = p.pricingPage { Link("\(p.displayName) prices", destination: pricing) }
                Link("Create an account", destination: p.signUpPage)
            case .huggingFace:
                Link("Create a token at Hugging Face (Read access is enough)", destination: Links.huggingFaceTokens)
            }
        }
    }
}

/// A key step in a sheet, with Cancel where the step has no way out of its own.
struct KeySheet<Content: View>: View {
    @Environment(AppModel.self) private var model
    let onCancel: (() -> Void)?
    @ViewBuilder let content: Content

    var body: some View {
        content
            .environment(model)
            .padding(20)
            .frame(width: 560, height: 480)
            .overlay(alignment: .topTrailing) {
                if let onCancel {
                    Button("Cancel", action: onCancel).keyboardShortcut(.cancelAction).padding(14)
                }
            }
    }
}

// MARK: Monthly limit (Hetzner)

/// A provider that reports no balance: the monthly limit set for the key at the provider, what
/// Modlight counted against it this month, and what is left.
struct MonthlyLimitSection: View {
    @Environment(AppModel.self) private var model
    let provider: ModelProvider
    let source: Source

    private var limit: Double? {
        switch source {
        case .local: model.state.settings.monthlyLimit(at: provider)
        case .server(let id): model.server(id)?.snapshot?.settings.providerMonthlyLimits?[provider.rawValue]
        }
    }

    var body: some View {
        let account = model.account(provider, in: source)
        Section {
            LimitField(title: "Monthly limit of the token", value: limit, currency: provider.currency) { v in await save(v) }
            if let spent = account?.spentThisMonth {
                LabeledContent("Counted this month", value: Format.money(spent.amount, in: provider.currency))
            }
            if let limit = account?.monthlyLimit {
                LabeledContent("Left", value: Format.money(account?.amount(limit.currency) ?? 0, in: provider.currency))
            }
        } header: {
            Text("This month")
        } footer: {
            Text("\(provider.displayName) reports no balance. Enter the monthly limit you set for the token in the \(provider.displayName) Console; Modlight counts each request at \(provider.displayName)'s prices and shows what is left. Use with the same token outside Modlight is not counted.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func save(_ value: Double?) async {
        switch source {
        case .local:
            let key = provider.rawValue
            await model.updateSettings { $0.providerMonthlyLimits[key] = value }
        case .server(let id):
            var limits = model.server(id)?.snapshot?.settings.providerMonthlyLimits ?? [:]
            limits[provider.rawValue] = value
            var change = ServerSettingsChange()
            change.providerMonthlyLimits(limits)
            model.actionError = await model.updateServer(id, change)
        }
    }
}

// MARK: RunPod's options

/// Where pods may run and how they are kept safe and cheap: the options that belong to RunPod.
struct RunpodOptions: View {
    @Environment(AppModel.self) private var model
    let source: Source

    private struct Values {
        var region: HostingRegion
        var secureOnly: Bool
        var heartbeat: Int
        var deleteAfter: Int
        var fallbackPercent: Int?
    }

    private var values: Values? {
        switch source {
        case .local:
            let s = model.state.settings
            return Values(region: s.hostingRegion, secureOnly: s.secureCloudOnly, heartbeat: s.heartbeatMinutes,
                          deleteAfter: s.deleteStoppedAfterDays, fallbackPercent: s.fallbackPriceStepPercent)
        case .server(let id):
            guard let s = model.server(id)?.snapshot?.settings else { return nil }
            return Values(region: s.hostingRegion, secureOnly: s.secureCloudOnly, heartbeat: s.heartbeatMinutes,
                          deleteAfter: s.deleteStoppedAfterDays, fallbackPercent: s.fallbackPriceStepPercent)
        }
    }

    var body: some View {
        if let v = values {
            Section {
                Picker("Where new pods may run", selection: Binding(get: { v.region }, set: { r in
                    apply(local: { $0.hostingRegion = r }, server: { $0.hosting(HostingPolicy(region: r, secureOnly: v.secureOnly || r != .anywhere)) })
                })) {
                    Text("Anywhere").tag(HostingRegion.anywhere)
                    Text("EU only").tag(HostingRegion.eu)
                    Text("EU and EEA (incl. Iceland, Norway)").tag(HostingRegion.euEEA)
                }
                Toggle("Secure Cloud only", isOn: Binding(get: { v.secureOnly || v.region != .anywhere }, set: { on in
                    apply(local: { $0.secureCloudOnly = on }, server: { $0.hosting(HostingPolicy(region: v.region, secureOnly: on)) })
                }))
                .disabled(v.region != .anywhere)
            } header: {
                Text("Hosting for new models")
            } footer: {
                Text("Each model keeps its own location; change it under Edit. Secure Cloud runs in certified data centers instead of on community hosts, usually at a higher price. With a region chosen, Modlight uses Secure Cloud only and deletes a pod straight away if it landed outside.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Picker("Stop pods without contact after", selection: Binding(get: { v.heartbeat }, set: { m in
                    apply(local: { $0.heartbeatMinutes = m }, server: { $0.heartbeatMinutes(m) })
                })) {
                    ForEach([5, 10, 15, 30, 60], id: \.self) { Text("\($0) minutes").tag($0) }
                }
                Picker("Delete unused stopped pods after", selection: Binding(get: { v.deleteAfter }, set: { d in
                    apply(local: { $0.deleteStoppedAfterDays = d }, server: { $0.deleteStoppedAfterDays(d) })
                })) {
                    ForEach([1, 3, 7, 14, 30], id: \.self) { Text("\($0) days").tag($0) }
                }
                if let percent = v.fallbackPercent {
                    FallbackPricePicker(percent: Binding(get: { percent }, set: { p in
                        apply(local: { $0.fallbackPriceStepPercent = p }, server: { $0.fallbackPriceStepPercent(p) })
                    }))
                }
            } header: {
                Text("Safety and price")
            } footer: {
                Text("Every pod stops itself when it has not heard from Modlight for the set time, for example while this Mac sleeps or the server is down. When the chosen card is taken, Modlight takes another one only up to the set extra cost; above that it asks, or waits for a cheaper card.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func apply(local: @escaping @Sendable (inout ModlightSettings) -> Void, server: (inout ServerSettingsChange) -> Void) {
        switch source {
        case .local:
            Task { await model.updateSettings(local) }
        case .server(let id):
            var change = ServerSettingsChange()
            server(&change)
            Task { model.actionError = await model.updateServer(id, change) }
        }
    }
}

// MARK: Server keys

/// A key for a server: checked by the server against the provider, then stored there.
struct ServerKeyEntry: View {
    @Environment(AppModel.self) private var model
    let entry: ProviderEntry
    let serverID: UUID
    /// Called with the sentence to show, or nil when cancelled.
    let onDone: (String?) -> Void
    @State private var key = ""
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("\(entry.keyName) for \(model.server(serverID)?.entry.name ?? "")").font(.title2.weight(.semibold))
            if case .provider(let p) = entry, p.isAPI {
                VStack(alignment: .leading, spacing: 6) { ForEach(p.keySteps, id: \.self) { Text($0) } }
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(.secondary)
            }
            SecureField(entry.keyName, text: $key)
                .textFieldStyle(.roundedBorder)
                .onSubmit { Task { await save() } }
            if busy { ProgressView("Checking…").controlSize(.small) }
            if let problem { Label(problem, systemImage: "xmark.octagon.fill").foregroundStyle(.red) }
            Spacer()
            HStack {
                Text("The server checks the key and stores it encrypted. Modlight on this Mac never reads it back.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { onDone(nil) }.keyboardShortcut(.cancelAction)
                Button("Check and Save") { Task { await save() } }
                    .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
                    .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy)
            }
        }
        .padding(20)
        .frame(width: 560, height: 420)
    }

    private func save() async {
        guard let server = model.server(serverID) else { return }
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        busy = true
        defer { busy = false }
        problem = nil
        var change = ServerSettingsChange()
        do {
            switch entry {
            case .huggingFace:
                change.huggingFaceToken(trimmed)
                await finish(change, String(localized: "Saved."))
            case .provider(.runpod):
                switch try await server.client(model.keychain).verifyRunpodKey(trimmed) {
                case .valid:
                    change.runpodApiKey(trimmed)
                    await finish(change, String(localized: "Saved. The server can start pods now."))
                case .invalid: problem = String(localized: "RunPod did not accept this key.")
                case .missingPermission: problem = String(localized: "This key may not manage pods. Create one with read and write access.")
                case .unreachable(let why): problem = why
                }
            case .provider(let p):
                switch try await server.client(model.keychain).verifyKey(p, trimmed) {
                case .valid:
                    change.apiKey(trimmed, for: p)
                    await finish(change, String(localized: "Saved. \(p.displayName) models can be added to the server now."))
                case .invalid: problem = String(localized: "\(p.displayName) did not accept this key.")
                case .unreachable(let why): problem = why
                }
            }
        } catch {
            problem = Describe.serverError(error)
        }
    }

    private func finish(_ change: ServerSettingsChange, _ success: String) async {
        if let error = await model.updateServer(serverID, change) {
            problem = error
        } else {
            onDone(success)
        }
    }
}

/// The providers of a server, inside its settings form: one row each, details in a sheet.
struct ServerProvidersSection: View {
    @Environment(AppModel.self) private var model
    let serverID: UUID
    @State private var open: ProviderEntry?

    var body: some View {
        Section {
            ForEach(ProviderCategory.allCases.flatMap(\.entries)) { entry in
                HStack {
                    ProviderRow(entry: entry, status: ProviderRegistry.status(of: entry, in: .server(serverID), model: model))
                    Spacer()
                    Button(ProviderRegistry.hasKey(entry, in: .server(serverID), model: model) ? "Details…" : "Set Up…") { open = entry }
                }
            }
        } header: {
            Text("Providers")
        } footer: {
            Text("The server starts and pays for its pods and API models with its own keys, stored encrypted on the server.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .sheet(item: $open) { entry in
            VStack(spacing: 0) {
                ProviderDetailView(entry: entry, source: .server(serverID))
                Divider()
                HStack {
                    Spacer()
                    Button("Done") { open = nil }.keyboardShortcut(.defaultAction)
                }
                .padding(12)
            }
            .environment(model)
            .frame(width: 600, height: 620)
        }
    }
}
