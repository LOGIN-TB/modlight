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

    /// The short form of server/docker-compose.yml, with the app's language filled in.
    private static var compose: String { """
        services:
          modlight:
            image: ghcr.io/login-tb/modlight-server:latest
            pull_policy: always
            restart: unless-stopped
            environment:
              - HOST_PORT=7636
              - MODLIGHT_LANG=\(AppLanguage.code)
            volumes:
              - modlight-data:/data
            ports:
              - "7636:8080"
        volumes:
          modlight-data:
        """ }

    /// One command on the server: installs or updates it and prints the box once it answers, in
    /// the app's language.
    private static var install: String {
        "curl -fsSL https://raw.githubusercontent.com/LOGIN-TB/modlight/main/server/install.sh | MODLIGHT_LANG=\(AppLanguage.code) sh"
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
            model.selection = .device(.server(id))
        } catch {
            self.error = Describe.error(error)
        }
    }
}

/// One of a server's keys: who uses it, when it was last used, and revoking it.
struct TokenRow: View {
    @Environment(AppModel.self) private var model
    let server: ServerMirror
    let token: ClientToken
    @Binding var copied: String?
    @State private var confirming = false
    @State private var shown = false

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
                if shown, let key = token.token { Text(key).font(.caption.monospaced()).textSelection(.enabled) }
            }
            Spacer()
            if let key = token.token {
                Button(shown ? "Hide" : "Show") { shown.toggle() }
                Button(copied == key ? "Copied" : "Copy") { Pasteboard.copy(key); copied = key }
            }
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

struct NewAccessKeySheet: View {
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
            Text("New Key").font(.title2.weight(.semibold))
            Form {
                TextField("For", text: $name, prompt: Text("e.g. OpenCode on the laptop"))
                Text("Only a name, so you can tell your keys apart later.").font(.callout).foregroundStyle(.secondary)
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
            created(try await model.createAccessKey(on: server, name: name, models: limited ? Array(chosen) : nil))
            dismiss()
        } catch {
            self.error = Describe.serverError(error)
        }
    }
}

/// Entering a key this Mac does not know, once: the server tells which of its keys it is.
struct EnterAccessKeySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let server: ServerMirror
    let baseURL: String
    /// The key chosen in the page, for a server that cannot tell which one was entered.
    let expected: ClientToken?
    let entered: (ClientToken) -> Void
    @State private var text = ""
    @State private var checking = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Enter a Key for \(server.entry.name)").font(.title2.weight(.semibold))
            Form {
                SecureField("Key", text: $text, prompt: Text(verbatim: "ml-…"))
                Text("You find it where you use it already, for example in the agent's configuration. ModLight keeps it in this Mac's keychain.")
                    .font(.callout).foregroundStyle(.secondary)
                if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Use This Key") { Task { await check() } }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.glassProminent)
                    .disabled(checking || key.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private var key: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func check() async {
        checking = true
        defer { checking = false }
        await model.loadTokens(server.id)
        switch AccessKeys.match(key, in: server.tokens) {
        case .key(let found): keep(found)
        case .unknown: error = String(localized: "\(server.entry.name) does not accept this key. It may be revoked or belong to another server.")
        case .unsupported:
            guard var expected, let url = URL(string: "\(baseURL)/models") else {
                error = String(localized: "Update this server to 0.18 to enter a key here, or create a new one.")
                return
            }
            var request = URLRequest(url: url, timeoutInterval: 8)
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            guard let (_, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else {
                error = String(localized: "\(server.entry.name) does not accept this key. It may be revoked or belong to another server.")
                return
            }
            expected.token = key
            keep(expected)
        }
    }

    private func keep(_ key: ClientToken) {
        model.remember(key, for: server)
        entered(key)
        dismiss()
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
        case .noDevice:
            Label("No longer reachable: its ModLight Cloud address is not connected to this server any more, and this app knows no other one.", systemImage: "wifi.exclamationmark")
                .foregroundStyle(.orange)
        case .tunnelDown:
            Label("Not reachable: the server's tunnel to ModLight Cloud is down. Is the server running and online?", systemImage: "wifi.exclamationmark")
                .foregroundStyle(.orange)
        case .notPaired:
            Label("The server no longer accepts this Mac. Remove it and pair again with a new code.", systemImage: "key.slash")
                .foregroundStyle(.red)
        }
    }
}
