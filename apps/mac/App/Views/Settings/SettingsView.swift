import ModlightEngine
import SwiftUI

/// The settings window (⌘,), with the same content as "Settings" in the sidebar: only what concerns
/// the app itself. What concerns a device is on the device's page, limits are with the costs.
struct SettingsView: View {
    var body: some View {
        GeneralSettings()
            .frame(width: 600, height: 560)
    }
}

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
                Text("Converted at the European Central Bank's daily rate, so figures can differ slightly from the invoices. This Mac's spending limits are converted too.")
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
