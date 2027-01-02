import ModlightEngine
import SwiftUI

/// Where ModLight runs: this Mac and the servers, each with the same page behind it.
struct DeviceListView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section {
                ForEach(model.sources, id: \.self) { DeviceRow(source: $0) }
            } footer: {
                Text("What belongs to one device is on its page: how it is reached, its providers and its rules.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                LabeledContent {
                    Button("Add Server…") { model.showingAddServer = true }
                } label: {
                    Text("ModLight server")
                    Text("Keeps your models reachable while this Mac is off, for example on a NAS or a rented server.")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Devices")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { model.showingAddServer = true } label: { Label("Add Server…", systemImage: "plus") }
                    .help("Add a ModLight server")
            }
        }
    }
}

/// One device: how it is reached and what it does.
private struct DeviceRow: View {
    @Environment(AppModel.self) private var model
    let source: Source

    private var facts: String {
        let models = model.models(in: source).count
        let running = model.activeRuns(in: source).count
        var parts = [models == 1 ? String(localized: "1 model") : String(localized: "\(models) models")]
        if running > 0 { parts.append(String(localized: "\(running) running")) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        Button { model.selection = .device(source) } label: {
            HStack(spacing: 12) {
                Image(systemName: source == .local ? "desktopcomputer" : "server.rack")
                    .font(.title2).foregroundStyle(.secondary).frame(width: 30).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.name(of: source)).font(.headline)
                    Text(facts).font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                if let server = source.serverID.flatMap({ model.server($0) }), server.status != .online {
                    ServerStatusRow(server: server)
                } else {
                    Text(model.reach(of: source)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Image(systemName: "chevron.right").foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

extension AppModel {
    /// From where agents reach a device, in a few words.
    func reach(of source: Source) -> String {
        if cloudMovedTo(source) == nil, let host = lastKnownCloudHost(source) {
            let status = source.serverID.map { server($0)?.snapshot?.cloud?.status } ?? state.cloud?.status
            let on = source != .local || state.cloud?.enabled == true
            if on, status == .active || status == .grace { return String(localized: "From anywhere: \(host)") }
        }
        switch source {
        case .local: return state.settings.allowLAN ? String(localized: "In your network") : String(localized: "Only on this Mac")
        case .server(let id): return server(id)?.entry.ownURL?.host() ?? ""
        }
    }
}

/// One device, built the same for this Mac and a server: reachable, providers, rules; for a server
/// also its paired Macs and removing it.
struct DeviceView: View {
    @Environment(AppModel.self) private var model
    let source: Source
    @State private var advanced: Bool

    init(source: Source, advanced: Bool = false) {
        self.source = source
        _advanced = State(initialValue: advanced)
    }

    var body: some View {
        switch source {
        case .local:
            Form {
                MacReachSection(advanced: $advanced)
                MacCloudSection()
                DeviceProvidersSection(source: source)
                MacRulesSection()
            }
            .formStyle(.grouped)
            .navigationTitle(model.name(of: source))
        case .server(let id):
            if let server = model.server(id) {
                ServerDeviceForm(server: server, advanced: $advanced)
            } else {
                ContentUnavailableView("Server removed", systemImage: "server.rack")
            }
        }
    }
}

// MARK: This Mac

/// Whether agents reach this Mac, and from where: only here, or in the local network too.
private struct MacReachSection: View {
    @Environment(AppModel.self) private var model
    @Binding var advanced: Bool
    @State private var port = ""

    var body: some View {
        let settings = model.state.settings
        Section {
            GatewayStatusLine()
            Picker("Agents may connect", selection: Binding(
                get: { settings.allowLAN },
                set: { value in Task { await model.updateSettings { $0.allowLAN = value }; await model.restartGateway() } })) {
                Text("Only from this Mac").tag(false)
                Text("From every computer in your network").tag(true)
            }
            .pickerStyle(.radioGroup)
            if settings.allowLAN {
                Label("Not encrypted: only in networks you trust, not in public Wi-Fi.", systemImage: "lock.open")
                    .font(.caption).foregroundStyle(.orange)
            }
            DisclosureGroup("Advanced", isExpanded: $advanced) {
                HStack {
                    TextField("Port", text: $port).frame(maxWidth: 160)
                    Button("Apply") {
                        guard let value = Int(port), (1024...65535).contains(value) else { return }
                        Task {
                            await model.updateSettings { $0.gatewayPort = value }
                            await model.restartGateway()
                        }
                    }
                    .disabled(Int(port) == settings.gatewayPort)
                    Spacer()
                }
            }
        } header: {
            Text("Reachable")
        }
        .onAppear { port = String(settings.gatewayPort) }
    }
}

/// Whether the connection on this Mac works, with a way out when its port is taken.
struct GatewayStatusLine: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.gatewayStatus {
        case .running:
            Label(model.gatewayHost == "0.0.0.0" ? "Agents on this Mac and in your network can connect now." : "Agents on this Mac can connect now.",
                  systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .starting:
            Label("Starting…", systemImage: "hourglass")
        case .failed(let message):
            HStack(alignment: .firstTextBaseline) {
                Label {
                    VStack(alignment: .leading) {
                        Text("Port \(String(model.gatewayPort)) is taken by another program. Choose a different one under Advanced.")
                        Text(message).font(.caption).foregroundStyle(.secondary)
                    }
                } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                Spacer()
                Button("Try Again") { model.startGateway() }
            }
        }
    }
}

private struct MacRulesSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Section("Rules") {
            Toggle(isOn: Binding(get: { model.state.settings.wakeOnRequest },
                                 set: { on in Task { await model.updateSettings { $0.wakeOnRequest = on } } })) {
                Text("An agent may start a stopped model")
                Text("Off: the agent gets an error until you start the model yourself.")
            }
            LimitsLink()
        }
    }
}

/// Limits are a rule of the device but belong with the costs: one line says where.
private struct LimitsLink: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        LabeledContent("Spending limits") { Button("Show Costs") { model.selection = .costs } }
    }
}

// MARK: A server

private struct ServerDeviceForm: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    let server: ServerMirror
    @Binding var advanced: Bool
    @State private var message: String?
    @State private var name = ""
    @State private var devices: [PairedDevice] = []
    @State private var pairingCode: PairingCode?
    @State private var confirmingRemove = false

