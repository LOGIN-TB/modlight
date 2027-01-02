import AppKit
import ModlightEngine
import SwiftUI

/// ModLight Cloud in one place: every device of this app, the address it has, and how to connect,
/// move or disconnect it. An address belongs to one device at a time; that is the one rule to know.
struct CloudView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section {
                Text("An address under modlight.cloud makes a device reachable from anywhere, without an open port. Each address belongs to one device at a time and can move to another whenever you like.")
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Link(destination: CloudLinkClient.portal) { Label("Your Addresses and Subscription", systemImage: "arrow.up.forward.square") }
                    Spacer()
                    Link(destination: URL(string: "https://modlight.ai/cloud")!) { Label("About ModLight Cloud", systemImage: "arrow.up.forward.square") }
                }
            }
            MacCloudSection()
            ForEach(model.servers) { ServerCloudSection(serverID: $0.id) }
        }
        .formStyle(.grouped)
        .navigationTitle("ModLight Cloud")
    }
}

/// One line in the settings of this Mac or a server, leading to the page above.
struct CloudSummaryRow: View {
    @Environment(AppModel.self) private var model
    let source: Source

    var body: some View {
        HStack {
            LabeledContent("ModLight Cloud") { Text(summary).foregroundStyle(.secondary) }
            Button("Open") { model.selection = .cloud }
        }
    }

    private var summary: String {
        if let other = model.cloudMovedTo(source) { return String(localized: "Address moved to \(model.name(of: other))") }
        let status: CloudStatus.Subscription?
        switch source {
        case .local: status = model.state.cloud?.status
        case .server(let id):
            guard let server = model.server(id), server.status == .online else { return String(localized: "Unknown: the server is not reachable") }
            status = server.snapshot?.cloud?.status
        }
        guard let status, status == .active || status == .grace, let host = model.lastKnownCloudHost(source) else {
            return String(localized: "Not connected")
        }
        return host
    }
}

/// Connecting to ModLight Cloud, the same for this Mac and for a server: the browser first, a code
/// from the account as the second way.
struct CloudConnectControls: View {
    let link: CloudLinkProgress?
    /// This app cannot reach the device: connecting ends with a command to run on it.
    var offline = false
    let help: LocalizedStringKey
    /// What is shown once the user has confirmed in the browser.
    let activating: LocalizedStringKey
    let connect: () -> Void
    let cancel: () -> Void
    /// Activates with a typed code; returns what went wrong.
    let activate: (String) async -> String?

    @State private var code = ""
    @State private var working = false
    @State private var message: String?
    @State private var enteringCode = false
    @State private var copied: String?

