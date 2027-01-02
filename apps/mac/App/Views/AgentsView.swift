import ModlightEngine
import SwiftUI

/// The agents ModLight writes ready texts for, and every other one that takes an address and a key.
enum CodingAgent: String, CaseIterable, Identifiable {
    case openCode, pi, claudeCode, codex, hermes, openClaw, other
    var id: String { rawValue }

    var name: String {
        switch self {
        case .openCode: "OpenCode"
        case .pi: "pi"
        case .claudeCode: "Claude Code"
        case .codex: "Codex"
        case .hermes: "Hermes"
        case .openClaw: "OpenClaw"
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
    /// The access key chosen per server, kept across launches: "server=key" lines.
    @AppStorage("agentKeys") private var chosenKeys = ""
    @State private var showKey = false
    @State private var creatingKey: UUID?
    @State private var enteringKey: UUID?
    @State private var creating = false
    @State private var keyError: String?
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

    /// The server's access key for the chosen model; its text may be unknown on this Mac.
    private var accessKey: ClientToken? {
        guard let server, let item else { return nil }
        return AccessKeys.choose(from: server.accessKeys, for: item.id, chosen: chosenKey(of: server.id))
    }

    private func chosenKey(of server: UUID) -> String? {
        chosenKeys.split(separator: "\n").first { $0.hasPrefix("\(server.uuidString)=") }.map { String($0.dropFirst(server.uuidString.count + 1)) }
    }

    private func choose(_ key: String, of server: UUID) {
        let others = chosenKeys.split(separator: "\n").filter { !$0.hasPrefix("\(server.uuidString)=") }.map(String.init)
        chosenKeys = (others + ["\(server.uuidString)=\(key)"]).joined(separator: "\n")
        (keyError, testResult) = (nil, nil)
    }

    /// The key for the chosen model; nil for a server while this Mac knows none.
    private var key: String? {
        if server != nil { return accessKey?.token }
        return chosenReach == .anywhere ? model.cloudGatewayKey : model.gatewayKey
    }

    /// The configuration, with the chosen model first: agents take the first one as their default.
    private var configs: AgentConfigs {
        var configs: AgentConfigs
        if let server {
            configs = AgentConfigs(key: key ?? "", models: server.models.filter { accessKey?.allows($0.id) ?? true },
                                   provider: AgentConfigs.providerID(forServerNamed: server.entry.name), label: "ModLight · \(server.entry.name)",
                                   listsModelsForCodex: model.supportsCodexModels(source))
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
                choose(created.id, of: server.id)
            }
        }
        .sheet(item: Binding(get: { enteringKey.flatMap { model.server($0) } }, set: { enteringKey = $0?.id })) { server in
            EnterAccessKeySheet(server: server, baseURL: baseURL, expected: accessKey) { choose($0.id, of: server.id) }
        }
        .onChange(of: baseURL) { testResult = nil }
        .onChange(of: key) { testResult = nil }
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
            otherModels
            ForEach(instructions?.warnings ?? [], id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("2. Choose the model")
        }
    }

    /// Which models the agent gets besides the chosen one, and how to switch to them there.
    @ViewBuilder private var otherModels: some View {
        if let instructions, !instructions.otherModels.isEmpty || !instructions.leftOut.isEmpty {
            LabeledContent {
                Text(instructions.otherModels.isEmpty ? String(localized: "None") : instructions.otherModels.map(\.name).joined(separator: ", "))
                    .multilineTextAlignment(.trailing)
            } label: {
                Text("Also available in the agent")
                Text(otherModelsHints(instructions).joined(separator: "\n"))
            }
        }
        if agent == .codex, !configs.listsModelsForCodex, configs.models.count > 1, let server {
            Label("Codex gets only this model for now. Update the server \(server.entry.name) to 0.20 or later, then it gets all of them.", systemImage: "info.circle")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func otherModelsHints(_ instructions: AgentInstructions) -> [String] {
        let others = instructions.otherModels
        var hints = [instructions.switchHint]
        if others.contains(where: \.isPod) {
            hints.append(String(localized: "A stopped model starts with its first request and costs money from then on."))
        }
        let context = configs.claudeCodeContext
        if agent == .claudeCode, configs.claudeCodeModels.contains(where: { $0.contextTokens != context }) {
            hints.append(String(localized: "Claude Code uses the same context for all of them, that of the smallest: \(Format.tokens(context)) tokens."))
        }
        if !instructions.leftOut.isEmpty {
            hints.append(String(localized: "Left out, because \(agent.name) cannot work with them: \(instructions.leftOut.map(\.name).joined(separator: ", "))"))
        }
        return hints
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
            if let server { serverKeyRows(server, item) }
            // Without a key the text only produces "401 wrong or missing API key".
            if let key {
                if server == nil, agent != .other { KeyRow(title: "Key", key: key, copied: $copied, shown: $showKey) }
                if agent == .other {
                    CopyRow(title: "Address", value: baseURL, copied: $copied)
                    KeyRow(title: "Key", key: key, copied: $copied, shown: $showKey)
                    CopyRow(title: "Model", value: item.name, copied: $copied)
                    DisclosureGroup("As environment variables") { snippets }
                } else {
                    snippets
                }
                HStack {
                    Button("Test Connection") { Task { await test() } }.disabled(testing)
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

    /// Which of the server's keys goes into the text, and what to do when this Mac cannot show it.
    @ViewBuilder private func serverKeyRows(_ server: ServerMirror, _ item: ModlightModel) -> some View {
        let usable = server.accessKeys.filter { $0.allows(item.id) }
        if let accessKey {
            HStack {
                Picker(selection: Binding(get: { accessKey.id }, set: { choose($0, of: server.id) })) {
                    ForEach(usable) { Text($0.name).tag($0.id) }
                } label: {
                    Text("Key for \(server.entry.name)")
                    Text("The agent signs in to \(server.entry.name) with it. Shown here is the key's name.")
                }
                if accessKey.token != nil, agent != .other { Button(showKey ? "Hide" : "Show") { showKey.toggle() } }
                Button("New Key…") { creatingKey = server.id }.disabled(server.status != .online)
            }
        }
        if key == nil {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    if accessKey == nil {
                        Text("The agent needs a key for \(server.entry.name)")
                        Group {
                            if agent == .other { Text("Address, key and model name appear here once you have created it.") }
                            else { Text("It is filled into the text as soon as you create it.") }
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("This Mac does not know this key yet")
                        Text("The server cannot show it. Enter it once, or create a new one for this agent.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if accessKey != nil || server.tokens.contains(where: { $0.revokedAt == nil }) {
                    Button("Enter Key…") { enteringKey = server.id }.disabled(server.status != .online)
                }
                Group {
                    // ModLight cannot know what another agent is called, so the sheet asks.
                    if agent == .other { Button("Create Key…") { creatingKey = server.id } }
                    else { Button("Create Key") { Task { await createKey(server) } } }
                }
                .buttonStyle(.borderedProminent)
                .disabled(creating || server.status != .online)
            }
        }
        if let keyError { Label(keyError, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
    }

    /// One click: a key for every model, named after the agent. Not after this Mac: the agent may
    /// run anywhere, and a Mac's name reads as if requests went through it.
    private func createKey(_ server: ServerMirror) async {
        creating = true
        defer { creating = false }
        do {
            let key = try await model.createAccessKey(on: server, name: keyName(server), models: nil)
            choose(key.id, of: server.id)
        } catch {
            keyError = Describe.serverError(error)
        }
    }

    private func keyName(_ server: ServerMirror) -> String {
        let name = agent.name
        let taken = Set(server.accessKeys.map(\.name))
        return ([name] + (2...99).map { "\(name) \($0)" }).first { !taken.contains($0) } ?? name
    }

    @ViewBuilder private var snippets: some View {
        ForEach(instructions?.snippets ?? []) { snippet in
            SnippetBox(snippet: snippet, secret: showKey ? nil : key, copied: $copied) {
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
                ForEach(server.accessKeys) { TokenRow(server: server, token: $0, copied: $copied) }
                Button("New Key…") { creatingKey = server.id }.disabled(server.status != .online)
            } header: {
                HStack(spacing: 6) {
                    Text("Keys for \(server.entry.name)")
                    InfoButton("One key per agent or computer, so you can revoke one without touching the others. A key can be limited to some models. The server keeps only a fingerprint; this Mac keeps the keys you create or enter here in its keychain, so it can show them again.")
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
    /// Nil keeps it to this row.
    var outer: Binding<Bool>?
    @State private var own = false

    init(title: LocalizedStringKey, key: String, copied: Binding<String?>, shown: Binding<Bool>? = nil) {
        (self.title, self.key, outer) = (title, key, shown)
        _copied = copied
    }

    private var shown: Bool { outer?.wrappedValue ?? own }

    var body: some View {
        HStack {
            LabeledContent(title) {
                Text(shown ? key : String(repeating: "•", count: 16)).font(.body.monospaced()).textSelection(.enabled)
            }
            Button(shown ? "Hide" : "Show") { if let outer { outer.wrappedValue.toggle() } else { own.toggle() } }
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
        case .hermes: "curl -fsSL https://hermes-agent.nousresearch.com/install.sh | bash"
        case .openClaw: "curl -fsSL https://openclaw.ai/install.sh | bash"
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
        case .hermes: Links.hermes
        case .openClaw: Links.openClaw
        case .other: nil
        }
    }

    /// What the agent can switch to besides the chosen model.
    var otherModels: [ModlightModel] {
        switch agent {
        case .claudeCode: Array(configs.claudeCodeModels.dropFirst())
        case .codex: configs.listsModelsForCodex ? Array(configs.models.dropFirst()) : []
        case .openCode, .pi, .hermes, .openClaw, .other: Array(configs.models.dropFirst())
        }
    }

    /// Claude Code gets no model it cannot work with.
    var leftOut: [ModlightModel] {
        guard agent == .claudeCode else { return [] }
        let listed = Set(configs.claudeCodeModels.map(\.id))
        return configs.models.filter { !listed.contains($0.id) }
    }

    /// How to switch, and whether a model added later turns up by itself.
    var switchHint: String {
        switch agent {
        case .openCode: String(localized: "Switch there with \("/models"). After adding a model in ModLight, copy the text again.")
        case .claudeCode: String(localized: "Switch there with \("/model") and the S key. The Enter key would also make the model the default of your normal Claude Code. After adding a model in ModLight, copy the text again.")
        case .pi, .openClaw: String(localized: "Switch there with \("/model"). After adding a model in ModLight, copy the text again.")
        case .codex, .hermes: String(localized: "Switch there with \("/model"). Models you add in ModLight later turn up by themselves.")
        case .other: String(localized: "If your agent has a model list, they turn up there.")
        }
    }

    var warnings: [String] {
        guard let item = agentModel, agent != .other, agent != .openCode, agent != .pi else { return [] }
        var list: [String] = []
        if agent == .claudeCode || agent == .codex, item.contextTokens < AgentConfigs.claudeCodeMinimumContext {
            list.append(item.isPod
                ? String(localized: "\(item.name) is set to \(Format.tokens(item.contextTokens)) tokens. These agents send long instructions and need at least 128k, better 200k: choose more context under Edit.")
                : String(localized: "\(item.name) takes at most \(Format.tokens(item.contextTokens)) tokens at \(item.provider.displayName). These agents send long instructions and need at least 128k, better 200k: choose a model with more context."))
        }
        if agent == .hermes, item.contextTokens < AgentConfigs.hermesMinimumContext {
            list.append(String(localized: "\(item.name) has \(Format.tokens(item.contextTokens)) tokens of context. Hermes needs at least 64k and refuses it."))
        }
        if !item.supportsTools {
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
                           content: configs.claudeCodeOnce(baseURL: baseURL)),
             ConfigSnippet(id: "claude-function", title: String(localized: "Permanently as \(claudeFunction)"),
                           hint: String(localized: "Add to ~/.zshrc and open a new terminal; from then on \(claudeFunction) starts Claude Code with ModLight."),
                           content: configs.claudeCodeFunction(baseURL: baseURL))]
        case .codex:
            [ConfigSnippet(id: "codex-profile", title: String(localized: "1. New file ~/.codex/\(configs.provider).config.toml"),
                           hint: String(localized: "Create the file with this text. Your config.toml stays as it is."),
                           content: configs.codexProfile(baseURL: baseURL), folder: ".codex"),
             ConfigSnippet(id: "codex-function", title: String(localized: "2. Function \(codexFunction) for ~/.zshrc"),
                           hint: String(localized: "Add to ~/.zshrc and open a new terminal, then start Codex with \(codexFunction). Plain codex keeps your normal setup."),
                           content: configs.codexFunction())]
        case .hermes:
            [ConfigSnippet(id: "hermes-provider", title: String(localized: "1. Add ModLight to Hermes"),
                           hint: String(localized: "Run this in a terminal on the computer Hermes runs on, then start a new chat. Your other providers stay as they are."),
                           content: configs.hermesProvider(baseURL: baseURL)),
             ConfigSnippet(id: "hermes-default", title: String(localized: "2. Start with this model"),
                           hint: String(localized: "Makes it the default in Hermes. Without this, pick it in a chat with /model."),
                           content: configs.hermesDefault())]
        case .openClaw:
            [ConfigSnippet(id: "openclaw-provider", title: String(localized: "1. Add ModLight to OpenClaw"),
                           hint: String(localized: "Run this in a terminal on the computer OpenClaw runs on. Your other providers stay as they are."),
                           content: configs.openClawProvider(baseURL: baseURL)),
             ConfigSnippet(id: "openclaw-default", title: String(localized: "2. Start with this model"),
                           hint: String(localized: "Makes it the default in OpenClaw. Without this, pick it in a chat with /model."),
                           content: configs.openClawDefault())]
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
    /// Covered in the box until asked for. Copying always takes the real text.
    var secret: String?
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
                // Selecting a covered text by hand would copy the dots, so only the real one can be selected.
                if let secret, !secret.isEmpty {
                    content(snippet.content.replacingOccurrences(of: secret, with: String(repeating: "•", count: 16)))
                } else {
                    content(snippet.content).textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 6))
        }
        .padding(.top, 4)
    }

    private func content(_ text: String) -> some View {
        Text(text).font(.caption.monospaced()).fixedSize().padding(8)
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
