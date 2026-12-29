import AppKit
import SwiftData
import SwiftUI
import ZapretMacKit

/// Settings > Networks: the network this Mac is on, and the saved ones with
/// the strategy and on or off each of them uses.
struct NetworkSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var networks = model.networks
        Section {
            LabeledContent {
                action
            } label: {
                Text(title)
                Text(detail)
            }
        } header: {
            Text("This network")
        }
        Section {
            if networks.saved.isEmpty {
                ContentUnavailableView("No Saved Networks", systemImage: "network",
                                       description: Text("Add the Wi-Fi network you are on to give it its own strategy, or to turn the bypass on or off there."))
                    .frame(maxWidth: .infinity)
            }
            ForEach(networks.saved) { network in
                LabeledContent {
                    Button("Edit…") { model.edit(network) }
                } label: {
                    Text(verbatim: network.name)
                    Text(model.summary(of: network))
                }
                .contextMenu {
                    Button("Edit…") { model.edit(network) }
                    Button("Remove", role: .destructive) { model.removeNetwork(network.id) }
                }
            }
        } header: {
            Text("Saved networks")
        } footer: {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("When this Mac joins a saved network, ZapretMac uses its settings. When it leaves, your general settings come back.")
                Text("If you change something that a saved network sets, the change lasts until this Mac joins another network or ZapretMac opens again.")
                Text("ZapretMac recognizes a network by its Wi-Fi name, so networks with the same name count as one. The names stay on this Mac, and backups do not include them.")
            }
            .foregroundStyle(.secondary)
        }
        .task { await model.refreshNetworkAccess() }
        // The person comes back from System Settings: look again.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.refreshNetworkAccess() }
        }
        .sheet(item: $networks.draft) { draft in
            NetworkSheet(draft: draft)
                .environment(model)
                .modelContainer(model.container)
                .themed()
        }
    }

    @ViewBuilder
    private var action: some View {
        let networks = model.networks
        switch networks.access {
        case .denied, .servicesOff:
            Button("Open System Settings…") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_LocationServices") {
                    NSWorkspace.shared.open(url)
                }
            }
        case .notAsked where !networks.saved.isEmpty:
            Button("Allow…") { model.allowNetworkNames() }
        default:
            if let current = networks.current {
                Button("Edit…") { model.edit(current) }
            } else {
                // With nothing saved the app does not look until this is clicked.
                Button("Add This Network…") { Task { await model.addCurrentNetwork() } }
                    .disabled(!networks.saved.isEmpty && !isNamed)
            }
        }
    }

    private var isNamed: Bool { if case .named = model.networks.status { true } else { false } }

    private var title: String {
        let networks = model.networks
        switch networks.access {
        case .denied: return String(localized: "Location access is off")
        case .servicesOff: return String(localized: "Location Services is off")
        case .notAsked where !networks.saved.isEmpty: return String(localized: "Location access is needed")
        default: break
        }
        if let current = networks.current { return current.name }
        return switch networks.status {
        case .idle: String(localized: "Not saved")
        case .checking: String(localized: "Looking at the network…")
        case .offline: String(localized: "Not connected")
        case .wired: String(localized: "Not on Wi-Fi")
        case .unnamed: String(localized: "No Wi-Fi name")
        case .named(let name): name
        }
    }

    private var detail: String {
        let networks = model.networks
        switch networks.access {
        case .denied: return String(localized: "Allow ZapretMac under Location Services to use saved networks. Until then, your general settings apply.")
        case .servicesOff: return String(localized: "macOS shows Wi-Fi names only while Location Services is on. Until then, your general settings apply.")
        case .notAsked: return String(localized: "macOS treats Wi-Fi names as location, so it asks you first. ZapretMac reads only the name, never asks for your position, and sends nothing.")
        default: break
        }
        if let current = networks.current { return model.summary(of: current) }
        return switch networks.status {
        case .checking: String(localized: "This takes a few seconds.")
        case .offline: String(localized: "Connect to Wi-Fi to add a network.")
        case .wired: String(localized: "This Mac's traffic goes through a cable. Only Wi-Fi networks can be saved, so your general settings apply.")
        case .unnamed: String(localized: "macOS does not give a name for this Wi-Fi network, so it cannot be saved. Your general settings apply.")
        case .named where !networks.saved.isEmpty: String(localized: "Not saved. Your general settings apply.")
        case .idle, .named: String(localized: "Your general settings apply.")
        }
    }
}

