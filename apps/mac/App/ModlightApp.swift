import ModlightEngine
import SwiftUI

@main
struct ModlightApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel(testData: UserDefaults.standard.string(forKey: "ModlightTestData"))
    @Environment(\.openWindow) private var openWindow

    private let updates = Updates.shared

    var body: some Scene {
        Window("ModLight", id: "main") {
            RootView()
                .environment(model)
                .onAppear {
                    delegate.model = model
                    if Snapshots.requestedDirectory == nil { model.launch() }
                }
        }
        .defaultSize(width: 980, height: 640)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updates.check() }
                    .disabled(!updates.isAvailable || !updates.canCheck)
            }
            CommandGroup(replacing: .newItem) {
                Button("New Model…") { model.addModel() }
                    .keyboardShortcut("n")
                    .disabled(!model.canAddAnywhere)
                Button("Add Server…") { model.showingAddServer = true }
            }
            CommandGroup(before: .sidebar) {
                Button("Overview") { model.selection = .overview }.keyboardShortcut("1")
                Button("Models") { model.selection = .models }.keyboardShortcut("2")
                Button("Agents") { model.selection = .agents }.keyboardShortcut("3")
                Button("Costs") { model.selection = .costs }.keyboardShortcut("4")
                Button("Devices") { model.selection = .devices }.keyboardShortcut("5")
                Divider()
            }
            CommandMenu("Model") {
                let selected = model.selectedModel
                let phase = selected.map { model.run($0.id).phase } ?? .stopped
                Button("Start…") { model.startingModel = selected }
                    // ⌘R refreshes, as in the toolbar.
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(selected.map { !model.canStart($0) } ?? true || phase != .stopped && phase != .failed)
                Button("Stop") { if let selected { Task { await model.stop(selected) } } }
                    .keyboardShortcut(".")
                    .disabled(selected == nil || phase == .stopped || phase == .failed)
                Button("Extend by One Hour") { if let selected { Task { await model.extend(selected, by: 3600) } } }
                    .keyboardShortcut("e")
                    .disabled(selected == nil || phase == .stopped || phase == .failed)
                Divider()
                Button("Edit…") { model.editingModel = selected }
                    .disabled(selected == nil || (phase != .stopped && phase != .failed))
            }
            CommandMenu("Agent") {
                Button("Connect Agent…") {
                    if let selected = model.selectedModel { model.connectAgent(to: selected) } else { model.selection = .agents }
                }
                Divider()
                Button("Copy Address") { Pasteboard.copy(model.localBaseURL) }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                Button("Copy Key") { Pasteboard.copy(model.gatewayKey ?? "") }
                Button("Copy OpenCode Configuration") { Pasteboard.copy(model.openCodeConfig(baseURL: model.localBaseURL)) }
            }
            CommandGroup(replacing: .help) {
                Button("ModLight Help") { openWindow(id: "help") }
                    .keyboardShortcut("?")
                Button("Run Setup Again…") { model.showingSetup = true }
                Button("Send Feedback…") {
                    model.feedbackAbout = .local
                    openWindow(id: "feedback")
                }
                Divider()
                Link("RunPod Console", destination: Links.runpodConsole)
                Link("ModLight on GitHub", destination: Links.repository)
            }
        }

        Window("Move ModLight", id: "move") {
            MoveToApplicationsView()
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)

        Window("ModLight Help", id: "help") {
            HelpView()
        }
        .defaultSize(width: 760, height: 620)

        // A window, not a sheet: the user can look things up in ModLight while writing.
        Window("Send Feedback", id: "feedback") {
            FeedbackView()
                .environment(model)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)

        Settings {
            SettingsView()
                .environment(model)
        }

        MenuBarExtra {
            MenuBarView()
                .environment(model)
        } label: {
            MenuBarLabel(model: model)
        }
        .menuBarExtraStyle(.window)
    }
}

/// The menu bar icon: a lit bulb while anything runs or answers, so neither a running pod nor
/// paid use of an API model is ever invisible. Green for pods, the provider's colour for API models.
struct MenuBarLabel: View {
    let model: AppModel

    var body: some View {
        let lamp = model.menuBarLamp
        Image(nsImage: lamp.image())
            .accessibilityLabel(Text(lamp.accessibilityText))
    }
}

enum Links {
    static let runpodConsole = URL(string: "https://console.runpod.io")!
    static let runpodAPIKeys = URL(string: "https://console.runpod.io/user/settings")!
    static let runpodBilling = URL(string: "https://console.runpod.io/user/billing")!
    static let veniceAPIKeys = URL(string: "https://venice.ai/settings/api")!
    static let veniceSignUp = URL(string: "https://venice.ai/sign-up")!
    static let venicePricing = URL(string: "https://docs.venice.ai/overview/pricing")!
    static let hetznerSignUp = URL(string: "https://accounts.hetzner.com/signUp")!
    static let huggingFaceTokens = URL(string: "https://huggingface.co/settings/tokens")!
    static let huggingFace = URL(string: "https://huggingface.co/models?pipeline_tag=text-generation&sort=trending")!
    static let privacy = URL(string: String(localized: "https://modlight.ai/privacy", comment: "The privacy policy in this language"))!
    static let repository = URL(string: "https://github.com/LOGIN-TB/modlight")!
    static let openCode = URL(string: "https://opencode.ai/docs/models")!
    static let claudeCodeGateway = URL(string: "https://code.claude.com/docs/en/llm-gateway")!
    static let codexConfig = URL(string: "https://learn.chatgpt.com/docs/config-file/config-reference")!
    static let hermes = URL(string: "https://hermes-agent.nousresearch.com/docs/integrations/providers")!
    static let openClaw = URL(string: "https://docs.openclaw.ai/gateway/config-tools/custom-providers")!
    static let pi = URL(string: "https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/models.md")!
    static let serverCompose = URL(string: "https://github.com/LOGIN-TB/modlight/blob/main/server/docker-compose.yml")!
    static let serverDocs = URL(string: "https://github.com/LOGIN-TB/modlight/blob/main/server/README.md")!
}

enum Pasteboard {
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

extension Bundle {
    /// Builds without a Sparkle key (local development) do not check for updates.
    var isUnconfiguredForUpdates: Bool {
        (object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? "").isEmpty
    }
}
