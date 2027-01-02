import ModlightEngine
import SwiftUI

/// The main window: five fixed entries and Settings in the sidebar, however many models and servers
/// there are, and the chosen page beside it. Standard NavigationSplitView and toolbar, so the system
/// draws them in Liquid Glass; no custom backgrounds behind bars.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var model = model
        Group {
            if model.showingSetup {
                // Inline, not a sheet: macOS refuses to quit an app while a sheet is attached, and
                // the first launch must always be easy to leave.
                SetupView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                NavigationSplitView {
                    Sidebar()
                        .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
                } detail: {
                    Detail()
                }
                .sheet(isPresented: $model.showingAddModel, onDismiss: { model.addSheetDismissed() }) { AddModelChooser(target: model.addingTo) }
                .sheet(item: $model.editingModel) { item in
                    if item.isPod { AddModelSheet(editing: item, target: model.source(of: item.id)) } else { RenameAPIModelSheet(item: item) }
                }
                .sheet(isPresented: $model.showingAddServer, onDismiss: { model.offerTransferAfterPairing() }) { AddServerSheet() }
                .sheet(item: $model.transfer) { TransferSheet(request: $0) }
                .sheet(item: $model.startingModel) { StartSheet(model: $0) }
                .toolbar {
                    ToolbarItem {
                        Button {
                            Task { await model.refreshNow() }
                        } label: {
                            Label("Refresh", systemImage: "arrow.clockwise")
                        }
                        .keyboardShortcut("r", modifiers: .command)
                        .disabled(model.refreshing)
                        .help("Ask RunPod and the servers now")
                    }
                }
            }
        }
        .onAppear {
            model.openMainWindow = { openWindow(id: "main") }
            if MoveToApplications.shouldOffer { openWindow(id: "move") }
        }
    }
}

private struct Sidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // A model's page belongs to Models, a device's page to Devices: the entry stays selected.
        List(selection: Binding(get: { model.selection?.section }, set: { if let item = $0 { model.selection = item } })) {
            Section {
                Label("Overview", systemImage: "house").tag(SidebarItem.overview)
                Label("Models", systemImage: "cpu").tag(SidebarItem.models)
                Label("Agents", systemImage: "terminal").tag(SidebarItem.agents)
                Label("Costs", systemImage: "chart.bar").tag(SidebarItem.costs)
                Label("Devices", systemImage: "desktopcomputer").tag(SidebarItem.devices)
            }
            Section {
                Label("Settings", systemImage: "gearshape").tag(SidebarItem.settings)
            }
        }
        .listStyle(.sidebar)
        .safeAreaBar(edge: .bottom) {
            Text("ModLight \(Format.appVersion)").font(.caption2).foregroundStyle(.tertiary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.vertical, 8)
        }
    }
}

/// A server that does not answer, or no longer accepts this app, in a few words.
struct ServerStatusRow: View {
    let server: ServerMirror

    var body: some View {
        switch server.status {
        case .online: EmptyView()
        case .connecting:
            Label("Connecting…", systemImage: "hourglass").font(.caption).foregroundStyle(.secondary)
        case .unreachable:
            Label(server.lastContact.map { String(localized: "Not reachable · as of \(Format.time($0))") } ?? String(localized: "Not reachable"),
                  systemImage: "wifi.exclamationmark").font(.caption).foregroundStyle(.orange)
        case .noDevice:
            Label("Not connected to ModLight Cloud", systemImage: "wifi.exclamationmark").font(.caption).foregroundStyle(.orange)
        case .tunnelDown:
            Label("Tunnel to ModLight Cloud down", systemImage: "wifi.exclamationmark").font(.caption).foregroundStyle(.orange)
        case .notPaired:
            Label("Pairing revoked", systemImage: "key.slash").font(.caption).foregroundStyle(.red)
        }
    }
}

/// The chosen section, with a model's or a device's page on top of its list.
private struct Detail: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let section = model.selection?.section ?? .overview
        NavigationStack(path: Binding(get: { model.selection?.path ?? [] }, set: { path in
            // A stack on its way out empties its path. That must not undo the jump that replaced it,
            // for example from a model to its device.
            guard model.selection?.section ?? .overview == section else { return }
            model.selection = path.last ?? section
        })) {
            page(section)
                .navigationDestination(for: SidebarItem.self) { page($0) }
        }
        // A new stack per section, so nothing slides when the sidebar is used.
        .id(section)
    }

    @ViewBuilder private func page(_ item: SidebarItem) -> some View {
        switch item {
        case .overview: OverviewView()
        case .models: ModelListView()
        case .model(let id):
            if let item = model.model(id) {
                if item.isPod { ModelDetailView(item: item) } else { APIModelDetailView(item: item) }
            } else { NoModelView() }
        case .agents: AgentsView()
        case .costs: CostsView()
        case .devices: DeviceListView()
        case .device(let source): DeviceView(source: source)
        case .settings: GeneralSettings().navigationTitle("Settings")
        }
    }
}

/// Shown when there is no model to show: first steps instead of an empty pane.
struct NoModelView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if !model.hasAnyProvider && !model.canAddAnywhere {
            ContentUnavailableView {
                Label("Connect ModLight to a Provider", systemImage: "key")
            } description: {
                Text("RunPod for models on your own rented GPU, Venice or Hetzner for ready models billed per token. Setting up takes about a minute.")
            } actions: {
                Button("Set Up…") { model.showingSetup = true }.buttonStyle(.glassProminent)
            }
        } else {
            ContentUnavailableView {
                Label("No Models Yet", systemImage: "cpu")
            } description: {
                Text("Choose one from Hugging Face for a rented GPU, or a ready one at Venice or Hetzner. ModLight shows what it costs.")
            } actions: {
                Button("Add Model…") { model.addModel() }.buttonStyle(.glassProminent)
            }
        }
    }
}
