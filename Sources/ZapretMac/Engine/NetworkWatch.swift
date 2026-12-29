import AppKit
import Foundation
import Observation
import ZapretMacKit

/// The saved networks, and which network this Mac is on, by its Wi-Fi name.
/// With no saved networks nothing is watched and no name is read.
@Observable
final class NetworkWatch {
    enum Status: Equatable {
        /// Not looked yet.
        case idle
        case checking, offline, wired, unnamed
        case named(String)
    }

    /// What the add and edit sheet is working on.
    struct Draft: Identifiable {
        let id = UUID()
        /// The saved network being edited, or nil for the current one.
        var editing: UUID?
        var name = ""
        var strategy: String?
        var bypass = NetworkBypass.leave
        var ssid = ""
    }

    fileprivate(set) var saved: [SavedNetwork] {
        didSet { defaults.set(try? JSONEncoder().encode(saved), forKey: "networks") }
    }
    fileprivate(set) var status = Status.idle
    /// nil until the Networks tab or a saved network needs it.
    fileprivate(set) var access: WiFiNameAccess?
    /// The add or edit sheet on the Settings window.
    var draft: Draft?
    /// A network turned the bypass on while the app opened (for the Toggle action).
    fileprivate(set) var turnedOnAtLaunch = false

    /// Test runs never ask for access or look at the real network.
    let source: any WiFiNameSource = Store.isOverridden ? FakeWiFiName() : SystemWiFiName()
    fileprivate var switcher: NetworkSwitcher
    /// Add This Network waits for the answer to macOS's question.
    @ObservationIgnored fileprivate var addsWhenAllowed = false
    @ObservationIgnored fileprivate var looks: Task<Void, Never>?
    @ObservationIgnored private let defaults: UserDefaults

    private static let generalKey = "networkGeneralStrategy"

    init(defaults: UserDefaults) {
        self.defaults = defaults
        saved = defaults.data(forKey: "networks").flatMap { try? JSONDecoder().decode([SavedNetwork].self, from: $0) } ?? []
        switcher = NetworkSwitcher(generalStrategy: defaults.string(forKey: Self.generalKey))
    }

    /// The saved network this Mac is on now.
    var current: SavedNetwork? {
        guard case .named = status else { return nil }
        return switcher.current(in: saved)
    }

    /// The general strategy while a saved network uses its own.
    var generalStrategy: String? { switcher.generalStrategy }

    func stopLooking() { looks?.cancel() }

    fileprivate func saveGeneral() { defaults.set(switcher.generalStrategy, forKey: Self.generalKey) }
}

extension AppModel {
    private var bypassSetting: BypassSetting { BypassSetting(strategy: prefs.strategyID, isOn: engine.isOn) }

    /// Built in, or one of the person's own that still exists.
    func strategyExists(_ id: String) -> Bool {
        Preset.all.contains { "preset:\($0.id)" == id } || customStrategies().contains { $0.selectionID == id }
    }

    /// A deleted strategy sets nothing.
    private func usable(_ networks: [SavedNetwork]) -> [SavedNetwork] {
        networks.map { network in
            var network = network
            if let id = network.strategy, !strategyExists(id) { network.strategy = nil }
            return network
        }
    }

    /// Carries out what the switcher decided. A running scan has its own tpws
    /// copies and goes on.
    private func use(_ setting: BypassSetting) {
        let strategy = strategyExists(setting.strategy) ? setting.strategy : "preset:\(Preset.defaultID)"
        let changed = strategy != prefs.strategyID
        // The general strategy is on disk before a network's own replaces it,
        // and stays there until it is back.
        if networks.generalStrategy != nil { networks.saveGeneral() }
        if changed { prefs.strategyID = strategy }
        networks.saveGeneral()
        if setting.isOn != engine.isOn {
            if setting.isOn { turnOn() } else { turnOff() }
        } else if changed {
            restartIfRunning()
        }
    }

    // MARK: - Watching

    /// One look at the network. `isLast`: no more follow for this change.
    func networkRead(_ reading: NetworkReading, isLast: Bool) {
        networks.status = switch reading {
        case .offline: .offline
        case .wired: .wired
        case .wifi(let name): .named(name)
        case .unnamedWiFi: isLast ? .unnamed : .checking
        }
        guard let place = reading.place(isLast: isLast) else { return }
        use(networks.switcher.joined(place, saved: usable(networks.saved), now: bypassSetting))
    }

    /// Watches only while there are saved networks.
    private func watchNetworks() {
        networks.source.onAccessChange = { [weak self] in self?.networkAccessChanged() }
        if networks.saved.isEmpty {
            networks.stopLooking()
            networks.source.stop()
            networks.status = .idle
        } else {
            networks.source.start { [weak self] in self?.lookAtNetwork() }
        }
    }

