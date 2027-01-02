import ModlightEngine
import SwiftUI

// Per-token providers (Venice, Hetzner): ready models billed per token. The key, the catalog to add
// from, and the texts. A new provider needs a case in `ModelProvider` and its texts here.

// MARK: What the interface says about each provider

extension ModelProvider {
    /// The steps to get a key, shown beside the field.
    var keySteps: [String] {
        switch self {
        case .venice: [
            String(localized: "1. Create an account at venice.ai and add credit: USD credits by card or crypto, or a Pro plan with monthly credits."),
            String(localized: "2. Open Settings → API and click \"Generate New API Key\"."),
            String(localized: "3. Choose the type \"Inference Only\". An expiry date and a daily limit are optional."),
            String(localized: "4. Copy the key and paste it here. Venice shows it only once."),
        ]
        case .hetzner: [
            String(localized: "1. Sign in to the Hetzner Console (or create a Hetzner account) and choose a project."),
            String(localized: "2. Open Inference in the project and create an inference token."),
            String(localized: "3. A monthly limit for the token is optional. If you set one, enter it in ModLight as well, so it shows what is left."),
            String(localized: "4. Copy the token and paste it here. Hetzner shows it only once."),
        ]
        case .runpod: []
        }
    }

    var keyName: String {
        switch self {
        case .hetzner: String(localized: "Hetzner inference token")
        default: String(localized: "\(displayName) API key")
        }
    }

    var keyPlaceholder: String {
        switch self {
        case .venice: String(localized: "Paste the API key (VENICE_INFERENCE_KEY_…)")
        case .hetzner: String(localized: "Paste the inference token")
        case .runpod: String(localized: "Paste the API key")
        }
    }

    /// Where an account is made.
    var signUpPage: URL {
        switch self {
        case .venice: Links.veniceSignUp
        case .hetzner: Links.hetznerSignUp
        case .runpod: Links.runpodConsole
        }
    }

    /// The provider's own price list.
    var pricingPage: URL? {
        switch self {
        case .venice: Links.venicePricing
        case .hetzner: HetznerClient.pricingPage
        case .runpod: nil
        }
    }

    /// The SF Symbol that stands for the provider in lists.
    var symbol: String {
        switch self {
        case .runpod: "cpu"
        case .venice: "sparkles"
        case .hetzner: "building.columns"
        }
    }

    /// One line on what the provider offers, for lists and the setup.
    var tagline: String {
        switch self {
        case .runpod: String(localized: "Rented GPUs for models of your choice, billed per hour.")
        case .venice: String(localized: "Ready models billed per token in US dollars. Private ones keep no data.")
        case .hetzner: String(localized: "Ready models billed per token in euros, hosted in the EU. No prompt or answer is stored.")
        }
    }

    /// It publishes live figures per model (uptime, speed), which the model page shows beside ours.
    var hasPublicFigures: Bool { self == .venice }

    /// All its models run in the EU.
    var hostedInEU: Bool { self == .hetzner }

    /// The provider counts on a limit the user enters, instead of reporting a balance.
    var usesEnteredMonthlyLimit: Bool { isAPI && !reportsBalance }
}

// MARK: Key

