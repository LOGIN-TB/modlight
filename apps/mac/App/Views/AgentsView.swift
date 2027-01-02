import ModlightEngine
import SwiftUI

/// The agents ModLight writes ready texts for, and every other one that takes an address and a key.
enum CodingAgent: String, CaseIterable, Identifiable {
    case openCode, pi, claudeCode, codex, other
    var id: String { rawValue }

    var name: String {
        switch self {
        case .openCode: "OpenCode"
        case .pi: "pi"
        case .claudeCode: "Claude Code"
        case .codex: "Codex"
        case .other: String(localized: "Another agent")
        }
    }
}

/// Connecting an agent in three steps: which agent, which model, and the finished text to copy.
/// The device follows from the model. The keys agents use are below.
struct AgentsView: View {
    @Environment(AppModel.self) private var model
    /// The last agent chosen, kept across launches.
    @AppStorage("codingAgent") private var stored: CodingAgent = .openCode
    /// Shown instead of the stored one, for the snapshots.
    @State private var preset: CodingAgent?
    /// Where the agent runs, seen from the device the model is on.
    enum Reach: Hashable { case here, network, anywhere }
    @State private var reach: Reach?
    /// Server keys created in this visit: the only time they can be shown.
    @State private var newKeys: [UUID: ClientToken] = [:]
    /// Texts with PASTE-KEY, for someone who pastes a server key they already have.
    @State private var showPlaceholder = false
    @State private var creatingKey: UUID?
    @State private var copied: String?
    @State private var testing = false
    @State private var testResult: String?

    init(agent: CodingAgent? = nil, reach: Reach? = nil) {
        _preset = State(initialValue: agent)
        _reach = State(initialValue: reach)
    }

    private var agent: CodingAgent { preset ?? stored }

    /// The chosen model, else one that runs, else the first.
    private var item: ModlightModel? {
        model.agentModelID.flatMap { model.model($0) } ?? model.allActiveRuns.first?.1 ?? model.allModels.first?.item
    }

    private var source: Source { item.map { model.source(of: $0.id) } ?? .local }
    private var server: ServerMirror? { source.serverID.flatMap { model.server($0) } }

    // MARK: Address and key

    /// From where the chosen model's device can be reached, nearest first.
    private var reaches: [Reach] {
        if let server {
            let cloud = server.snapshot?.cloud?.gatewayURL
            return (server.entry.ownURL == nil && cloud != nil ? [] : [.network]) + (cloud == nil ? [] : [.anywhere])
        }
        return [.here] + (model.networkBaseURLs.isEmpty ? [] : [.network]) + (model.cloudBaseURL == nil ? [] : [.anywhere])
    }

    /// A server is there for agents everywhere, so its address from anywhere comes first.
    private var chosenReach: Reach {
        if let reach, reaches.contains(reach) { return reach }
        return (server == nil ? reaches.first : reaches.last) ?? .here
    }

    private var baseURL: String {
        if let server {
            if chosenReach == .anywhere, let cloud = server.snapshot?.cloud?.gatewayURL { return cloud }
            return server.entry.gatewayURL
        }
        return switch chosenReach {
        case .here: model.localBaseURL
        case .network: model.networkBaseURLs.first ?? model.localBaseURL
        case .anywhere: model.cloudBaseURL ?? model.localBaseURL
        }
    }

    /// The key for the chosen model; nil for a server until one is created here.
    private var key: String? {
        if let server {
            guard let token = newKeys[server.id], let item, token.models?.contains(item.id) ?? true else { return nil }
            return token.token
        }
        return chosenReach == .anywhere ? model.cloudGatewayKey : model.gatewayKey
    }

    /// The configuration, with the chosen model first: agents take the first one as their default.
    private var configs: AgentConfigs {
        var configs: AgentConfigs
        if let server {
            let allowed = newKeys[server.id]?.models
            configs = AgentConfigs(key: key ?? "PASTE-KEY", models: server.models.filter { allowed?.contains($0.id) ?? true },
                                   provider: AgentConfigs.providerID(forServerNamed: server.entry.name), label: "ModLight · \(server.entry.name)")
        } else {
            configs = chosenReach == .anywhere ? model.cloudAgentConfigs : model.localAgentConfigs
        }
        if let item, let index = configs.models.firstIndex(where: { $0.id == item.id }) { configs.models.insert(configs.models.remove(at: index), at: 0) }
        return configs
    }

    // MARK: Page