extension AppModel {
    func strategyName(_ id: String) -> String {
        if let own = customStrategies().first(where: { $0.selectionID == id }) { return own.name }
        return Preset.all.first { "preset:\($0.id)" == id }?.name ?? String(localized: "Deleted strategy")
    }

    /// "Split, Bypass on": what a saved network sets.
    func summary(of network: SavedNetwork) -> String {
        var parts: [String] = []
        if let id = network.strategy { parts.append(strategyName(id)) }
        switch network.bypass {
        case .leave: break
        case .on: parts.append(String(localized: "Bypass on"))
        case .off: parts.append(String(localized: "Bypass off"))
        }
        return parts.isEmpty ? String(localized: "General settings") : parts.joined(separator: " · ")
    }
}

/// Names a network and chooses what it uses.
private struct NetworkSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \CustomStrategy.createdAt) private var custom: [CustomStrategy]
    @State var draft: NetworkWatch.Draft
    @State private var confirmRemove = false

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Name", text: $draft.name, prompt: Text("Home"))
                    LabeledContent("Wi-Fi name") { Text(verbatim: draft.ssid) }
                    Picker("Strategy", selection: $draft.strategy) {
                        Text("Don't change").tag(String?.none)
                        Divider()
                        ForEach(Preset.all) { Text($0.name).tag(String?.some("preset:\($0.id)")) }
                        if !custom.isEmpty {
                            Divider()
                            ForEach(custom) { Text($0.name).tag(String?.some($0.selectionID)) }
                        }
                        if let id = draft.strategy, !model.strategyExists(id) {
                            Text("Deleted strategy").tag(String?.some(id))
                        }
                    }
                    .tint(Palette.accentText)
                    Picker("Bypass", selection: $draft.bypass) {
                        Text("Don't change").tag(NetworkBypass.leave)
                        Text("Turn on").tag(NetworkBypass.on)
                        Text("Turn off").tag(NetworkBypass.off)
                    }
                    .tint(Palette.accentText)
                } header: {
                    Text(draft.editing == nil ? String(localized: "Add This Network") : String(localized: "Edit Network"))
                }
            }
            .formStyle(.grouped)
            .fitsContent()
            HStack {
                if draft.editing != nil {
                    Button("Remove…", role: .destructive) { confirmRemove = true }
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    model.save(draft)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, Space.xl)
            .padding(.bottom, Space.xl)
        }
        .frame(width: 440)
        .noInitialFocus()
        .confirmationDialog("Remove this network?", isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) {
                if let id = draft.editing { model.removeNetwork(id) }
                dismiss()
            }
        } message: {
            Text("ZapretMac then uses your general settings there.")
        }
    }
}

/// The quiet line for a saved network, in the menu bar panel and on Overview:
/// "Home: Split". Shows nothing on other networks.
struct NetworkLine: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let network = model.networks.current {
            Label(model.engine.isOn ? String(localized: "\(network.name): \(model.activeStrategy.name)")
                      : String(localized: "\(network.name): bypass off"),
                  systemImage: "network")
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help("This Mac is on a saved network. Its settings are in Settings > Networks.")
        }
    }
}

/// Opens Settings > Networks from the Bypass menu.
struct NetworksButton: View {
    let model: AppModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button("Networks…") {
            model.settingsTab = .networks
            openSettings()
        }
    }
}
