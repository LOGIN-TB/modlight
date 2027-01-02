import ModlightEngine
import SwiftUI

/// The settings' four areas. Providers get a tab of their own with a list, so a new provider adds a
/// row instead of making one long form longer.
enum SettingsTab: String, CaseIterable, Hashable {
    case general, costs, network, providers
}

/// The settings window (⌘,), with the same content as the "Settings" item in the sidebar.
struct SettingsView: View {
    var body: some View {
        SettingsContent()
            .frame(width: 780, height: 560)
    }
}

/// All of Modlight's settings, in tabs. Things that belong to one model (context, card, cache,
/// idle stop) live with that model instead.
struct SettingsContent: View {
    /// The last tab shown, kept across launches (PL-NAV-003).
    @AppStorage("settingsTab") private var tab: SettingsTab = .general
    /// Opens on this tab (for the snapshots, which render before any `onAppear`).
    init(initialTab: SettingsTab? = nil) {
        if let initialTab { UserDefaults.standard.set(initialTab.rawValue, forKey: "settingsTab") }
    }

    var body: some View {
        TabView(selection: $tab) {
            Tab("General", systemImage: "gearshape", value: SettingsTab.general) { GeneralSettings() }
            Tab("Costs & Limits", systemImage: "gauge.with.dots.needle.67percent", value: SettingsTab.costs) { CostSettings() }
            Tab("Network & Access", systemImage: "network", value: SettingsTab.network) { NetworkSettings() }
            Tab("Providers", systemImage: "square.stack.3d.up", value: SettingsTab.providers) { ProvidersPane(source: .local) }
        }
    }
}

// MARK: General

struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    private let updates = Updates.shared

    var body: some View {
        let settings = model.state.settings
        Form {
            Section {
                Toggle("Open ModLight at login", isOn: Binding(get: { model.launchesAtLogin }, set: { model.launchesAtLogin = $0 }))
            }
            Section {
                LabeledContent("Version") {
                    HStack(spacing: 12) {
                        Text(Format.appVersion).textSelection(.enabled)
                        Button("Check for Updates…") { updates.check() }
                            .disabled(!updates.isAvailable || !updates.canCheck)
                    }
                }
                Toggle("Check for updates automatically", isOn: Binding(get: { updates.checksAutomatically }, set: { updates.checksAutomatically = $0 }))
                    .disabled(!updates.isAvailable)
            } header: {
                Text("Updates")
            } footer: {
                if let last = updates.lastCheck {
                    Text("Last checked: \(last.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                LabeledContent("Report a problem, suggest an idea or ask a question") {
                    Button("Send Feedback…") {
                        model.feedbackAbout = .local
                        openWindow(id: "feedback")
                    }
                }
                LabeledContent("Instructions and troubleshooting") {
                    Button("ModLight Help") { openWindow(id: "help") }
                }
            } header: {
                Text("Help and feedback")
            }
            Section {
                Picker("Show money in", selection: Binding(get: { settings.currency },
                                                           set: { v in Task { await model.setCurrency(v) } })) {
                    Text("Euro (€)").tag(Currency.eur)
                    Text("US dollar ($)").tag(Currency.usd)
                }
                LabeledContent("Exchange rate", value: ratesText(model.state.rates))
            } header: {
                Text("Currency")
            } footer: {
                Text("RunPod and Venice bill in US dollars, Hetzner in euros. ModLight converts at the European Central Bank's daily reference rate, so its figures can differ slightly from the invoices. Switching converts the spending limits too.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func ratesText(_ rates: ExchangeRates) -> String {
        let rate = "1 € = \(rates.usdPerEur.formatted(.number.precision(.fractionLength(4)))) $"
        guard let date = rates.date else { return String(localized: "\(rate) (approximate, not read yet)") }
        return String(localized: "\(rate) (ECB, \(date))")
    }
}

// MARK: Costs & Limits

struct CostSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let settings = model.state.settings
        Form {
            Section {
                LimitField(title: "Per day", value: settings.dailyLimit, currency: settings.currency) { v in await model.updateSettings { $0.dailyLimit = v } }
                LimitField(title: "Per month", value: settings.monthlyLimit, currency: settings.currency) { v in await model.updateSettings { $0.monthlyLimit = v } }
            } header: {
                Text("Spending limits")
            } footer: {
                Text("The limits cover pods and API models of every provider together. At a limit, ModLight stops this Mac's pods and refuses requests to API models until the next day or month. Leave a field empty for no limit.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Start a stopped model when an agent asks for it", isOn: Binding(
                    get: { settings.wakeOnRequest },
                    set: { v in Task { await model.updateSettings { $0.wakeOnRequest = v } } }))
            } footer: {
                Text("Off: an agent gets an error until you start the model in ModLight. Pods only; API models need no start.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Text("Safety stops, the region and the extra cost for replacement cards belong to RunPod: Settings → Providers → RunPod. A Hetzner token's monthly limit is entered under Providers → Hetzner.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: Network & Access

struct NetworkSettings: View {
    @Environment(AppModel.self) private var model
    @State private var port = ""
    @State private var confirmingNewKey = false

    var body: some View {
        let settings = model.state.settings
        Form {
            Section {
                Picker("Who may connect", selection: Binding(
                    get: { settings.allowLAN },
                    set: { value in Task { await model.updateSettings { $0.allowLAN = value }; await model.restartGateway() } })) {
                    Text("Only this Mac").tag(false)
                    Text("This Mac and the local network").tag(true)
                }
                .pickerStyle(.radioGroup)
                HStack {
                    TextField("Port", text: $port)
                        .frame(maxWidth: 120)
                    Button("Apply") {
                        guard let value = Int(port), (1024...65535).contains(value) else { return }
                        Task {
                            await model.updateSettings { $0.gatewayPort = value }
                            await model.restartGateway()
                        }
                    }
                    .disabled(Int(port) == settings.gatewayPort)
                }
            } header: {
                Text("Network")
            } footer: {
                Text(settings.allowLAN
                     ? "Other computers connect with the address under Connection and the same key. The connection is not encrypted: use this only in networks you trust, not in public Wi-Fi. macOS may ask once whether ModLight may accept incoming connections."
                     : "Only programs on this Mac can connect. Switch on the local network to use your models from a second computer.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("From anywhere") { CloudSummaryRow(source: .local) }
            Section {
                LabeledContent("ModLight key", value: model.gatewayKey.map { String($0.prefix(7)) + "…" } ?? String(localized: "Not set"))
                Button("Create New ModLight Key…") { confirmingNewKey = true }
            } header: {
                Text("Access for agents")
            } footer: {
                Text("Agents send this key with every request. The full key and ready configurations are under Connection.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { port = String(settings.gatewayPort) }
        .confirmationDialog("Create a new ModLight key?", isPresented: $confirmingNewKey) {
            Button("Create New Key", role: .destructive) { model.newGatewayKey() }
        } message: {
            Text("The current key stops working at once. Paste the new one into every agent's configuration.")
        }
    }
}

// MARK: Shared fields

/// A money limit as a text field, in the currency it is set in; empty means no limit.
struct LimitField: View {
    let title: LocalizedStringKey
    let value: Double?
    var currency: Currency = .usd
    let save: (Double?) async -> Void
    @State private var text = ""

    var body: some View {
        HStack {
            TextField(title, text: $text, prompt: Text("no limit"))
                .onSubmit { commit() }
            Text(Format.symbol(of: currency)).foregroundStyle(.secondary)
        }
        .onAppear { text = Self.text(value) }
        // Switching the currency converts the limit: show the new figure.
        .onChange(of: currency) { text = Self.text(value) }
        .onChange(of: text) { commit() }
    }

    private static func text(_ value: Double?) -> String {
        guard let value else { return "" }
        return value.rounded() == value ? String(format: "%.0f", value) : String(format: "%.2f", value)
    }

    private func commit() {
        let trimmed = text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        let parsed = Double(trimmed)
        guard trimmed.isEmpty || parsed != nil else { return }
        Task { await save(trimmed.isEmpty ? nil : parsed) }
    }
}

/// How much more a replacement card may cost than the chosen one before Modlight asks.
struct FallbackPricePicker: View {
    @Binding var percent: Int

    var body: some View {
        Picker("Another card may cost more by", selection: $percent) {
            Text("Nothing (always ask)").tag(0)
            Text("Up to 25 %").tag(25)
            Text("Up to 50 %").tag(50)
            Text("Up to 100 %").tag(100)
            Text("Up to 200 %").tag(200)
            if ![0, 25, 50, 100, 200].contains(percent) { Text("Up to \(percent) %").tag(percent) }
        }
    }
}