    var body: some View {
        switch link {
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
                    Button("Cancel", action: cancel)
                }
            }
        case .activating:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(activating)
            }
        case .onServer(let code):
            VStack(alignment: .leading, spacing: 8) {
                Text("One step left: run this command on the computer the server runs on.")
                    .fixedSize(horizontal: false, vertical: true)
                let command = Self.command(code)
                HStack(alignment: .top) {
                    Text(verbatim: command).font(.callout.monospaced()).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(copied == "command" ? "Copied" : "Copy") { Pasteboard.copy(command); copied = "command" }
                }
                Text("With Coolify or another panel, open the container's terminal and run: modlight-cloud \(code)")
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("ModLight looks for the server and continues by itself.").foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel", action: cancel)
                }
            }
        case .starting, .failed, nil:
            Button("Connect to ModLight Cloud…", action: connect)
                .buttonStyle(.borderedProminent)
                .disabled(working || link == .starting)
                .help(help)
            if case .failed(let reason) = link {
                Label(reason, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
            if offline {
                Text("ModLight does not reach the server right now. After you confirm in the browser, it shows a command to run on the server.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                DisclosureGroup("I have an activation code", isExpanded: $enteringCode) {
                    HStack {
                        TextField("Activation code", text: $code, prompt: Text(verbatim: "MLC-XXXXX-XXXXX-XXXXX-X"))
                            .font(.body.monospaced())
                            .onSubmit { submit() }
                        Button(working ? "Activating…" : "Activate") { submit() }
                            .disabled(working || code.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                if let message { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
            }
        }
    }

    /// Finds the container by its image, so there is no name to look up.
    static func command(_ code: String) -> String {
        "docker exec -e MODLIGHT_LANG=\(AppLanguage.code) $(docker ps -qf ancestor=ghcr.io/login-tb/modlight-server:latest) modlight-cloud \(code)"
    }

    private func submit() {
        guard !working else { return }
        working = true
        Task {
            message = await activate(code)
            if message == nil { code = "" }
            working = false
        }
    }
}

/// Subscription and tunnel of a connected device.
struct CloudStatusRows: View {
    let status: CloudStatus.Subscription?
    let tunnel: CloudStatus.Tunnel

    var body: some View {
        switch status {
        case .active: EmptyView()
        case .grace: Label("Payment due: still active for a few days", systemImage: "creditcard").foregroundStyle(.orange)
        case .expired: Label("The subscription has ended, so this address does not work.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        case .replaced:
            Label("This address is no longer connected here: it was disconnected in your account, or it moved to another device.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        case nil: EmptyView()
        }
        if status == .active || status == .grace {
            LabeledContent("Status") {
                switch tunnel {
                case .connected: Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                case .connecting: Label("Connecting…", systemImage: "hourglass")
                case .error: Label("Interrupted, retrying", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                case .off: Text("Off").foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// "Move to Another Device": pick it here, confirm in the browser. Nothing has to be disconnected first.
struct CloudMoveMenu: View {
    @Environment(AppModel.self) private var model
    let source: Source
    let host: String
    @State private var target: Source?
    @State private var elsewhere = false

    private var others: [Source] { ([Source.local] + model.servers.map { .server($0.id) }).filter { $0 != source } }
    private var losesServer: Bool {
        guard case .server(let id) = source else { return false }
        return model.server(id)?.entry.ownURL == nil
    }

    var body: some View {
        Menu("Move to Another Device") {
            ForEach(others, id: \.self) { other in Button(model.name(of: other)) { target = other } }
            if !others.isEmpty { Divider() }
            Button("A Device Not in This App…") { elsewhere = true }
        }
        .fixedSize()
        .confirmationDialog(target.map { String(localized: "Move \(host) to \(model.name(of: $0))?") } ?? "",
                            isPresented: Binding(get: { target != nil }, set: { if !$0 { target = nil } }), presenting: target) { target in
            Button("Continue in the Browser…") { model.connectCloud(target, address: URL(string: "https://\(host)")) }
        } message: { target in
            Text("You confirm the move in the browser. The address then leads to \(model.name(of: target)), and \(model.name(of: source)) is disconnected by itself. Agents using this address need a key from \(model.name(of: target)).")
                + Text(verbatim: losesServer ? "\n\n" + String(localized: "This app knows the server only by this address. Enter the server's own address first, or the app no longer reaches it.") : "")
        }
        .alert("Move to a device that is not in this app", isPresented: $elsewhere) {
            Button("OK") {}
            Button("Open Your Account") { NSWorkspace.shared.open(CloudLinkClient.portal) }
        } message: {
            Text("Connect the other device and choose \(host) in the browser: on another Mac in ModLight under ModLight Cloud, on a server with the command from your account. This device is disconnected by itself; you need not disconnect it first.")
        }
    }
}

/// This Mac: off until the user connects it, with what becomes reachable said before the button.
struct MacCloudSection: View {
    @Environment(AppModel.self) private var model
    @State private var copied: String?
    @State private var confirmingDisconnect = false
    @State private var confirmingNewKey = false
    @State private var disconnecting = false

    var body: some View {
        Section {
            if let cloud = model.state.cloud, cloud.gatewayURL != nil, model.cloudMovedTo(.local) == nil {
                CopyRow(title: "Address", value: cloud.url, copied: $copied)
                CloudStatusRows(status: cloud.status, tunnel: model.cloudTunnel.state)
                if let error = model.cloudTunnel.error, model.cloudTunnel.state == .error {
                    Text(error).font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Reachable from anywhere", isOn: Binding(
                    get: { cloud.enabled }, set: { on in Task { await model.setCloudEnabled(on) } }))
                Toggle(isOn: Binding(
                    get: { model.state.settings.cloudMayStartPods },
                    set: { on in Task { await model.updateSettings { $0.cloudMayStartPods = on } } })) {
                    Text("Requests from anywhere may start pods")
                    Text("Off: a stopped pod stays stopped until you start it here. API models answer either way. Your spending limits always apply.")
                }
                LabeledContent("Key for agents") {
                    HStack {
                        Button("Show") { model.selection = .connection }
                        Button("Create New Key…") { confirmingNewKey = true }
                    }
                }
                if model.cloudLink != nil { connect }
                HStack {
                    CloudMoveMenu(source: .local, host: cloud.config.hostname)
                    Spacer()
                    Button("Disconnect…", role: .destructive) { confirmingDisconnect = true }.disabled(disconnecting)
                }
            } else {
                if let other = model.cloudMovedTo(.local), let host = model.lastKnownCloudHost(.local) {
                    Label("The address \(host) belongs to \(model.name(of: other)) now.", systemImage: "arrow.right.circle")
                } else if let cloud = model.state.cloud {
                    LabeledContent("Address", value: cloud.url)
                    CloudStatusRows(status: cloud.status, tunnel: .off)
                } else {
                    Text("Not connected. Once connected, only the models on this Mac are reachable, with a key of their own. Settings, your ModLight servers and other devices in your network are not.")
                        .fixedSize(horizontal: false, vertical: true)
                }
                connect
            }
        } header: {
            Label("This Mac", systemImage: "desktopcomputer")
        } footer: {
            Text("Reachable only while this Mac is awake and ModLight is running. For models that should answer around the clock, connect a ModLight server instead.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .confirmationDialog("Disconnect this Mac from ModLight Cloud?", isPresented: $confirmingDisconnect) {
            Button("Disconnect", role: .destructive) {
                disconnecting = true
                Task { await model.disconnectMacCloud(); disconnecting = false }
            }
        } message: {
            Text("This Mac is no longer reachable from anywhere, and the key for it is deleted. The address stays yours and is free for any device; you can connect this Mac again at any time. To move the address, you need not disconnect.")
        }
        .confirmationDialog("Create a new key for access from anywhere?", isPresented: $confirmingNewKey) {
            Button("Create New Key", role: .destructive) { model.newCloudGatewayKey() }
        } message: {
            Text("The current one stops working at once. The ModLight key for this Mac stays as it is.")
        }
    }

    private var connect: some View {
        CloudConnectControls(
            link: model.cloudLink,
            help: "Opens modlight.ai in the browser. There you sign in, book if needed, and confirm. The name of this Mac is shown there.",
            activating: "Confirmed. This Mac is connecting…",
            connect: { model.connectMacCloud() }, cancel: { model.cancelMacCloudLink() },
            activate: { await model.activateMacCloud(code: $0) })
    }
}

/// A server: its address from anywhere, and a way back in every case where it is lost.
struct ServerCloudSection: View {
    @Environment(AppModel.self) private var model
    let serverID: UUID
    @State private var working = false
    @State private var message: String?
    @State private var copied: String?
    @State private var confirmingDisconnect = false
    /// This app would lose the server by disconnecting it.
    @State private var onlyWay = false
    @State private var changingAddress = false

    private var server: ServerMirror? { model.server(serverID) }
    private var cloud: CloudStatus? { server?.snapshot?.cloud }

    var body: some View {
        if let server {
            Section {
                if server.status == .connecting {
                    Label("Connecting…", systemImage: "hourglass")
                } else if server.status != .online {
                    lost(server)
                } else if let cloud {
                    if let other = model.cloudMovedTo(.server(serverID)), let host = model.lastKnownCloudHost(.server(serverID)) {
                        Label("The address \(host) belongs to \(model.name(of: other)) now.", systemImage: "arrow.right.circle")
                        connect(server)
                    } else if cloud.activated, cloud.reachableURL != nil {
                        connected(server, cloud)
                    } else if cloud.activated {
                        if let url = cloud.url { LabeledContent("Address", value: url) }
                        CloudStatusRows(status: cloud.status, tunnel: .off)
                        connect(server)
                    } else {
                        Text("Not connected. Once connected, the server answers from anywhere, with the access keys it already has.")
                            .fixedSize(horizontal: false, vertical: true)
                        connect(server)
                    }
                } else {
                    Text("This server is older than 0.15. Update it to use ModLight Cloud.").foregroundStyle(.secondary)
                }
                if let message { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
            } header: {
                Label(server.entry.name, systemImage: "server.rack")
            }
            .sheet(isPresented: $changingAddress) { ServerAddressSheet(serverID: serverID) }
            .confirmationDialog("Disconnect \(server.entry.name) from ModLight Cloud?", isPresented: $confirmingDisconnect) {
                Button("Disconnect", role: .destructive) { Task { await disconnect() } }
            } message: {
                Text("The server is no longer reachable from anywhere. The address stays yours and is free for any device; you can connect the server again at any time. To move the address, you need not disconnect.")
            }
            .alert("This app would lose the server", isPresented: $onlyWay) {
                Button("Enter Its Own Address…") { changingAddress = true }
                Button("Disconnect Anyway", role: .destructive) { Task { await disconnect(anyway: true) } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This app reaches \(server.entry.name) only through ModLight Cloud right now. Enter the server's own address first. Without it, you can connect the server again only with a command on the server itself.")
            }
        }
    }

    @ViewBuilder private func connected(_ server: ServerMirror, _ cloud: CloudStatus) -> some View {
        if let url = cloud.url { CopyRow(title: "Address", value: url, copied: $copied) }
        CloudStatusRows(status: cloud.status, tunnel: cloud.tunnel)
        if let error = cloud.lastError, cloud.tunnel != .connected {
            Text(error).font(.caption).foregroundStyle(.secondary)
        }
        if server.entry.ownURL == nil {
            HStack(alignment: .firstTextBaseline) {
                Label("This app knows the server only by this address. Add the server's own address, so you can still reach it when this one is disconnected or moves.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Add…") { changingAddress = true }
            }
        }
        if server.cloudLink != nil { connect(server) }
        HStack {
            if let host = model.lastKnownCloudHost(.server(serverID)) { CloudMoveMenu(source: .server(serverID), host: host) }
            Spacer()
            Button("Disconnect…", role: .destructive) { confirmingDisconnect = true }.disabled(working)
        }
    }

    /// The app does not reach the server: why, and the two ways back.
    @ViewBuilder private func lost(_ server: ServerMirror) -> some View {
        if let other = model.cloudMovedTo(.server(serverID)), let host = model.lastKnownCloudHost(.server(serverID)) {
            Label("The address \(host) belongs to \(model.name(of: other)) now.", systemImage: "arrow.right.circle")
        }
        ServerStatusLine(server: server)
        if server.status != .notPaired {
            LabeledContent {
                Button("Enter Address…") { changingAddress = true }
            } label: {
                Text("Server on this Mac or in your network")
                Text("Enter its own address, e.g. http://localhost:7636. The pairing stays.")
            }
            if server.status != .tunnelDown {
                Text("Somewhere else? Then connect it to ModLight Cloud again:")
                connect(server)
            }
        }
    }

    private func connect(_ server: ServerMirror) -> some View {
        CloudConnectControls(
            link: server.cloudLink, offline: server.status != .online,
            help: "Opens modlight.ai in the browser. There you sign in, book if needed, and confirm. The server's name is shown there.",
            activating: "Confirmed. The server is connecting…",
            connect: { model.connectCloud(serverID) }, cancel: { model.cancelCloudLink(serverID) },
            activate: { code in
                let problem = await model.activateCloud(serverID, code: code)
                if problem == nil { model.cancelCloudLink(serverID) }
                return problem
            })
    }

    private func disconnect(anyway: Bool = false) async {
        working = true
        message = nil
        defer { working = false }
        switch await model.disconnectCloud(serverID, anyway: anyway) {
        case .done: break
        case .onlyWay: onlyWay = true
        case .failed(let problem): message = problem
        }
    }
}

/// Where this app reaches a server, in its settings.
struct ServerAddressRow: View {
    let server: ServerMirror
    @State private var changing = false

    var body: some View {
        LabeledContent("Address") {
            HStack {
                if let own = server.entry.ownURL { Text(own.absoluteString).textSelection(.enabled) } else { Text("Only through ModLight Cloud") }
                Button("Change…") { changing = true }
            }
        }
        .sheet(isPresented: $changing) { ServerAddressSheet(serverID: server.id) }
        if server.status == .online, server.viaCloud, server.entry.ownURL != nil {
            Label("It does not answer there right now. This app uses its ModLight Cloud address meanwhile.", systemImage: "globe")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// The server's own address, typed again. A server on this Mac is found by itself.
struct ServerAddressSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let serverID: UUID
    @State private var address = ""
    @State private var found: String?
    @State private var checking = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("The server's own address").font(.title2.weight(.semibold))
            Text("The address in your network or on the internet, not the one under modlight.cloud. It is in the server's log, in the box MODLIGHT SERVER – CONNECTION. The pairing stays.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextField("Address", text: $address, prompt: Text(verbatim: "http://192.168.1.20:7636")).onSubmit { save() }
            if let found, address != found {
                HStack {
                    Label("A ModLight server answers on this Mac: \(found)", systemImage: "checkmark.circle").foregroundStyle(.green)
                    Spacer()
                    Button("Use") { address = found; save() }
                }
            }
            if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if checking { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Check and Save") { save() }
                    .keyboardShortcut(.defaultAction).buttonStyle(.glassProminent)
                    .disabled(checking || address.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 480)
        .task {
            address = model.server(serverID)?.entry.ownURL?.absoluteString ?? ""
            found = await model.serverOnThisMac()
        }
    }

    private func save() {
        guard !checking else { return }
        checking = true
        Task {
            error = await model.changeAddress(serverID, to: address)
            checking = false
            if error == nil { dismiss() }
        }
    }
}