    /// Looks a few times over the next seconds; a newer change starts over.
    func lookAtNetwork() {
        guard !networks.saved.isEmpty else { return }
        networks.stopLooking()
        networks.looks = Task { [weak self] in
            var named = 0
            for (index, wait) in NetworkReading.waits.enumerated() {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled, let self else { return }
                networks.access = await networks.source.access()
                let reading = await networks.source.look()
                guard !Task.isCancelled else { return }
                networkRead(reading, isLast: index == NetworkReading.waits.count - 1)
                // One more look confirms a name.
                if case .wifi = reading { named += 1 }
                if named > 1 || reading == .wired { return }
            }
        }
    }

    /// Reads whether the app has access. Never asks.
    func refreshNetworkAccess() async {
        watchNetworks()
        networks.access = await networks.source.access()
    }

    private func networkAccessChanged() {
        Task {
            await refreshNetworkAccess()
            if networks.addsWhenAllowed, networks.access != .notAsked {
                networks.addsWhenAllowed = false
                if networks.access == .allowed { await openAddSheet() }
            }
            lookAtNetwork()
        }
    }

    /// At launch, in this order: the network's strategy and on or off, then
    /// "turn the bypass on when ZapretMac opens" for what it leaves alone. With
    /// saved networks it waits up to 3 seconds for the name; a network
    /// recognized later applies then.
    ///
    /// Right after an update the bypass comes back the way it was instead.
    func turnOnAtLaunch() async {
        let resumed = updates.installer.takeResume()
        #if UPDATE_TEST
        launch(on: .unknown, resumed: resumed)
        #endif
        guard !Store.isOverridden else { return }
        var place: NetworkSwitcher.Place? = networks.saved.isEmpty ? .unknown : nil
        for attempt in 0..<12 where place == nil {
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(250)) }
            let reading = await networks.source.look()
            place = reading.place(isLast: false)
            if case .wifi(let name) = reading { networks.status = .named(name) }
            // No access: there will be no name to wait for.
            if attempt == 3, await networks.source.access() != .allowed { break }
        }
        launch(on: place, resumed: resumed)
        guard !networks.saved.isEmpty else { return }
        await refreshNetworkAccess()
        lookAtNetwork()
    }

    func launch(on place: NetworkSwitcher.Place?, resumed: Bool? = nil) {
        let turnsOn = prefs.startOnLaunch
        var setting = networks.switcher.launched(on: place, saved: usable(networks.saved), strategy: prefs.strategyID, turnsOn: turnsOn)
        if let resumed { setting.isOn = resumed }
        // Switched on by hand while this waited for the network.
        if engine.isOn { setting.isOn = true }
        networks.turnedOnAtLaunch = setting.isOn && !turnsOn
        use(setting)
    }

    // MARK: - Saving networks

    /// Add This Network. The first time, macOS asks for Location access, and
    /// the sheet opens after the person allows it.
    func addCurrentNetwork() async {
        await refreshNetworkAccess()
        switch networks.access {
        case .allowed: await openAddSheet()
        case .notAsked:
            networks.addsWhenAllowed = true
            networks.source.request()
        default: break
        }
    }

    /// Allow…: access is missing for networks saved before.
    func allowNetworkNames() { networks.source.request() }

    private func openAddSheet() async {
        var reading = await networks.source.look()
        // Right after the answer the name can take a moment.
        for _ in 0..<5 where reading == .unnamedWiFi {
            try? await Task.sleep(for: .milliseconds(300))
            reading = await networks.source.look()
        }
        networkRead(reading, isLast: true)
        guard case .wifi(let name) = reading else { return }
        if let current = networks.current { return edit(current) }
        networks.draft = .init(name: name, strategy: prefs.strategyID, ssid: name)
    }

    func edit(_ network: SavedNetwork) {
        networks.draft = .init(editing: network.id, name: network.name, strategy: network.strategy,
                               bypass: network.bypass, ssid: network.ssid)
    }

    func save(_ draft: NetworkWatch.Draft) {
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !draft.ssid.isEmpty else { return }
        let network = SavedNetwork(id: draft.editing ?? UUID(), name: name, ssid: draft.ssid,
                                   strategy: draft.strategy, bypass: draft.bypass)
        var list = networks.saved
        if let index = list.firstIndex(where: { $0.id == network.id }) { list[index] = network } else { list.append(network) }
        setNetworks(list)
    }

    func removeNetwork(_ id: UUID) {
        setNetworks(networks.saved.filter { $0.id != id })
    }

    private func setNetworks(_ list: [SavedNetwork]) {
        let old = usable(networks.saved)
        networks.saved = list
        use(networks.switcher.edited(from: old, to: usable(list), now: bypassSetting))
        watchNetworks()
    }

    // MARK: - The general strategy, for backups

    /// The strategy for networks that are not saved.
    var generalStrategyID: String { networks.generalStrategy ?? prefs.strategyID }

    /// An imported backup replaces the general strategy; a saved network's
    /// own stays in use.
    func setGeneralStrategy(_ id: String) {
        let now = networks.switcher.setGeneral(strategy: id, now: prefs.strategyID)
        networks.saveGeneral()
        prefs.strategyID = now
    }
}