    var body: some View {
        Form {
            Section("Reachable") {
                ServerStatusLine(server: server)
                TextField("Name", text: $name).onSubmit { Task { await model.renameServer(server.id, to: name) } }
                DisclosureGroup("Advanced", isExpanded: $advanced) {
                    ServerAddressRow(server: server)
                    if let own = server.entry.ownURL, ServerAddress.isUnencrypted(own) {
                        Label("Unencrypted connection. Use this only on a network you trust.", systemImage: "lock.open")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
            }
            ServerCloudSection(serverID: server.id)
            if let settings = server.snapshot?.settings {
                DeviceProvidersSection(source: .server(server.id))
                rules(settings)
            }
            pairedMacs
            more
        }
        .formStyle(.grouped)
        .navigationTitle(server.entry.name)
        .onAppear { name = server.entry.name }
        .task { await loadDevices() }
        .confirmationDialog("Remove \(server.entry.name)?", isPresented: $confirmingRemove) {
            Button("Remove", role: .destructive) { Task { await model.removeServer(server.id) } }
        } message: {
            Text("Models on the server keep running under its rules. To pair again later you need a new code from the server.")
        }
    }

    private func rules(_ settings: ServerSettings) -> some View {
        Section("Rules") {
            Toggle(isOn: Binding(get: { settings.wakeOnRequest }, set: { on in Task { await change { $0.wakeOnRequest(on) } } })) {
                Text("An agent may start a stopped model")
                Text("Off: the agent gets an error until you start the model yourself.")
            }
            Picker(selection: Binding(get: { settings.timezone }, set: { zone in Task { await change { $0.timezone(zone) } } })) {
                ForEach(Array(Set([settings.timezone, TimeZone.current.identifier, "UTC"])).sorted(), id: \.self) { Text($0).tag($0) }
            } label: {
                Text("Time zone")
                Text("A new day, and with it a new daily limit, begins at midnight there.")
            }
            LimitsLink()
            if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
        }
    }

    private var pairedMacs: some View {
        Section("Paired Macs") {
            ForEach(devices.filter { $0.revokedAt == nil }) { device in
                LabeledContent(device.current == true ? String(localized: "\(device.name) (this Mac)") : device.name) {
                    if device.current != true {
                        Button("Unpair", role: .destructive) {
                            Task { try? await server.client(model.keychain).revokeDevice(device.id); await loadDevices() }
                        }
                    }
                }
            }
            if let pairingCode {
                LabeledContent("Pairing code", value: pairingCode.code).font(.body.monospaced()).textSelection(.enabled)
                Text("Valid once, until \(Format.time(pairingCode.expiresAt)). Enter it on the other Mac under Devices → Add Server.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Button("Pair Another Mac…") {
                    Task { pairingCode = try? await server.client(model.keychain).newPairingCode() }
                }
                .disabled(server.status != .online)
            }
        }
    }

    private var more: some View {
        Section {
            LabeledContent {
                Button("Bring Along…") { model.transfer = TransferRequest(serverID: server.id) }
                    .disabled(server.status != .online)
            } label: {
                Text("Bring this Mac's setup along")
                Text("Copies keys, limits and rules, and hands models over.")
            }
            LabeledContent("Problem or idea for this server?") {
                Button("Send Feedback…") {
                    model.feedbackAbout = .server(server.id)
                    openWindow(id: "feedback")
                }
            }
            LabeledContent {
                Button("Remove…", role: .destructive) { confirmingRemove = true }
            } label: {
                Text("Remove server")
                Text("This Mac forgets it. Its models keep running there.")
            }
        }
    }

    private func change(_ edit: (inout ServerSettingsChange) -> Void) async {
        var change = ServerSettingsChange()
        edit(&change)
        message = await model.updateServer(server.id, change)
    }

    private func loadDevices() async {
        devices = (try? await server.client(model.keychain).devices()) ?? []
    }
}
