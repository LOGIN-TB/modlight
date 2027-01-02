import ModlightEngine
import SwiftUI

/// Every model of every device in one list. Where a model runs is a detail of its row and a filter,
/// both only shown once there is a server.
struct ModelListView: View {
    @Environment(AppModel.self) private var model

    private var shown: [(source: Source, item: ModlightModel)] {
        model.allModels.filter { model.modelFilter == nil || $0.source == model.modelFilter }
    }

    private var silent: [ServerMirror] {
        model.servers.filter { $0.status != .online && (model.modelFilter == nil || model.modelFilter == .server($0.id)) }
    }

    var body: some View {
        Group {
            if model.allModels.isEmpty && model.otherMacsPods.isEmpty && silent.isEmpty {
                NoModelView()
            } else {
                list
            }
        }
        .navigationTitle("Models")
        .toolbar {
            if !model.servers.isEmpty {
                ToolbarItem {
                    @Bindable var model = model
                    DevicePicker(selection: $model.modelFilter)
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button { model.addModel() } label: { Label("Add Model…", systemImage: "plus") }
                    .disabled(!model.canAddAnywhere)
                    .help("Add a model")
            }
        }
    }

    private var list: some View {
        Form {
            if let error = model.actionError {
                Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
            }
            if !silent.isEmpty {
                Section {
                    ForEach(silent) { server in
                        LabeledContent {
                            HStack {
                                ServerStatusRow(server: server)
                                Button("Show Device") { model.selection = .device(.server(server.id)) }
                            }
                        } label: {
                            Label(server.entry.name, systemImage: "server.rack")
                        }
                    }
                }
            }
            Section {
                ForEach(shown, id: \.item.id) { entry in
                    ModelListRow(source: entry.source, item: entry.item)
                }
                Button { model.addModel() } label: { Label("Add Model…", systemImage: "plus") }
                    .buttonStyle(.borderless)
                    .disabled(!model.canAddAnywhere)
            } footer: {
                if !model.canAddAnywhere {
                    Text("Connect a provider first, under Devices.").font(.caption).foregroundStyle(.secondary)
                }
            }
            // Found with this Mac's RunPod key and taken over to this Mac.
            if model.hasRunpodKey, model.modelFilter == nil || model.modelFilter == .local { OtherMacsSection() }
        }
        .formStyle(.grouped)
    }
}

/// "All devices", this Mac or a server, for a list or the costs.
struct DevicePicker: View {
    @Environment(AppModel.self) private var model
    @Binding var selection: Source?

    var body: some View {
        Picker("Device", selection: $selection) {
            Text("All devices").tag(Source?.none)
            Divider()
            ForEach(model.sources, id: \.self) { Text(model.name(of: $0)).tag(Optional($0)) }
        }
        .pickerStyle(.menu)
        .help("Show one device only")
    }
}

/// Where something runs, in small print; nothing while this Mac is the only device.
struct DeviceLabel: View {
    @Environment(AppModel.self) private var model
    let source: Source

    var body: some View {
        if !model.servers.isEmpty {
            Label(model.name(of: source), systemImage: source == .local ? "desktopcomputer" : "server.rack")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

/// One model: what it is doing, where, and its one next action. A click opens its page.
private struct ModelListRow: View {
    @Environment(AppModel.self) private var model
    let source: Source
    let item: ModlightModel

    var body: some View {
        let run = model.run(item.id)
        HStack(spacing: 12) {
            Button { model.selection = .model(item.id) } label: {
                HStack {
                    ModelRow(item: item, run: run)
                    Spacer(minLength: 12)
                    DeviceLabel(source: source)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            action(run)
            Button { model.selection = .model(item.id) } label: {
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Show \(item.name)"))
        }
        .contextMenu { menu(run) }
    }

    @ViewBuilder private func action(_ run: ModelRun) -> some View {
        if !item.isPod || run.managedBy != nil {
            EmptyView()
        } else {
            switch run.phase {
            case .stopped, .failed: Button("Start…") { model.startingModel = item }.disabled(!model.canStart(item))
            case .loading, .ready: Button("Stop") { Task { await model.stop(item) } }
            case .creating, .stopping: ProgressView().controlSize(.small)
            }
        }
    }

    @ViewBuilder private func menu(_ run: ModelRun) -> some View {
        Button("Connect Agent…") { model.connectAgent(to: item) }
        Button(item.isPod ? "Edit…" : "Rename…") { model.editingModel = item }
            .disabled(item.isPod && run.phase != .stopped && run.phase != .failed)
        if source == .local, !model.servers.isEmpty {
            Menu("Hand Over to Server") {
                ForEach(model.servers) { server in
                    Button(server.entry.name) { model.transfer = TransferRequest(serverID: server.id, models: [item.id], forModel: true) }
                        .disabled(server.status != .online)
                }
            }
            .disabled(!model.modelsReadyToHandOver.contains { $0.id == item.id })
        }
    }
}
