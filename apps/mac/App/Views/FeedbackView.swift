import ModlightEngine
import SwiftUI

/// "Send Feedback…": a message to the makers of ModLight, about this Mac or one of its servers.
/// Diagnostics are off until ticked, and "What is sent" shows them word for word.
struct FeedbackView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissWindow) private var dismissWindow

    @State private var kind: FeedbackKind
    @State private var message: String
    @State private var email = ""
    @State private var attach: Bool
    @State private var showingContent: Bool
    /// The diagnostics as shown; exactly this text is sent.
    @State private var diagnostics: String?
    @State private var serverSystem: String?
    @State private var diagnosticsError: String?
    @State private var sending = false
    @State private var sent = false
    @State private var error: String?

    init(kind: FeedbackKind = .bug, message: String = "", attach: Bool = false) {
        _kind = State(initialValue: kind)
        _message = State(initialValue: message)
        _attach = State(initialValue: attach)
        _showingContent = State(initialValue: attach)
    }

    private var server: ServerMirror? {
        if case .server(let id) = model.feedbackAbout { model.server(id) } else { nil }
    }
    private var version: String { server.map { $0.snapshot?.version ?? "" } ?? Format.appVersion }
    private var system: String { server == nil ? AppModel.systemVersion : serverSystem ?? "" }
    private var canSend: Bool {
        !sending && FeedbackMessage.isValidMessage(message) && FeedbackMessage.isValidEmail(email) && (!attach || diagnostics != nil)
    }

    var body: some View {
        Group {
            if sent { thanks } else { form }
        }
        .frame(width: 540, height: 620)
        .onDisappear { if sent { startOver() } }
    }

    private var form: some View {
        @Bindable var model = model
        return VStack(spacing: 0) {
            Form {
                Section {
                    Picker("Kind", selection: $kind) {
                        Text("Problem").tag(FeedbackKind.bug)
                        Text("Idea").tag(FeedbackKind.idea)
                        Text("Question").tag(FeedbackKind.question)
                        Text("Praise").tag(FeedbackKind.praise)
                        Text("Other").tag(FeedbackKind.other)
                    }
                    if !model.servers.isEmpty {
                        Picker("About", selection: $model.feedbackAbout) {
                            Text("ModLight on this Mac").tag(Source.local)
                            ForEach(model.servers) { Text($0.entry.name).tag(Source.server($0.id)) }
                        }
                    }
                }
                Section {
                    TextEditor(text: $message)
                        .font(.body)
                        .scrollContentBackground(.hidden)
                        .frame(height: 130)
                        .accessibilityLabel(Text("Message"))
                } header: {
                    Text("Message")
                } footer: {
                    Text("For a problem: what did you do, what happened, and what did you expect? Please leave out keys and passwords.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    TextField("Email (optional)", text: $email, prompt: Text(verbatim: "name@example.com"))
                        .textContentType(.emailAddress)
                } footer: {
                    Text("Only needed if you would like an answer.").font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    Toggle("Attach diagnostics", isOn: $attach)
                    if attach, let diagnosticsError {
                        Label(diagnosticsError, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                    DisclosureGroup("What is sent", isExpanded: $showingContent) {
                        ScrollView {
                            Text(verbatim: content)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(height: 150)
                    }
                } footer: {
                    Text("Diagnostics hold versions, settings, model states and the last errors. Keys, addresses, prompts and the names you gave models are left out. Everything goes to LOGIN SystemHaus GmbH, the maker of ModLight, and is deleted after 24 months at the latest.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
                HStack {
                    Link("Privacy Policy", destination: Links.privacy)
                    Spacer()
                    if sending { ProgressView().controlSize(.small) }
                    Button("Cancel") { dismissWindow(id: "feedback") }
                        .keyboardShortcut(.cancelAction)
                    Button("Send") { Task { await send() } }
                        .buttonStyle(.glassProminent)
                        .disabled(!canSend)
                }
            }
            .padding(20)
        }
        .disabled(sending)
        .task(id: DiagnosticsRequest(about: model.feedbackAbout, attach: attach)) { await loadDiagnostics() }
    }

    private struct DiagnosticsRequest: Equatable { let about: Source; let attach: Bool }

    private var thanks: some View {
        ContentUnavailableView {
            Label("Thank You", systemImage: "checkmark.circle")
        } description: {
            Text(email.isEmpty ? "Your message has arrived." : "Your message has arrived. We can answer you by email.")
        } actions: {
            Button("Close") { dismissWindow(id: "feedback") }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.glassProminent)
            Button("Write Another Message") { startOver() }
        }
    }

    /// Everything but the message, as the portal receives it.
    private var content: String {
        var lines = ["kind: \(kind.rawValue)", "source: \(server == nil ? "mac" : "server")", "version: \(version)", "system: \(system)", "language: \(language)"]
        if !email.isEmpty { lines.append("email: \(email)") }
        if attach { lines += ["", diagnostics ?? "…"] }
        return lines.joined(separator: "\n")
    }

    private var language: String { Bundle.main.preferredLocalizations.first ?? "en" }

    private func loadDiagnostics() async {
        diagnostics = nil
        serverSystem = nil
        diagnosticsError = nil
        guard attach else { return }
        guard let server else { diagnostics = model.diagnostics(); return }
        do {
            let answer = try await server.client(model.keychain).diagnostics()
            guard !Task.isCancelled else { return }
            serverSystem = answer.os
            diagnostics = answer.text
        } catch {
            guard !Task.isCancelled else { return }
            diagnosticsError = if case .refused(404, _, _) = error {
                String(localized: "This server is older than 0.16 and has no diagnostics. Untick the box to send without them.")
            } else {
                Describe.serverError(error)
            }
        }
    }

    private func send() async {
        sending = true
        error = nil
        defer { sending = false }
        let feedback = FeedbackMessage(kind: kind, message: message, email: email, locale: language, source: server == nil ? .mac : .server,
                                       appVersion: version.isEmpty ? nil : version, os: system.isEmpty ? nil : system,
                                       diagnostics: attach ? diagnostics : nil)
        do {
            try await FeedbackClient().send(feedback)
            sent = true
        } catch {
            self.error = Describe.feedbackError(error)
        }
    }

    private func startOver() {
        kind = .bug
        message = ""
        attach = false
        showingContent = false
        error = nil
        sent = false
    }
}
