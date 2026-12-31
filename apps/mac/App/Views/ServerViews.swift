import ModlightEngine
import SwiftUI

/// Pairs the app with a Modlight server: its address and the code from its log.
struct AddServerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var address = ""
    @State private var code = ""
    @State private var pairing = false
    @State private var error: String?
    @State private var showHelp: Bool
    @State private var copied: String?

    init(expandedHelp: Bool = false) {
        _showHelp = State(initialValue: expandedHelp)
    }

    private var addressProblem: ServerAddress.Problem? {
        guard !address.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        do { _ = try ServerAddress.normalize(address); return nil } catch { return error }
    }

    private var unencrypted: Bool {
        (try? ServerAddress.normalize(address)).map(ServerAddress.isUnencrypted) ?? false
    }

    private static let compose = """
        services:
          modlight:
            image: ghcr.io/login-tb/modlight-server:latest
            pull_policy: always
            restart: unless-stopped
            volumes:
              - modlight-data:/data
            ports:
              - "8080:8080"
        volumes:
          modlight-data:
        """

    /// One command on the server: installs or updates it and prints the box once it answers, in
    /// the app's language.
    private static var install: String {
        let lang = Locale.current.language.languageCode?.identifier == "de" ? "MODLIGHT_LANG=de " : ""
        return "curl -fsSL https://raw.githubusercontent.com/LOGIN-TB/modlight/main/server/install.sh | \(lang)sh"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Add Server").font(.title2.weight(.semibold)).padding(20)
            Divider()
            Form {
                Section {
                    TextField("Address", text: $address, prompt: Text("modlight.example.com"))
                        .textContentType(.URL)
                    if let addressProblem {
                        Text(Describe.address(addressProblem)).font(.caption).foregroundStyle(.red)
                    } else if unencrypted {
                        Label("Unencrypted. Use this only on a network you trust.", systemImage: "lock.open")
                            .font(.caption).foregroundStyle(.orange)
                    }
                    TextField("Pairing code", text: $code, prompt: Text("ABCD-EFGH-JKLM"))
                    TextField("Name", text: $name, prompt: Text("e.g. Office"))
                } footer: {
                    Text("Address and pairing code are in the server's log, in the box MODLIGHT SERVER – CONNECTION. The code works once and for 30 minutes; docker exec <container> modlight-code makes a new one.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    DisclosureGroup("How do I set up a server?", isExpanded: $showHelp) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("A ModLight server keeps models reachable for agents while this Mac is off. It runs as one container, for example on a VPS, a NAS or with Coolify:")
                                .fixedSize(horizontal: false, vertical: true)
                            SnippetBox(snippet: ConfigSnippet(id: "install", title: String(localized: "Install with one command"),
                                                              hint: String(localized: "On the server, as root or a user in the docker group. It fetches the current image, starts the server and shows address and pairing code. Run it again to update."),
                                                              content: Self.install), copied: $copied) { EmptyView() }
                            SnippetBox(snippet: ConfigSnippet(id: "compose", title: String(localized: "Or: docker-compose.yml"),
                                                              hint: String(localized: "docker compose up -d starts it in the background and shows nothing of the server. Then docker compose exec modlight modlight-info shows address and pairing code. In Coolify, use this file as a Docker Compose resource and run modlight-info in the container's terminal."),
                                                              content: Self.compose), copied: $copied) { EmptyView() }
                            Text("Give it an https address before it is reachable from the internet: in Coolify, set a domain for the service; elsewhere, put a reverse proxy such as Caddy in front of it. After pairing, ModLight offers to bring this Mac's RunPod key, rules and models along.")
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            Link("Server documentation", destination: Links.serverDocs)
                        }
                        .padding(.top, 6)
                    }
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Pair") { Task { await pair() } }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.glassProminent)
                    .disabled(pairing || address.isEmpty || code.isEmpty || addressProblem != nil)
                if pairing { ProgressView().controlSize(.small) }
            }
            .padding(20)
        }
        .frame(width: 560, height: showHelp ? 720 : 440)
    }

    private func pair() async {
        pairing = true
        error = nil
        defer { pairing = false }
        do {
            let id = try await model.addServer(name: name, address: address, code: code)
            dismiss()
            // A new server needs its RunPod key before anything runs there.
            let ready = model.server(id)?.snapshot?.settings.hasRunpodKey == true
            model.selection = ready ? .serverConnection(id) : .serverSettings(id)
        } catch {
            self.error = Describe.error(error)
        }
    }
}

