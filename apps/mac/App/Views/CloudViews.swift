import ModlightEngine
import SwiftUI

/// Connecting to ModLight Cloud, the same for this Mac and for a server: the browser first, a code
/// from the account as the second way.
struct CloudConnectControls: View {
    let link: CloudLinkProgress?
    var disabled = false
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
    private static let offer = URL(string: "https://modlight.ai/cloud")!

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
        case .starting, .failed, nil:
            HStack {
                Button("Connect to ModLight Cloud…", action: connect)
                    .buttonStyle(.borderedProminent)
                    .disabled(working || disabled || link == .starting)
                    .help(help)
                Spacer()
                Link(destination: Self.offer) { Label("About ModLight Cloud", systemImage: "arrow.up.forward.square") }
            }
            if case .failed(let reason) = link {
                Label(reason, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
            DisclosureGroup("I have an activation code", isExpanded: $enteringCode) {
                HStack {
                    TextField("Activation code", text: $code, prompt: Text(verbatim: "MLC-XXXXX-XXXXX-XXXXX-X"))
                        .font(.body.monospaced())
                        .onSubmit { submit() }
                    Button(working ? "Activating…" : "Activate") { submit() }
                        .disabled(working || disabled || code.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            if let message { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
        }
    }

    private func submit() {
        guard !working, !disabled else { return }
        working = true
        Task {
            message = await activate(code)
            if message == nil { code = "" }
            working = false
        }
    }
}

/// Subscription and tunnel, as both settings pages show them.
struct CloudStatusRows: View {
    let status: CloudStatus.Subscription?
    let tunnel: CloudStatus.Tunnel

    var body: some View {
        LabeledContent("Subscription") { Text(subscription) }
        LabeledContent("Tunnel") {
            switch tunnel {
            case .connected: Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .connecting: Label("Connecting…", systemImage: "hourglass")
            case .error: Label("Interrupted, retrying", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            case .off: Text("Off").foregroundStyle(.secondary)
            }
        }
    }

    private var subscription: LocalizedStringKey {
        switch status {
        case .active: "Active"
        case .grace: "Payment due: still active for a few days"
        case .expired: "Expired"
        case .replaced: "Activated elsewhere: connect again to use it here"
        case nil: "Unknown"
        }
    }
}

/// ModLight Cloud for this Mac, under Settings → Network & Access: off until the user connects it,
/// with what becomes reachable said before the button.
struct MacCloudSection: View {
    @Environment(AppModel.self) private var model
    @State private var copied: String?
    @State private var confirmingDisconnect = false
    @State private var confirmingNewKey = false
    @State private var disconnecting = false

    var body: some View {
        Section {
            if let cloud = model.state.cloud {
                Toggle("Reachable from anywhere", isOn: Binding(
                    get: { cloud.enabled }, set: { on in Task { await model.setCloudEnabled(on) } }))
                CopyRow(title: "Address from anywhere", value: cloud.url, copied: $copied)
                CloudStatusRows(status: cloud.status, tunnel: model.cloudTunnel.state)
                if let error = model.cloudTunnel.error, model.cloudTunnel.state == .error {
                    Text(error).font(.caption).foregroundStyle(.secondary)
                }
                Toggle(isOn: Binding(
                    get: { model.state.settings.cloudMayStartPods },
                    set: { on in Task { await model.updateSettings { $0.cloudMayStartPods = on } } })) {
                    Text("Requests from anywhere may start pods")
                    Text("Off: a stopped pod stays stopped until you start it here. API models answer either way. Your spending limits always apply.")
                }
                if cloud.status == .expired || cloud.status == .replaced || model.cloudLink != nil { connect }
                HStack {
                    Link(destination: CloudLinkClient.portal) { Label("Manage Subscription", systemImage: "arrow.up.forward.square") }
                    Spacer()
                    Button("Create New Key…") { confirmingNewKey = true }
                    Button("Disconnect…", role: .destructive) { confirmingDisconnect = true }
                        .disabled(disconnecting)
                }
            } else {
                Text("Reach the models on this Mac from anywhere at an address of its own under modlight.cloud, without an open port. ModLight opens the connection itself.")
                    .fixedSize(horizontal: false, vertical: true)
                Text("Reachable are only this Mac's models, with a key of their own. Settings, your ModLight servers and other devices in your network are not.")
                    .fixedSize(horizontal: false, vertical: true)
                connect
            }
        } header: {
            Text("ModLight Cloud on this Mac")
        } footer: {
            Text("Works only while this Mac is awake and ModLight is running. For models that should answer around the clock, connect a ModLight server instead.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .confirmationDialog("Disconnect this Mac from ModLight Cloud?", isPresented: $confirmingDisconnect) {
            Button("Disconnect", role: .destructive) {
                disconnecting = true
                Task { await model.disconnectMacCloud(); disconnecting = false }
            }
        } message: {
            Text("The address under modlight.cloud stops working for this Mac, and its key is deleted. The subscription stays; you can connect again at any time.")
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