/// Enter and check a provider key, with the steps to get one right beside the field.
struct APIKeyStep: View {
    @Environment(AppModel.self) private var model
    let provider: ModelProvider
    let onDone: () -> Void
    var showsSkip = false
    @State private var key = ""
    @State private var checking = false
    @State private var result: APIKeyCheck?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your \(provider.keyName)").font(.title.weight(.semibold))
            VStack(alignment: .leading, spacing: 6) {
                ForEach(provider.keySteps, id: \.self) { Text($0) }
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 16) {
                Link(destination: provider.keysPage) { Label("Open \(provider.displayName)", systemImage: "arrow.up.forward.square") }
                Link(destination: provider.signUpPage) { Label("Create an Account", systemImage: "person.badge.plus") }
            }
            SecureField(provider.keyPlaceholder, text: $key)
                .textFieldStyle(.roundedBorder)
                .onSubmit { Task { await check() } }
            resultView
            Spacer()
            HStack {
                if showsSkip { Button("Skip") { onDone() }.keyboardShortcut(.cancelAction) }
                Text("The key is stored in this Mac's keychain and only ever sent to \(provider.displayName).")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Check and Save") { Task { await check() } }
                    .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
                    .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || checking)
            }
        }
    }

    @ViewBuilder private var resultView: some View {
        if checking {
            ProgressView("Asking \(provider.displayName)…").controlSize(.small)
        } else if let result {
            switch result {
            case .valid(let account):
                if provider.reportsBalance {
                    Label("The key works. Balance: \(APIText.balances(account))", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Label("The key works.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
            case .invalid:
                Label("\(provider.displayName) does not accept this key. Check that it was copied completely, or create a new one.", systemImage: "xmark.octagon.fill")
                    .foregroundStyle(.red)
            case .unreachable(let why):
                Label("\(provider.displayName) could not be reached (\(why)). Check the internet connection and try again.", systemImage: "wifi.exclamationmark")
                    .foregroundStyle(.orange)
            }
        }
    }

    private func check() async {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        checking = true
        defer { checking = false }
        let outcome = await model.saveKey(trimmed, for: provider)
        result = outcome
        if case .valid = outcome {
            key = ""
            try? await Task.sleep(for: .milliseconds(900))
            onDone()
        }
    }
}

// MARK: Text

enum APIText {
    /// What is left at a provider. Venice: "$12.50 · 3.25 DIEM · $1.00 plan credits". A provider
    /// counted against an entered limit: "€37.40 of €50.00 left", or "€12.60 this month" without one.
    static func balances(_ account: APIAccount) -> String {
        if let spent = account.spentThisMonth {
            let currency = Currency(rawValue: spent.currency) ?? .usd
            if let limit = account.monthlyLimit {
                let left = account.amount(limit.currency) ?? max(0, limit.amount - spent.amount)
                return String(localized: "\(Format.money(left, in: currency)) of \(Format.money(limit.amount, in: currency)) left")
            }
            return String(localized: "\(Format.money(spent.amount, in: currency)) this month")
        }
        var parts: [String] = []
        if let usd = account.amount("USD") { parts.append(usd.formatted(.currency(code: "USD").precision(.fractionLength(2)))) }
        if let eur = account.amount("EUR") { parts.append(eur.formatted(.currency(code: "EUR").precision(.fractionLength(2)))) }
        if let diem = account.amount("DIEM"), diem > 0 { parts.append("\(diem.formatted(.number.precision(.fractionLength(0...2)))) DIEM") }
        if let bundled = account.amount("BUNDLED_CREDITS"), bundled > 0 { parts.append(String(localized: "\(Format.money(bundled, in: .usd)) plan credits")) }
        return parts.isEmpty ? String(localized: "none") : parts.joined(separator: " · ")
    }

    /// The tile title for what is left at a provider.
    static func balanceTitle(_ provider: ModelProvider) -> String {
        provider.usesEnteredMonthlyLimit ? String(localized: "\(provider.displayName) this month") : String(localized: "\(provider.displayName) credit")
    }

    static func privacy(_ privacy: APIPrivacy) -> String {
        switch privacy {
        case .private: String(localized: "Private")
        case .anonymized: String(localized: "Anonymized")
        }
    }

    static func privacyHelp(_ privacy: APIPrivacy, provider: ModelProvider = .venice) -> String {
        switch (privacy, provider) {
        case (.private, .hetzner): String(localized: "Runs in Hetzner's data centres in the EU, which keep no prompt or answer.")
        case (.private, _): String(localized: "Runs on hardware that keeps nothing: no prompt or answer is stored.")
        case (.anonymized, _): String(localized: "A third party (for example Anthropic, OpenAI or Google) runs the model. Venice passes the prompt on without who sent it; that provider's terms apply.")
        }
    }

    static func capability(_ name: String) -> String {
        switch name {
        case "tools": String(localized: "Tools")
        case "vision": String(localized: "Images")
        case "reasoning": String(localized: "Reasoning")
        case "code": String(localized: "Code")
        case "embedding": String(localized: "Embeddings")
        default: name
        }
    }

    /// "$0.50 in · $2.00 out per 1M tokens", in the currency the provider sets prices in.
    static func prices(_ pricing: APIPricing) -> String {
        let c = pricing.priceCurrency
        if pricing.output == 0 { return String(localized: "\(Format.perMillion(pricing.input, in: c)) per 1M tokens in") }
        return String(localized: "\(Format.perMillion(pricing.input, in: c)) in · \(Format.perMillion(pricing.output, in: c)) out per 1M tokens")
    }

    static func limit(_ limit: APIAccount.RateLimit) -> String {
        let amount = Int(limit.amount)
        return switch limit.type {
        case "RPM": String(localized: "\(amount) requests a minute")
        case "RPD": String(localized: "\(amount) requests a day")
        case "TPM": String(localized: "\(Format.tokenCount(amount)) tokens a minute")
        default: "\(amount) \(limit.type)"
        }
    }
}

struct PrivacyBadge: View {
    let privacy: APIPrivacy
    var provider: ModelProvider = .venice

    var body: some View {
        HStack(spacing: 4) {
            Label(APIText.privacy(privacy), systemImage: privacy == .private ? "lock.shield" : "eye.slash")
            if provider.hostedInEU { Text("EU").fontWeight(.semibold) }
        }
        .font(.caption)
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(privacy == .private ? Color.green.opacity(0.15) : Color.orange.opacity(0.15), in: Capsule())
        .help(APIText.privacyHelp(privacy, provider: provider))
    }
}

// MARK: Adding

/// "Add Model": a pod for a Hugging Face model, or a ready model at a per-token provider.
struct AddModelChooser: View {
    @Environment(AppModel.self) private var model
    enum Kind: Hashable {
        case pod
        case api(ModelProvider)
    }
    @State private var target: Source
    @State private var kind: Kind?

    init(target: Source, initial: Kind? = nil) {
        _target = State(initialValue: target)
        _kind = State(initialValue: initial)
    }

    private var podPossible: Bool { model.canStart(in: target) }
    private func apiPossible(_ provider: ModelProvider) -> Bool {
        switch target {
        case .local: true
        case .server: model.hasKey(provider, in: target)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if !model.servers.isEmpty {
                // Another device has other keys: start over with what it can run.
                Picker("Runs on", selection: Binding(get: { target }, set: { target = $0; kind = nil })) {
                    ForEach(model.sources, id: \.self) { source in
                        Label(model.name(of: source), systemImage: source == .local ? "desktopcomputer" : "server.rack").tag(source)
                    }
                }
                .pickerStyle(.menu)
                .fixedSize()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.top, 14)
            }
            Picker("Where it runs", selection: Binding(get: { kind ?? defaultKind }, set: { kind = $0 })) {
                Text("Own GPU (RunPod) · per hour").tag(Kind.pod)
                ForEach(ModelProvider.apiProviders, id: \.self) { provider in
                    Text("\(provider.displayName) · per token").tag(Kind.api(provider))
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 20).padding(.top, 14)
            switch kind ?? defaultKind {
            case .pod:
                if podPossible {
                    AddModelSheet(target: target).id(target)
                } else {
                    missing(String(localized: "Your own GPU needs a RunPod key on this device."))
                }
            case .api(let provider):
                if apiPossible(provider) {
                    AddAPIModelView(provider: provider, target: target).id([AnyHashable(provider), AnyHashable(target)])
                } else {
                    missing(String(localized: "\(model.name(of: target)) has no \(provider.keyName) yet."))
                }
            }
        }
    }

    /// Pods where they can start; else the first provider with a key; else pods.
    private var defaultKind: Kind {
        if podPossible { return .pod }
        if let provider = ModelProvider.apiProviders.first(where: { model.hasKey($0, in: target) }) { return .api(provider) }
        return target == .local ? .api(ModelProvider.apiProviders[0]) : .pod
    }

    private func missing(_ text: String) -> some View {
        VStack(spacing: 14) {
            Spacer()
            Text(text).foregroundStyle(.secondary)
            Button("Add Key…") {
                model.showingAddModel = false
                model.selection = .device(target)
            }
            .buttonStyle(.glassProminent)
            Spacer()
            HStack {
                Spacer()
                Button("Cancel") { model.showingAddModel = false }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 760, height: 600)
    }
}

/// A provider's catalog with search and filters; pick one, name it, add it. Nothing is charged
/// until an agent uses it.
struct AddAPIModelView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let provider: ModelProvider
    let target: Source

    @State private var query = ""
    @State private var includeAnonymized = false
    @State private var needed: Set<String> = []
    @State private var loading = false
    @State private var loadError: String?
    @State private var selected: APIModelOffer.ID?
    @State private var name = ""
    @State private var nameEdited = false
    @State private var showingKey = false
    @State private var saving = false
    /// Entered by the user for a model whose price Modlight does not know yet.
    @State private var priceIn: Double?
    @State private var priceOut: Double?

    init(provider: ModelProvider, target: Source, selected: APIModelOffer.ID? = nil) {
        self.provider = provider
        self.target = target
        _selected = State(initialValue: selected)
    }

    private var catalog: [APIModelOffer] { model.catalog(provider, for: target) }
    private var hasAnonymized: Bool { catalog.contains { $0.privacy == .anonymized } }

    /// The capabilities to filter by: those the catalog has, in a fixed order.
    private var filters: [String] {
        let present = Set(catalog.flatMap(\.capabilities))
        return ["tools", "code", "reasoning", "vision", "embedding"].filter(present.contains)
    }

    private var offers: [APIModelOffer] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        return catalog
            .filter { includeAnonymized || $0.privacy == .private }
            .filter { needed.isSubset(of: Set($0.capabilities)) }
            .filter { offer in
                let text = "\(offer.displayName) \(offer.providerModelId) \(offer.description ?? "")".lowercased()
                return words.allSatisfy { text.contains($0) }
            }
            .sorted { a, b in
                let ta = a.traits.contains { $0.hasPrefix("default") }, tb = b.traits.contains { $0.hasPrefix("default") }
                return ta != tb ? ta : a.displayName.localizedStandardCompare(b.displayName) == .orderedAscending
            }
    }

    private var chosen: APIModelOffer? { catalog.first { $0.id == selected } }
    private var takenNames: Set<String> { Set(model.models(in: target).map(\.name)) }
    private var nameProblem: String? {
        if name.isEmpty { return nil }
        if !ModlightModel.isValidName(name) { return String(localized: "Lowercase letters, digits, \".\", \"_\" and \"-\".") }
        if takenNames.contains(name) { return String(localized: "There is already a model with this name.") }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add a \(provider.displayName) Model").font(.title2.weight(.semibold))
                    if case .server = target {
                        Label("On \(model.name(of: target))", systemImage: "server.rack").font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let pricing = provider.pricingPage {
                    Link("\(provider.displayName) prices", destination: pricing).font(.callout)
                }
            }
            .padding(20)
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                if target == .local && !model.hasKey(provider) {
                    HStack {
                        Label("Add your \(provider.keyName), so agents can use what you add here.", systemImage: "key")
                        Spacer()
                        Button("Add Key…") { showingKey = true }
                    }
                    .padding(10)
                    .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                }
                HStack {
                    TextField("Search, e.g. qwen, coder, glm", text: $query).textFieldStyle(.roundedBorder)
                    if hasAnonymized {
                        Toggle("Include anonymized", isOn: $includeAnonymized)
                            .help(APIText.privacyHelp(.anonymized))
                    }
                }
                HStack(spacing: 6) {
                    Text("Needs:").foregroundStyle(.secondary)
                    ForEach(filters, id: \.self) { capability in
                        Toggle(APIText.capability(capability), isOn: Binding(
                            get: { needed.contains(capability) },
                            set: { if $0 { needed.insert(capability) } else { needed.remove(capability) } }))
                            .toggleStyle(.button)
                            .controlSize(.small)
                    }
                    Spacer()
                    if loading { ProgressView().controlSize(.small) }
                    Text("\(offers.count) models").font(.caption).foregroundStyle(.secondary)
                    Button("Refresh", systemImage: "arrow.clockwise") { Task { await load() } }
                        .controlSize(.small)
                        .disabled(loading)
                        .help(refreshHelp)
                }
                if let loadError, !catalog.isEmpty {
                    Label("\(loadError) The list below may be out of date.", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
                List(offers, selection: $selected) { offer in
                    APIOfferRow(offer: offer).tag(offer.id)
                }
                .overlay {
                    if loading && catalog.isEmpty { ProgressView("Reading \(provider.displayName)'s catalog…") }
                    else if let loadError, catalog.isEmpty {
                        VStack(spacing: 8) {
                            Label(loadError, systemImage: "wifi.exclamationmark").foregroundStyle(.orange)
                            Button("Try Again") { Task { await load() } }
                        }
                    } else if offers.isEmpty && !loading {
                        Text(includeAnonymized || !hasAnonymized ? "Nothing matches." : "Nothing matches among the private models. Include anonymized ones?")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider()
            footer
        }
        .frame(width: 760, height: 600)
        // Providers add, rename and retire models: read the list each time the sheet opens.
        .task { if Snapshots.requestedDirectory == nil { await load() } }
        .onChange(of: selected) {
            if !nameEdited, let chosen { name = uniqueName(chosen.suggestedName) }
            priceIn = nil
            priceOut = nil
        }
        .onChange(of: model.hasKey(provider)) { Task { await load() } }
        .sheet(isPresented: $showingKey) {
            APIKeyStep(provider: provider, onDone: { showingKey = false }, showsSkip: true)
                .environment(model)
                .padding(20)
                .frame(width: 560, height: 460)
        }
    }

    private var refreshHelp: String {
        guard let read = model.catalogRead(provider, for: target) else { return String(localized: "Reads the current models from \(provider.displayName).") }
        return String(localized: "Reads the current models from \(provider.displayName). Last read \(read.formatted(date: .abbreviated, time: .shortened)).")
    }

    /// A model without a known price is added with the one the user enters, so its costs count.
    private var pricesMissing: Bool {
        guard chosen?.isUnpriced == true else { return false }
        guard let priceIn, let priceOut else { return true }
        return priceIn < 0 || priceOut < 0
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let chosen, chosen.isUnpriced {
                HStack(spacing: 10) {
                    Text("ModLight does not know this model's price yet. Enter it from \(provider.displayName)'s price page, per 1M tokens, so costs and limits are right.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    TextField("In", value: $priceIn, format: .number, prompt: Text("In")).frame(width: 70)
                    TextField("Out", value: $priceOut, format: .number, prompt: Text("Out")).frame(width: 70)
                    Text(verbatim: chosen.pricing.priceCurrency.code).foregroundStyle(.secondary)
                }
                .textFieldStyle(.roundedBorder)
            }
            actions
        }
        .padding(16)
    }

    private var actions: some View {
        HStack(spacing: 10) {
            if let chosen {
                VStack(alignment: .leading, spacing: 2) {
                    Text(chosen.displayName).font(.callout.weight(.medium))
                    Text(chosen.isUnpriced ? String(localized: "Price not known yet") : APIText.prices(chosen.pricing)).font(.caption).foregroundStyle(.secondary)
                }
                TextField("Name for agents", text: Binding(get: { name }, set: { name = $0; nameEdited = true }))
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 220)
                if let nameProblem { Text(nameProblem).font(.caption).foregroundStyle(.red) }
            } else {
                Text("Choose a model. Nothing is charged until an agent uses it.").foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Add Model") { Task { await add() } }
                .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
                .disabled(chosen == nil || name.isEmpty || nameProblem != nil || pricesMissing || saving)
        }
    }

    private func uniqueName(_ base: String) -> String {
        let start = ModlightModel.isValidName(base) ? base : "\(provider.rawValue)-model"
        var candidate = start
        var n = 2
        while takenNames.contains(candidate) { candidate = "\(start)-\(n)"; n += 1 }
        return candidate
    }

    private func load() async {
        loading = true
        loadError = nil
        defer { loading = false }
        do {
            try await model.loadCatalog(provider, for: target, force: true)
        } catch {
            loadError = String(localized: "\(provider.displayName)'s catalog could not be read.")
        }
    }

    private func add() async {
        guard var chosen, !pricesMissing else { return }
        if chosen.isUnpriced, let priceIn, let priceOut {
            chosen.pricing.input = priceIn
            chosen.pricing.output = priceOut
        }
        saving = true
        defer { saving = false }
        if await model.save(chosen.model(named: name), to: target) { dismiss() }
    }
}

struct APIOfferRow: View {
    let offer: APIModelOffer

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(offer.displayName).font(.body.weight(.medium))
                    PrivacyBadge(privacy: offer.privacy, provider: offer.provider)
                }
                Text(offer.providerModelId).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                HStack(spacing: 6) {
                    ForEach(offer.capabilities, id: \.self) { Text(APIText.capability($0)).font(.caption2).foregroundStyle(.secondary) }
                    if let removes = offer.removesAt {
                        Label("Retired on \(removes.formatted(date: .abbreviated, time: .omitted))", systemImage: "calendar.badge.exclamationmark")
                            .font(.caption2).foregroundStyle(.orange)
                    }
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                let c = offer.pricing.priceCurrency
                if offer.isUnpriced {
                    Text("Price not known yet").font(.callout).foregroundStyle(.orange)
                } else {
                    // Embedding models bill only what goes in.
                    Text(offer.pricing.output > 0
                         ? "\(Format.perMillion(offer.pricing.input, in: c)) / \(Format.perMillion(offer.pricing.output, in: c))"
                         : Format.perMillion(offer.pricing.input, in: c))
                        .font(.callout.monospacedDigit())
                        .help(offer.pricing.output > 0 ? "Per million tokens in / out" : "Per million tokens in")
                }
                Text("\(Format.tokens(offer.contextTokens)) context").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

/// Renaming an API model; there is nothing else to edit.
struct RenameAPIModelSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: ModlightModel
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rename \(item.name)").font(.title2.weight(.semibold))
            TextField("Name for agents", text: $name).textFieldStyle(.roundedBorder)
            Text("Agents use this name in the model field. Change it in their configuration too.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    var renamed = item
                    renamed.name = name
                    Task { if await model.save(renamed) { dismiss() } }
                }
                .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
                .disabled(!ModlightModel.isValidName(name) || model.models(in: model.source(of: item.id)).contains { $0.name == name && $0.id != item.id })
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear { name = item.name }
    }
}