/// How agents reach the models on a server: its address and access keys.
struct ServerConnectionView: View {
    @Environment(AppModel.self) private var model
    let serverID: UUID
    @State private var creatingKey = false
    /// The key created in this visit: the only time it can be shown.
    @State private var newKey: ClientToken?
    @State private var copied: String?
    @State private var showFiles = false
    /// Files with PASTE-ACCESS-KEY, for someone who pastes a key they already have.
    @State private var showPlaceholder = false
    @State private var error: String?
    @State private var testResult: String?
    /// With ModLight Cloud: agents use the address from anywhere unless the user picks the other.
    @State private var viaCloud = true

    private var server: ServerMirror? { model.server(serverID) }

    /// The address agents use: through ModLight Cloud when the server has it and that is chosen.
    private func agentURL(_ server: ServerMirror) -> String {
        if viaCloud, let cloud = server.snapshot?.cloud?.gatewayURL { return cloud }
        return server.entry.gatewayURL
    }

    var body: some View {
        if let server {
            Form {
                Section {
                    ServerStatusLine(server: server)
                }
                Section {
                    if let cloud = server.snapshot?.cloud?.gatewayURL, cloud != server.entry.gatewayURL {
                        Picker("Agents connect", selection: $viaCloud) {
                            Text("From anywhere (ModLight Cloud)").tag(true)
                            Text("At this app's address").tag(false)
                        }
                    }
                    CopyRow(title: "Address", value: agentURL(server), copied: $copied)
                    if let key = newKey?.token {
                        HStack {
                            LabeledContent("New access key") { Text(key).font(.body.monospaced()).textSelection(.enabled) }
                            Button(copied == "newkey" ? "Copied" : "Copy") { Pasteboard.copy(key); copied = "newkey" }
                        }
                        Text("Copy it now: the server keeps only a fingerprint, so it cannot be shown again.")
                            .font(.caption).foregroundStyle(.orange)
                    }
                    ForEach(server.models) { item in
                        CopyRow(title: "Model", value: item.name, copied: $copied)
                    }
                    if server.models.isEmpty {
                        LabeledContent("Model") { Text("Add a model to this server first").foregroundStyle(.secondary) }
                    }
                    if newKey?.token != nil {
                        HStack {
                            Button("Test Connection") { Task { await test() } }
                            if let testResult { Text(testResult).foregroundStyle(.secondary) }
                        }
                    }
                } header: {
                    Text("Connect your agent")
                } footer: {
                    Text("Agents use an access key of their own, not this Mac's key. A stopped model starts by itself when an agent asks for it, within the server's spending limits.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section {
                    ForEach(server.tokens.filter { $0.revokedAt == nil }) { token in
                        TokenRow(server: server, token: token)
                    }
                    if server.tokens.allSatisfy({ $0.revokedAt != nil }) {
                        Text("No access keys yet.").foregroundStyle(.secondary)
                    }
                    Button("New Access Key…") { creatingKey = true }
                        .disabled(server.status != .online)
                    if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
                } header: {
                    Text("Access keys")
                } footer: {
                    Text("One key per agent or machine, so you can revoke one without touching the others. A key can be limited to some models.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section {
                    DisclosureGroup("Configuration files for experts", isExpanded: $showFiles) {
                        if newKey?.token != nil || showPlaceholder {
                            if newKey?.token == nil {
                                Text("These files contain PASTE-ACCESS-KEY in place of a key: replace it with one of your keys before using them.")
                                    .font(.callout).foregroundStyle(.orange).padding(.top, 6)
                            }
                            AgentConfigPanel(configs: configs(server), baseURL: agentURL(server))
                                .id(agentURL(server))
                                .padding(.top, 6)
                        } else {
                            // Without a key the files only produce "401 wrong or missing API key":
                            // create one here, and the files show it.
                            VStack(alignment: .leading, spacing: 10) {
                                Text("These files need an access key. Create one, and it is filled in here. The server keeps only a fingerprint of older keys, so they cannot be shown again.")
                                    .font(.callout).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                HStack {
                                    Button("Create Access Key…") { creatingKey = true }
                                        .buttonStyle(.glassProminent)
                                        .disabled(server.status != .online)
                                    Button("Show with a Placeholder") { showPlaceholder = true }
                                }
                            }
                            .padding(.top, 6)
                        }
                    }
                } footer: {
                    Text("These files contain an access key. Keep them in your home folder, never in a project repository.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(String(localized: "Connection · \(server.entry.name)"))
            .task { await model.loadTokens(serverID) }
            .sheet(isPresented: $creatingKey) {
                NewAccessKeySheet(server: server) { created in
                    newKey = created
                    testResult = nil
                    Task { await model.loadTokens(serverID) }
                }
            }
        } else {
            ContentUnavailableView("Server removed", systemImage: "server.rack")
        }
    }

    private func configs(_ server: ServerMirror) -> AgentConfigs {
        let allowed = newKey?.models.map { ids in server.models.filter { ids.contains($0.id) } } ?? server.models
        return AgentConfigs(key: newKey?.token ?? "PASTE-ACCESS-KEY", models: allowed,
                            provider: AgentConfigs.providerID(forServerNamed: server.entry.name),
                            label: "ModLight · \(server.entry.name)")
    }

    private func test() async {
        guard let server, let key = newKey?.token else { return }
        var request = URLRequest(url: URL(string: "\(agentURL(server))/models")!)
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

private struct TokenRow: View {
    @Environment(AppModel.self) private var model
    let server: ServerMirror
    let token: ClientToken
    @State private var confirming = false

    private var scope: String {
        guard let ids = token.models else { return String(localized: "All models") }
        let names = server.models.filter { ids.contains($0.id) }.map(\.name)
        return names.isEmpty ? String(localized: "No model") : names.joined(separator: ", ")
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(token.name)
                Text(token.lastUsedAt.map { String(localized: "\(scope) · last used \(Format.time($0))") }
                     ?? String(localized: "\(scope) · not used yet"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Revoke…", role: .destructive) { confirming = true }
        }
        .confirmationDialog("Revoke \(token.name)?", isPresented: $confirming) {
            Button("Revoke", role: .destructive) {
                Task {
                    let client = server.client(model.keychain)
                    try? await client.revokeClientToken(token.id)
                    try? await client.deleteClientToken(token.id)
                    await model.loadTokens(server.id)
                }
            }
        } message: {
            Text("Agents using this key are refused from now on.")
        }
    }
}

private struct NewAccessKeySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let server: ServerMirror
    let created: (ClientToken) -> Void
    @State private var name = ""
    @State private var limited = false
    @State private var chosen: Set<UUID> = []
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New Access Key").font(.title2.weight(.semibold))
            Form {
                TextField("For", text: $name, prompt: Text("e.g. OpenCode on the laptop"))
                Toggle("Only some models", isOn: $limited)
                if limited {
                    ForEach(server.models) { item in
                        Toggle(item.name, isOn: Binding(get: { chosen.contains(item.id) },
                                                        set: { if $0 { chosen.insert(item.id) } else { chosen.remove(item.id) } }))
                    }
                }
                if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create") { Task { await create() } }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.glassProminent)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || (limited && chosen.isEmpty))
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private func create() async {
        do {
            let token = try await server.client(model.keychain).createClientToken(name: name, models: limited ? Array(chosen) : nil)
            created(token)
            dismiss()
        } catch {
            self.error = Describe.serverError(error)
        }
    }
}

/// Whether the server answers, in one line.
struct ServerStatusLine: View {
    let server: ServerMirror

    var body: some View {
        switch server.status {
        case .online:
            Label(server.snapshot.map { String(localized: "Connected · ModLight server \($0.version)") } ?? String(localized: "Connected"),
                  systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .connecting:
            Label("Connecting…", systemImage: "hourglass")
        case .unreachable(let message):
            Label {
                VStack(alignment: .leading) {
                    Text("Not reachable. Models there keep running under the server's own rules.")
                    Text(message).font(.caption).foregroundStyle(.secondary)
                    if let last = server.lastContact {
                        Text("What you see here is from \(Format.time(last)).").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } icon: { Image(systemName: "wifi.exclamationmark").foregroundStyle(.orange) }
        case .notPaired:
            Label("The server no longer accepts this Mac. Remove it and pair again with a new code.", systemImage: "key.slash")
                .foregroundStyle(.red)
        }
    }
}

/// A server's own settings: its RunPod key, limits and rules, paired apps.
struct ServerSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    let serverID: UUID
    @State private var message: String?
    @State private var name = ""
    @State private var devices: [PairedDevice] = []
    @State private var pairingCode: PairingCode?
    @State private var confirmingRemove = false

    private var server: ServerMirror? { model.server(serverID) }
    private var settings: ServerSettings? { server?.snapshot?.settings }

    var body: some View {
        if let server {
            Form {
                Section {
                    ServerStatusLine(server: server)
                    TextField("Name", text: $name).onSubmit { Task { await model.renameServer(serverID, to: name) } }
                    LabeledContent("Address", value: server.entry.baseURL.absoluteString)
                    if ServerAddress.isUnencrypted(server.entry.baseURL) {
                        Label("Unencrypted connection. Use this only on a network you trust.", systemImage: "lock.open")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
                if settings != nil {
                    ServerCloudSection(serverID: serverID)
                }
                if let settings {
                    ServerProvidersSection(serverID: serverID)
                    rulesSection(settings)
                }
                Section("Paired apps") {
                    ForEach(devices.filter { $0.revokedAt == nil }) { device in
                        HStack {
                            Text(device.current == true ? String(localized: "\(device.name) (this Mac)") : device.name)
                            Spacer()
                            if device.current != true {
                                Button("Unpair", role: .destructive) {
                                    Task { try? await server.client(model.keychain).revokeDevice(device.id); await loadDevices() }
                                }
                            }
                        }
                    }
                    if let pairingCode {
                        LabeledContent("Pairing code", value: pairingCode.code).font(.body.monospaced()).textSelection(.enabled)
                        Text("Valid once, until \(Format.time(pairingCode.expiresAt)). Enter it on the other Mac under Add Server.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Button("Pair Another Mac…") {
                            Task { pairingCode = try? await server.client(model.keychain).newPairingCode() }
                        }
                        .disabled(server.status != .online)
                    }
                }
                Section {
                    Button("Bring This Mac's Setup Along…") { model.transfer = TransferRequest(serverID: serverID) }
                        .disabled(server.status != .online)
                } footer: {
                    Text("Copies this Mac's provider keys, Hugging Face token, currency, limits and rules to the server, and hands models over with their pods and disks.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    Button("Send Feedback…") {
                        model.feedbackAbout = .server(serverID)
                        openWindow(id: "feedback")
                    }
                } footer: {
                    Text("Tell the makers of ModLight about a problem with this server, or an idea for it.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    Button("Remove Server…", role: .destructive) { confirmingRemove = true }
                } footer: {
                    Text("ModLight on this Mac forgets the server. Models on it keep running under the server's own rules, and the server keeps them.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(String(localized: "Server Settings · \(server.entry.name)"))
            .onAppear { name = server.entry.name }
            .task { await loadDevices() }
            .confirmationDialog("Remove \(server.entry.name)?", isPresented: $confirmingRemove) {
                Button("Remove", role: .destructive) { Task { await model.removeServer(serverID) } }
            } message: {
                Text("Models on the server keep running under its rules. To pair again later you need a new code from the server.")
            }
        } else {
            ContentUnavailableView("Server removed", systemImage: "server.rack")
        }
    }

    private func rulesSection(_ settings: ServerSettings) -> some View {
        Section {
            Picker("Currency", selection: Binding(get: { settings.limitCurrency },
                                                  set: { v in Task { await change { $0.currency(v) } } })) {
                Text("Euro (€)").tag(Currency.eur)
                Text("US dollar ($)").tag(Currency.usd)
            }
            LimitField(title: "Limit per day", value: settings.dailyLimitUsd, currency: settings.limitCurrency) { v in await change { $0.dailyLimit(v) } }
            LimitField(title: "Limit per month", value: settings.monthlyLimitUsd, currency: settings.limitCurrency) { v in await change { $0.monthlyLimit(v) } }
            Toggle("Start a stopped model when an agent asks", isOn: Binding(get: { settings.wakeOnRequest },
                                                                             set: { v in Task { await change { $0.wakeOnRequest(v) } } }))
            Picker("Days are counted in", selection: Binding(get: { settings.timezone },
                                                             set: { v in Task { await change { $0.timezone(v) } } })) {
                ForEach(Array(Set([settings.timezone, TimeZone.current.identifier, "UTC"])).sorted(), id: \.self) { Text($0).tag($0) }
            }
            if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
        } header: {
            Text("Rules on the server")
        } footer: {
            Text("The limits are in the server's currency; switching converts them at the day's ECB rate. Safety stops, region and replacement cards are under Providers → RunPod.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func change(_ edit: (inout ServerSettingsChange) -> Void) async {
        var change = ServerSettingsChange()
        edit(&change)
        message = await model.updateServer(serverID, change)
    }

    private func loadDevices() async {
        guard let server else { return }
        devices = (try? await server.client(model.keychain).devices()) ?? []
    }
}

/// ModLight Cloud in a server's settings: connect through the browser or with a code, the address from anywhere, the
/// state of subscription and tunnel, disconnect.
struct ServerCloudSection: View {
    @Environment(AppModel.self) private var model
    let serverID: UUID
    @State private var code = ""
    @State private var working = false
    @State private var message: String?
    @State private var copied: String?
    @State private var confirmingDisconnect = false
    @State private var enteringCode = false

    private var server: ServerMirror? { model.server(serverID) }
    private var cloud: CloudStatus? { server?.snapshot?.cloud }
    private static let offer = URL(string: "https://modlight.ai/cloud")!

    var body: some View {
        if let server, server.snapshot != nil {
            Section {
                if let cloud, cloud.activated {
                    if let url = cloud.url { CopyRow(title: "Address from anywhere", value: url, copied: $copied) }
                    LabeledContent("Subscription") { Text(subscription(cloud.status)) }
                    LabeledContent("Tunnel") { tunnel(cloud) }
                    if let error = cloud.lastError, cloud.tunnel != .connected {
                        Text(error).font(.caption).foregroundStyle(.secondary)
                    }
                    if let reachable = cloud.reachableURL, server.entry.gatewayURL != cloud.gatewayURL,
                       let url = URL(string: reachable) {
                        Button("Use This Address in This App") { Task { await model.moveServer(serverID, to: url) } }
                            .help("This Mac then reaches the server through ModLight Cloud, also away from home.")
                    }
                    if cloud.status == .expired || cloud.status == .replaced || server.cloudLink != nil { connect(server) }
                    HStack {
                        if let account = URL(string: cloud.accountUrl) {
                            Link(destination: account) { Label("Manage Subscription", systemImage: "arrow.up.forward.square") }
                        }
                        Spacer()
                        Button("Disconnect…", role: .destructive) { confirmingDisconnect = true }
                            .disabled(working || server.status != .online)
                    }
                } else if cloud == nil {
                    Text("This server is older than 0.15. Update it to use ModLight Cloud.")
                        .foregroundStyle(.secondary)
                } else {
                    Text("Reach this server from anywhere at its own address under modlight.cloud, without a public IP address or an open port. The server opens the connection itself.")
                        .fixedSize(horizontal: false, vertical: true)
                    connect(server)
                }
                if let message { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
            } header: {
                Text("ModLight Cloud")
            } footer: {
                Text("Agents keep using their access keys. The connection is encrypted up to modlight.cloud and from there through the tunnel to the server.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .confirmationDialog("Disconnect from ModLight Cloud?", isPresented: $confirmingDisconnect) {
                Button("Disconnect", role: .destructive) { Task { await disconnect() } }
            } message: {
                Text("The address under modlight.cloud stops working for this server. The subscription stays; you can connect the server again at any time.")
            }
        }
    }

    @ViewBuilder private func connect(_ server: ServerMirror) -> some View {
        switch server.cloudLink {
        case .waiting(let link):
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for your confirmation in the browser…")
                }
                Text(verbatim: link.code).font(.title2.monospaced()).textSelection(.enabled)
                    .accessibilityLabel("Comparison code \(link.code)")
                Text("Sign in or create an account there. Confirm only if the page shows this same code.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Link(destination: link.url) { Label("Open Page Again", systemImage: "arrow.up.forward.square") }
                    Spacer()
                    Button("Cancel") { model.cancelCloudLink(serverID) }
                }
            }
        case .activating:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Confirmed. The server is connecting…")
            }
        case .starting, .failed, nil:
            HStack {
                Button("Connect to ModLight Cloud…") { model.connectCloud(serverID) }
                    .buttonStyle(.borderedProminent)
                    .disabled(working || server.cloudLink == .starting || server.status != .online)
                    .help("Opens modlight.ai in the browser. There you sign in, book if needed, and confirm. The server's name is shown there.")
                Spacer()
                Link(destination: Self.offer) { Label("About ModLight Cloud", systemImage: "arrow.up.forward.square") }
            }
            if case .failed(let reason) = server.cloudLink {
                Label(reason, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
            DisclosureGroup("I have an activation code", isExpanded: $enteringCode) { codeField }
        }
    }

    private var codeField: some View {
        HStack {
            TextField("Activation code", text: $code, prompt: Text(verbatim: "MLC-XXXXX-XXXXX-XXXXX-X"))
                .font(.body.monospaced())
                .onSubmit { Task { await activate() } }
            Button(working ? "Activating…" : "Activate") { Task { await activate() } }
                .disabled(working || code.trimmingCharacters(in: .whitespaces).isEmpty || server?.status != .online)
        }
    }

    private func subscription(_ status: CloudStatus.Subscription?) -> LocalizedStringKey {
        switch status {
        case .active: "Active"
        case .grace: "Payment due: still active for a few days"
        case .expired: "Expired"
        case .replaced: "Activated elsewhere: connect again to use it here"
        case nil: "Unknown"
        }
    }

    @ViewBuilder private func tunnel(_ cloud: CloudStatus) -> some View {
        switch cloud.tunnel {
        case .connected: Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .connecting: Label("Connecting…", systemImage: "hourglass")
        case .error: Label("Interrupted, retrying", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        case .off: Text("Off").foregroundStyle(.secondary)
        }
    }

    private func activate() async {
        guard let server else { return }
        working = true
        defer { working = false }
        do {
            _ = try await server.client(model.keychain).activateCloud(code: code)
            code = ""
            message = nil
            model.cancelCloudLink(serverID)
        } catch {
            message = Describe.serverError(error)
        }
        await model.refreshServer(serverID)
    }

    private func disconnect() async {
        guard let server else { return }
        working = true
        defer { working = false }
        do {
            try await server.client(model.keychain).disconnectCloud()
            message = nil
        } catch {
            message = Describe.serverError(error)
        }
        await model.refreshServer(serverID)
    }
}
