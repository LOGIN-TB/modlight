import Foundation
import ModlightEngine

/// Where the main window is. The sidebar has five fixed entries, sorted by what the user wants to
/// do, and Settings; a model and a device are pages inside Models and Devices.
enum SidebarItem: Hashable {
    case overview
    case models
    case model(UUID)
    case agents
    case costs
    case devices
    case device(Source)
    case settings

    /// The sidebar entry this page belongs to.
    var section: SidebarItem {
        switch self {
        case .model: .models
        case .device: .devices
        default: self
        }
    }

    /// The pages above the section's first one, for the navigation stack.
    var path: [SidebarItem] { section == self ? [] : [self] }
}

extension AppModel {
    /// This Mac, then every server.
    var sources: [Source] { [.local] + servers.map { .server($0.id) } }

    /// Every model of every device, with the device it is on.
    var allModels: [(source: Source, item: ModlightModel)] {
        sources.flatMap { source in models(in: source).map { (source, $0) } }
    }

    /// Models can be added on some device.
    var canAddAnywhere: Bool { sources.contains { canAdd(in: $0) } }

    /// Opens the add sheet, on the device the list shows if a model can be added there.
    func addModel() {
        addModel(to: ([modelFilter].compactMap { $0 } + sources).first { canAdd(in: $0) } ?? .local)
    }

    /// The Agents page with this model chosen.
    func connectAgent(to model: ModlightModel) {
        agentModelID = model.id
        selection = .agents
    }

    func isValid(_ item: SidebarItem?) -> Bool {
        switch item {
        // A server that has not answered yet may still bring the model.
        case .model(let id): model(id) != nil || servers.contains { $0.snapshot == nil }
        case .device(.server(let id)): server(id) != nil
        case nil: false
        default: true
        }
    }
}