    var body: some View {
        Group {
            if let item {
                Form {
                    if source == .local, model.gatewayStatus != .running { Section { GatewayStatusLine() } }
                    agentStep
                    modelStep(item)
                    copyStep(item)
                    keySections
                }
                .formStyle(.grouped)
            } else {
                NoModelView()
            }
        }
        .navigationTitle("Agents")
        .task { for server in model.servers { await model.loadTokens(server.id) } }
        .sheet(item: Binding(get: { creatingKey.flatMap { model.server($0) } }, set: { creatingKey = $0?.id })) { server in
            NewAccessKeySheet(server: server) { created in
                newKeys[server.id] = created
                testResult = nil
                Task { await model.loadTokens(server.id) }
            }
        }
        .onChange(of: baseURL) { testResult = nil }
    }

    private var agentStep: some View {
        Section {
            Picker("Agent", selection: Binding(get: { agent }, set: { preset = nil; stored = $0 })) {
                ForEach(CodingAgent.allCases) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if let install = instructions?.installCommand {
                HStack {
                    LabeledContent("Not installed yet?") { Text(install).font(.caption.monospaced()).textSelection(.enabled) }
                    copyButton("install", install)
                }
            }
        } header: {
            Text("1. Choose your agent")
        }
    }

    private func modelStep(_ item: ModlightModel) -> some View {
        let run = model.run(item.id)
        return Section {
            Picker("Model", selection: Binding(get: { item.id }, set: { model.agentModelID = $0 })) {
                ForEach(model.allModels, id: \.item.id) { entry in
                    Text(model.servers.isEmpty ? entry.item.name : "\(entry.item.name) · \(model.name(of: entry.source))").tag(entry.item.id)
                }
            }
            if reaches.count > 1 {
                Picker("The agent runs", selection: Binding(get: { chosenReach }, set: { reach = $0 })) {
                    ForEach(reaches, id: \.self) { Text(title(of: $0)).tag($0) }
                }
            } else if source == .local {
                LabeledContent("The agent runs") {
                    HStack {
                        Text("On this Mac")
                        Button("Somewhere Else…") { model.selection = .device(.local) }
                    }
                }
            }
            if item.isPod, run.managedBy == nil, run.phase == .stopped || run.phase == .failed {
                LabeledContent {
                    Button("Start…") { model.startingModel = item }.disabled(!model.canStart(item))
                } label: {
                    Text("This model is stopped")
                    Text("Start it before the first use: that takes 10–25 minutes, longer than an agent waits.")
                }
            }
            ForEach(instructions?.warnings ?? [], id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("2. Choose the model")
        }
    }

    private func title(of reach: Reach) -> String {
        switch reach {
        case .here: String(localized: "On this Mac")
        case .network: server == nil ? String(localized: "On another computer in your network") : String(localized: "Where it reaches the server directly")
        case .anywhere: String(localized: "Anywhere (ModLight Cloud)")
        }
    }

    private var instructions: AgentInstructions? {
        guard let item else { return nil }
        return AgentInstructions(agent: agent, configs: configs, baseURL: baseURL, agentModel: item)
    }

    @ViewBuilder private func copyStep(_ item: ModlightModel) -> some View {
        Section {
            if let server, key == nil, !showPlaceholder {
                // Without a key the text only produces "401 wrong or missing API key".
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("The agent needs a key for \(server.entry.name)")
                        Text("It is filled into the text as soon as you create it.").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("I Have One") { showPlaceholder = true }
                    Button("Create Key…") { creatingKey = server.id }
                        .buttonStyle(.borderedProminent)
                        .disabled(server.status != .online)
                }
            } else {
                if server != nil {
                    if key == nil {
                        Label("Replace PASTE-KEY with your key before you use this.", systemImage: "key").foregroundStyle(.orange)
                    } else {
                        Label("Copy it now: the server cannot show this key again.", systemImage: "key").foregroundStyle(.orange)
                    }
                }
                if agent == .other {
                    CopyRow(title: "Address", value: baseURL, copied: $copied)
                    KeyRow(title: "Key", key: key ?? "PASTE-KEY", copied: $copied)
                    CopyRow(title: "Model", value: item.name, copied: $copied)
                    DisclosureGroup("As environment variables") { snippets }
                } else {
                    snippets
                }
                HStack {
                    Button("Test Connection") { Task { await test() } }.disabled(testing || key == nil)
                    if testing { ProgressView().controlSize(.small) }
                    if let testResult { Text(testResult).foregroundStyle(.secondary) }
                    Spacer()
                    if let documentation = instructions?.documentation { Link("\(agent.name) documentation", destination: documentation) }
                }
            }
        } header: {
            Text(agent == .other ? "3. Enter these three values in your agent" : "3. Copy the finished text")
        } footer: {
            if agent == .other {
                Text("Choose a custom or OpenAI-compatible provider there, for example in Cline or Aider.").font(.caption).foregroundStyle(.secondary)
            } else if key != nil {
                Text("The text contains your key. Keep it in your home folder, never in a project repository.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var snippets: some View {
        ForEach(instructions?.snippets ?? []) { snippet in
            SnippetBox(snippet: snippet, copied: $copied) {
                if let folder = snippet.folder { Button("Open Folder in Finder") { open(folder) } }
            }
        }
    }

    private func copyButton(_ id: String, _ text: String) -> some View {
        Button(copied == id ? "Copied" : "Copy") { Pasteboard.copy(text); copied = id }
    }

    // MARK: Keys

    @ViewBuilder private var keySections: some View {
        MacKeysSection(copied: $copied)
        ForEach(model.servers) { server in
            Section {
                ForEach(server.tokens.filter { $0.revokedAt == nil }) { TokenRow(server: server, token: $0) }
                Button("New Key…") { creatingKey = server.id }.disabled(server.status != .online)
            } header: {
                HStack(spacing: 6) {
                    Text("Keys for \(server.entry.name)")
                    InfoButton("One key per agent or computer, so you can revoke one without touching the others. A key can be limited to some models. The server keeps only a fingerprint, so a key is shown once.")
                }
            }
        }
    }

    // MARK: Actions

    private func open(_ relative: String) {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(relative, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }

    private func test() async {
        guard let key, let url = URL(string: "\(baseURL)/models") else { return }
        testing = true
        defer { testing = false }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 8
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            testResult = status == 200 ? String(localized: "Works.") : String(localized: "Answered with \(status).")
        } catch {
            testResult = String(localized: "No answer: \(error.localizedDescription)")
        }
    }
}

/// This Mac's keys: one for agents here and in the network, one for agents from anywhere.
private struct MacKeysSection: View {
    @Environment(AppModel.self) private var model
    @Binding var copied: String?
    @State private var renewing: Kind?
    private enum Kind { case here, anywhere }

    var body: some View {
        Section {
            HStack {
                KeyRow(title: model.cloudBaseURL == nil ? "Key" : "On this Mac and in your network", key: model.gatewayKey ?? "", copied: $copied)
                Button("Create New…") { renewing = .here }
            }
            if model.cloudBaseURL != nil {
                HStack {
                    KeyRow(title: "From anywhere", key: model.cloudGatewayKey ?? "", copied: $copied)
                    Button("Create New…") { renewing = .anywhere }
                }
            }
        } header: {
            HStack(spacing: 6) {
                Text("Keys for this Mac")
                InfoButton("Agents send this key with every request. The key for agents from anywhere is a separate one: each works only for its own address.")
            }
        }
        .confirmationDialog("Create a new key?", isPresented: Binding(get: { renewing != nil }, set: { if !$0 { renewing = nil } }), presenting: renewing) { kind in
            Button("Create New Key", role: .destructive) {
                if kind == .here { model.newGatewayKey() } else { model.newCloudGatewayKey() }
            }
        } message: { _ in
            Text("The current key stops working at once. Paste the new one into every agent that uses it.")
        }
    }
}

/// A key, covered until asked for, with its Copy button.
struct KeyRow: View {
    let title: LocalizedStringKey
    let key: String
    @Binding var copied: String?
    @State private var shown = false

    var body: some View {
        HStack {
            LabeledContent(title) {
                Text(shown ? key : String(repeating: "•", count: 16)).font(.body.monospaced()).textSelection(.enabled)
            }
            Button(shown ? "Hide" : "Show") { shown.toggle() }
            Button(copied == key ? "Copied" : "Copy") { Pasteboard.copy(key); copied = key }
        }
    }
}

/// What one agent needs to use a model: where to get it, what to copy where, and what to know first.
struct AgentInstructions {
    let agent: CodingAgent
    let configs: AgentConfigs
    let baseURL: String
    /// The model the Claude Code and Codex snippets are written for.
    let agentModel: ModlightModel?

    var installCommand: String? {
        switch agent {
        case .openCode, .pi, .other: nil
        case .claudeCode: "curl -fsSL https://claude.ai/install.sh | bash"
        case .codex: "npm install -g @openai/codex"
        }
    }

    var documentation: URL? {
        switch agent {
        case .openCode: Links.openCode
        case .pi: Links.pi
        case .claudeCode: Links.claudeCodeGateway
        case .codex: Links.codexConfig
        case .other: nil
        }
    }

    var warnings: [String] {
        guard agent == .claudeCode || agent == .codex else { return [] }
        var list: [String] = []
        if let item = agentModel, item.contextTokens < AgentConfigs.claudeCodeMinimumContext {
            list.append(item.isPod
                ? String(localized: "\(item.name) is set to \(Format.tokens(item.contextTokens)) tokens. These agents send long instructions and need at least 128k, better 200k: choose more context under Edit.")
                : String(localized: "\(item.name) takes at most \(Format.tokens(item.contextTokens)) tokens at \(item.provider.displayName). These agents send long instructions and need at least 128k, better 200k: choose a model with more context."))
        }
        if let item = agentModel, !item.supportsTools {
            list.append(String(localized: "\(item.name) has no tool calls, so the agent cannot edit files or run commands with it."))
        }
        if agent == .claudeCode {
            list.append(String(localized: "Anthropic does not officially support other models in Claude Code. It works through ModLight's Anthropic-compatible route, but web search and some newer features do not."))
        }
        return list
    }

    private var claudeFunction: String { configs.provider == "modlight" ? "claude-modlight" : "claude-\(configs.provider)" }
    private var codexFunction: String { configs.provider == "modlight" ? "codex-modlight" : "codex-\(configs.provider)" }

    /// What to copy for the chosen agent, one box per place it goes, so each copies on its own.
    var snippets: [ConfigSnippet] {
        switch agent {
        case .openCode:
            [ConfigSnippet(id: "opencode", title: String(localized: "For ~/.config/opencode/opencode.json"),
                           hint: String(localized: "If the file has content, merge the \"providers\" entry. Then pick \(configs.provider)/<name> with /models."),
                           content: configs.openCode(baseURL: baseURL), folder: ".config/opencode")]
        case .pi:
            [ConfigSnippet(id: "pi", title: String(localized: "For ~/.pi/agent/models.json"),
                           hint: String(localized: "If the file has content, merge the \"providers\" entry. Then pick the model with /model."),
                           content: configs.pi(baseURL: baseURL), folder: ".pi/agent")]
        case .claudeCode:
            [ConfigSnippet(id: "claude-once", title: String(localized: "Once, in a terminal"),
                           hint: String(localized: "Starts Claude Code with ModLight in this terminal. Plain claude keeps your normal login."),
                           content: configs.claudeCodeOnce(baseURL: baseURL, model: agentModel)),
             ConfigSnippet(id: "claude-function", title: String(localized: "Permanently as \(claudeFunction)"),
                           hint: String(localized: "Add to ~/.zshrc and open a new terminal; from then on \(claudeFunction) starts Claude Code with ModLight."),
                           content: configs.claudeCodeFunction(baseURL: baseURL, model: agentModel))]
        case .codex:
            [ConfigSnippet(id: "codex-provider", title: String(localized: "1. Provider for ~/.codex/config.toml"),
                           hint: String(localized: "Add at the end of the file. Your default provider stays as it is."),
                           content: configs.codexProvider(baseURL: baseURL), folder: ".codex"),
             ConfigSnippet(id: "codex-function", title: String(localized: "2. Function \(codexFunction) for ~/.zshrc"),
                           hint: String(localized: "Add to ~/.zshrc and open a new terminal, then start Codex with \(codexFunction). Plain codex keeps your normal setup."),
                           content: configs.codexFunction(model: agentModel))]
        case .other:
            [ConfigSnippet(id: "environment", title: String(localized: "Environment variables"),
                           hint: String(localized: "For tools that read OpenAI's environment variables, such as Aider: add these lines to ~/.zshrc or run them before the tool."),
                           content: configs.environment(baseURL: baseURL))]
        }
    }
}

/// One piece of configuration and where it goes.
struct ConfigSnippet: Identifiable {
    var id: String
    var title: String
    var hint: String
    var content: String
    /// A folder under the home folder to open in Finder, for snippets that go into a file.
    var folder: String? = nil
}

/// A snippet in its own box with its own Copy button, which copies exactly this box.
struct SnippetBox<Extra: View>: View {
    let snippet: ConfigSnippet
    @Binding var copied: String?
    @ViewBuilder var extra: () -> Extra

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(snippet.title).font(.headline)
                Spacer()
                extra()
                Button(copied == snippet.id ? "Copied" : "Copy") {
                    Pasteboard.copy(snippet.content)
                    copied = snippet.id
                }
                .accessibilityLabel(Text("Copy: \(snippet.title)"))
            }
            Text(snippet.hint).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView(.horizontal) {
                Text(snippet.content)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .fixedSize()
                    .padding(8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 6))
        }
        .padding(.top, 4)
    }
}

struct CopyRow: View {
    let title: LocalizedStringKey
    let value: String
    @Binding var copied: String?

    var body: some View {
        HStack {
            LabeledContent(title) { Text(value).font(.body.monospaced()).textSelection(.enabled) }
            Button(copied == value ? "Copied" : "Copy") { Pasteboard.copy(value); copied = value }
        }
    }
}
