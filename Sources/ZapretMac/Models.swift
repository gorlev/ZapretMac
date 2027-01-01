import AppKit
import Foundation
import ServiceManagement
import SwiftData
import ZapretMacKit

/// A site in one of the two lists.
@Model
final class DomainEntry {
    var domain: String
    /// false: "Sites to unblock". true: "Never touch".
    var isExcluded: Bool = false
    var isEnabled: Bool = true
    var createdAt: Date = Date.now
    var uuid: UUID = UUID()

    init(domain: String, isExcluded: Bool = false) {
        self.domain = domain
        self.isExcluded = isExcluded
    }

    /// An IP address or range (S-103) rather than a domain: it goes to the
    /// ipset file. Read from the text, so stores need no new field.
    var isAddress: Bool { IPRanges.isAddress(domain) }
}

/// A strategy a person made, stored as tpws flags.
@Model
final class CustomStrategy {
    var name: String
    var commandLine: String
    var createdAt: Date = Date.now
    var uuid: UUID = UUID()

    init(name: String, commandLine: String) {
        self.name = name
        self.commandLine = commandLine
    }

    var options: StrategyOptions { StrategyOptions(commandLine: commandLine) }
    var selectionID: String { "custom:\(uuid.uuidString)" }
}

/// The sidebar pages. Snapshot mode walks through every case.
enum SidebarItem: String, CaseIterable, Identifiable {
    case overview, strategies, domains, log

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: String(localized: "Overview")
        case .strategies: String(localized: "Strategies")
        case .domains: String(localized: "Sites")
        case .log: String(localized: "Log")
        }
    }

    var symbol: String {
        switch self {
        case .overview: "shield.lefthalf.filled"
        case .strategies: "slider.horizontal.3"
        case .domains: "globe"
        case .log: "text.alignleft"
        }
    }

    var shortcut: Character {
        switch self {
        case .overview: "1"
        case .strategies: "2"
        case .domains: "3"
        case .log: "4"
        }
    }
}

/// What the strategy editor sheet is working on.
struct StrategyDraft: Identifiable {
    var id = UUID()
    /// The custom strategy being edited, or nil for a new one.
    var editing: UUID?
    var name: String
    var options: StrategyOptions
}

/// App-wide state that menus, toolbars, and views share.
@Observable
final class AppModel {
    let container: ModelContainer
    let engine: Engine
    /// The root helper for Transparent mode (S-080, S-081).
    let helper = HelperClient.shared
    /// Whether web traffic gets to tpws in Transparent mode; another app can take it over first.
    private(set) var transparentCheck = TransparentCheck()
    /// What test runs answer instead of asking the network: they load no pf rules.
    @ObservationIgnored var transparentProbe: (@Sendable () async -> TransparentCheck.Outcome)?
    let prefs = Prefs.shared
    /// The self-test swaps in one with a pretend `networksetup`.
    var proxy: SystemProxy
    private var proxyWork: Task<Void, Never>?
    /// The person turned the bypass off, and tpws still runs until the Mac's
    /// proxy settings are back: macOS may be asking for a password.
    private(set) var isTurningOff = false
    /// The proxy is about to point to tpws, or does from now on.
    @ObservationIgnored private var isPointingProxy = false
    /// Puts the proxy settings back when the app is force-quit or crashes.
    private let proxyGuard = ProxyGuard()
    /// Serves the PAC file while the system proxy is in PAC mode (S-072).
    let pacServer = PACServer()
    /// S-104: the Mac's LAN address, watched for changes.
    let shareMonitor = ShareMonitor()
    let finder = StrategyFinder()
    /// Tells VoiceOver when the bypass turns on, off, or stops.
    @ObservationIgnored private var announcer: BypassAnnouncer?
    /// Saved networks with their own strategy and on or off.
    let networks = NetworkWatch(defaults: Prefs.shared.defaults)
    let updates = UpdateChecker(defaults: Prefs.shared.defaults)
    /// Notices when the strategy stops opening the person's sites.
    let strategyWatch = StrategyWatcher()
    var showFinder = false
    /// The first-launch screen. Automated runs open it only on request.
    var showWelcome = !AppDelegate.isAutomated && !Prefs.shared.welcomeSeen
    /// The welcome screen closes into Find a Strategy.
    @ObservationIgnored var findAfterWelcome = false
    /// Quick tries the strategies; Thorough runs blockcheck's tpws matrix.
    var finderDepth: ScanDepth = .quick
    /// How often a thorough scan runs each try: 1 or 3 (S-102).
    var finderRepeats = 1
    /// The page reopens where it was left. Test and snapshot runs start on Overview.
    var sidebar: SidebarItem? = Store.isOverridden ? .overview
        : SidebarItem(rawValue: UserDefaults.standard.string(forKey: "sidebar.page") ?? "") ?? .overview {
        didSet { if !Store.isOverridden, let sidebar { UserDefaults.standard.set(sidebar.rawValue, forKey: "sidebar.page") } }
    }
    var draft: StrategyDraft?
    /// Bumped by the Add Sites command; the Sites page focuses its field.
    var addSitesRequest = 0
    var check: SiteCheck.Result?
    /// The address `check` is about; the person may have typed another since.
    var checkedURL: URL?
    var isChecking = false
    /// What kind of block the checked site has, when it did not open directly (S-101).
    var checkDiagnosis: BlockKind?
    var isDiagnosingCheck = false
    /// The last site check ran in Transparent mode: its one fetch already went through tpws.
    var checkTransparent = false
    /// The Add Subscription sheet, and which list a new subscription feeds.
    var showAddSubscription = false
    var addSubscriptionExcluded = false
    /// A suggested list the sheet fills in when it opens (S-106; snapshots use it).
    var addSubscriptionSuggestion: SuggestedList?
    /// Subscriptions downloading now, by uuid: their rows show progress.
    var updatingSubscriptions = Set<UUID>()
    /// S-100: the sites tpws added to `Store.autoHostlistURL`, as last read.
    var autoSites: [String] = []
    /// What the app already copied from the helper's file, see `AutoHostlistFile.newSites`.
    @ObservationIgnored var takenHelperSites: Set<String> = []
    /// Checks once an hour whether a subscription is a day old.
    @ObservationIgnored var subscriptionTimer: Timer?
    /// The Problem Report sheet.
    var showReport = false
    /// The encrypted DNS steps, a sheet on the Settings window.
    var showDNSSetup = false
    /// Settings reopens on the last tab. Test and snapshot runs leave it alone.
    var settingsTab: SettingsTab = SettingsTab(rawValue: UserDefaults.standard.string(forKey: "settings.tab") ?? "") ?? .general {
        didSet { if !Store.isOverridden { UserDefaults.standard.set(settingsTab.rawValue, forKey: "settings.tab") } }
    }

    init(container: ModelContainer) {
        self.container = container
        proxy = SystemProxy(defaults: Prefs.shared.defaults, networksetup: SystemProxy.testNetworksetup,
                            askAdmin: SystemProxy.testAskAdmin)
        engine = Engine(runner: Self.runner(transparent: Prefs.shared.transparentMode, helper: HelperClient.shared,
                                            blockQUIC: Prefs.shared.blockQUIC))
        engine.onFailure = { [weak self] reason in
            guard let self else { return }
            // Nothing listens on the port now: give apps their old proxy back.
            settleProxy()
            if !Store.isOverridden { Notifier.post(title: String(localized: "ZapretMac stopped"), body: reason) }
        }
        // A scan paused Transparent mode: back on, unless the next scan already runs.
        finder.onEnd = { [weak self] in Task { self?.checkHelper() } }
        announcer = BypassAnnouncer(engine: engine)
        startShareMonitor()
        strategyWatch.model = self
        updates.installer.bypassIsOn = { [weak self] in self?.engine.isOn == true }
    }

    private var context: ModelContext { container.mainContext }

    // MARK: - Undo

    /// Ties SwiftData to the window's undo manager, so Edit > Undo brings
    /// back deleted sites and strategies, and rewrites the hostlist files.
    func attachUndo(_ undoManager: UndoManager?) {
        guard let undoManager, context.undoManager !== undoManager else { return }
        context.undoManager = undoManager
        for name in [NSNotification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
            NotificationCenter.default.addObserver(forName: name, object: undoManager, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.listsChanged() }
            }
        }
    }

    private func undoName(_ name: String) {
        context.undoManager?.setActionName(name)
    }

    func requestAddSites() {
        sidebar = .domains
        addSitesRequest += 1
    }

    // MARK: - Strategies

    func customStrategies() -> [CustomStrategy] {
        (try? context.fetch(FetchDescriptor<CustomStrategy>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
    }

    /// Every built-in strategy, then the person's own.
    var savedStrategies: [(id: String, name: String, arguments: [String])] {
        Preset.all.map { (id: "preset:\($0.id)", name: $0.name, arguments: $0.options.arguments) }
            + customStrategies().map { (id: $0.selectionID, name: $0.name, arguments: $0.options.arguments) }
    }

    /// The chosen strategy's name and flags. Falls back to the default preset
    /// when the chosen custom one was deleted.
    var activeStrategy: (name: String, arguments: [String]) {
        let id = prefs.strategyID
        if id.hasPrefix("custom:"), let custom = customStrategies().first(where: { $0.selectionID == id }) {
            return (custom.name, custom.options.arguments)
        }
        let preset = Preset.with(id: String(id.dropFirst("preset:".count))) ?? Preset.with(id: Preset.defaultID)!
        return (preset.name, preset.options.arguments)
    }

    func choose(strategy id: String) {
        guard prefs.strategyID != id else { return }
        prefs.strategyID = id
        restartIfRunning()
    }

    func newStrategy(from options: StrategyOptions = StrategyOptions(commandLine: "--split-pos=1,midsld"), name: String = "") {
        draft = StrategyDraft(editing: nil, name: name, options: options)
    }

    /// tpws flags on the clipboard, or nil when it holds something else.
    var clipboardFlags: StrategyOptions? {
        guard let text = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              text.hasPrefix("--"), text.count < 2000 else { return nil }
        return StrategyOptions(commandLine: text)
    }

    func newStrategyFromClipboard() {
        guard let options = clipboardFlags else { NSSound.beep(); return }
        newStrategy(from: options, name: "")
    }

    func copyFlags(_ commandLine: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(commandLine, forType: .string)
    }

    func edit(_ strategy: CustomStrategy) {
        draft = StrategyDraft(editing: strategy.uuid, name: strategy.name, options: strategy.options)
    }

    @discardableResult
    func save(_ draft: StrategyDraft) -> CustomStrategy {
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let strategy: CustomStrategy
        if let id = draft.editing, let existing = customStrategies().first(where: { $0.uuid == id }) {
            existing.name = name
            existing.commandLine = draft.options.commandLine
            strategy = existing
        } else {
            strategy = CustomStrategy(name: name, commandLine: draft.options.commandLine)
            context.insert(strategy)
        }
        try? context.save()
        if prefs.strategyID == strategy.selectionID { restartIfRunning() } else { choose(strategy: strategy.selectionID) }
        return strategy
    }

    func delete(_ strategy: CustomStrategy) {
        let wasActive = prefs.strategyID == strategy.selectionID
        context.delete(strategy)
        try? context.save()
        undoName("Delete Strategy")
        if wasActive { choose(strategy: "preset:\(Preset.defaultID)") }
    }

    // MARK: - Sites

    func domains(excluded: Bool) -> [DomainEntry] {
        let all = (try? context.fetch(FetchDescriptor<DomainEntry>(sortBy: [SortDescriptor(\.domain)]))) ?? []
        return all.filter { $0.isExcluded == excluded }
    }

    /// Adds every domain, IP address, and range in pasted text. Returns how
    /// many were new.
    @discardableResult
    func addDomains(from text: String, excluded: Bool) -> Int {
        let existing = Set(domains(excluded: excluded).map(\.domain))
        let routed = IPRanges.route(text)
        var added = 0
        for domain in routed.domains + routed.addresses where !existing.contains(domain) {
            context.insert(DomainEntry(domain: domain, isExcluded: excluded))
            added += 1
        }
        try? context.save()
        if added > 0 {
            undoName(String(localized: "Add \(added) Sites"))
            listsChanged()
        }
        return added
    }

    func remove(_ entries: [DomainEntry]) {
        for entry in entries { context.delete(entry) }
        try? context.save()
        undoName(String(localized: "Delete \(entries.count) Sites"))
        listsChanged()
    }

    /// The lists feed tpws only through files: rewrite them and restart.
    func listsChanged() {
        try? context.save()
        writeLists()
        restartIfRunning()
    }

    /// My list plus the turned-on subscriptions: what tpws and the PAC file use.
    func mergedDomains(excluded: Bool) -> [String] {
        merged(.domains, excluded: excluded)
    }

    /// My list's IP addresses and ranges plus the turned-on IP lists (S-103).
    func mergedAddresses(excluded: Bool) -> [String] {
        merged(.addresses, excluded: excluded)
    }

    private func merged(_ kind: ListKind, excluded: Bool) -> [String] {
        let own = domains(excluded: excluded).filter { $0.isEnabled && $0.isAddress == (kind == .addresses) }.map(\.domain)
        let lists = subscriptions(excluded: excluded).filter { $0.isEnabled && $0.listKind == kind }.map(subscriptionDomains)
        return SiteListSubscription.merge(own, lists)
    }

    /// Writes My list and the turned-on subscriptions into the files tpws
    /// reads: hostlists and ipsets. Returns true when any file changed.
    @discardableResult
    func writeLists() -> Bool {
        if prefs.transparentMode { reloadAutoSites() }
        var changed = false
        let files: [(URL, [String])] = [
            (Store.hostlistURL, hostlistSites), (Store.excludeURL, mergedDomains(excluded: true)),
            (Store.ipsetURL, mergedAddresses(excluded: false)), (Store.ipsetExcludeURL, mergedAddresses(excluded: true)),
        ]
        for (url, entries) in files {
            let text = Domains.fileContents(entries)
            if (try? String(contentsOf: url, encoding: .utf8)) != text {
                changed = true
                try? text.write(to: url, atomically: true, encoding: .utf8)
            }
        }
        return changed
    }

    var includeCount: Int { domains(excluded: false).filter(\.isEnabled).count }

    // MARK: - On and off

    /// Each list file is passed only when it has entries; the hostlist also
    /// when nothing else is in My list, so an empty My list still matches nothing.
    var command: TPWSCommand {
        let hasDomains = !hostlistSites.isEmpty
        let hasAddresses = !mergedAddresses(excluded: false).isEmpty
        let exclude = !mergedDomains(excluded: true).isEmpty
        let excludeAddresses = !mergedAddresses(excluded: true).isEmpty
        return TPWSCommand(port: prefs.port, strategy: activeStrategy.arguments, scope: prefs.scope,
                           hostlistPath: hasDomains || !hasAddresses ? Store.hostlistURL.path : nil,
                           excludePath: exclude ? Store.excludeURL.path : nil,
                           ipsetPath: hasAddresses ? Store.ipsetURL.path : nil,
                           ipsetExcludePath: excludeAddresses ? Store.ipsetExcludeURL.path : nil,
                           debug: prefs.verboseLog, pidFile: Store.pidURL.path,
                           mode: prefs.transparentMode ? .transparent : .socks,
                           shareAddress: sharedAddress?.ip,
                           autoHostlist: prefs.autoHostlist ? .init(path: Store.autoHostlistURL.path) : nil)
    }

    /// The person's own switch, so they have seen why Transparent mode is off.
    func toggle() {
        if prefs.transparentReturn == .notice { prefs.transparentReturn = .seen }
        if isWantedOn { turnOff() } else { turnOn() }
    }

    /// On, and not waiting to be turned off.
    var isWantedOn: Bool { engine.isOn && !isTurningOff }

    // MARK: - Global shortcut (S-073)

    /// True when macOS refused the shortcut, usually because another app uses it.
    var globalShortcutFailed = false

    /// Saves a newly recorded shortcut (nil removes it) and registers it system-wide.
    func setGlobalShortcut(_ shortcut: GlobalShortcut?) {
        prefs.globalShortcut = shortcut
        registerGlobalShortcut()
    }

    /// Registers the saved shortcut, or removes the registration when there is none.
    func registerGlobalShortcut() {
        GlobalHotKey.shared.onPress = { [weak self] in self?.globalShortcutPressed() }
        if let shortcut = prefs.globalShortcut {
            globalShortcutFailed = !GlobalHotKey.shared.register(shortcut)
        } else {
            GlobalHotKey.shared.unregister()
            globalShortcutFailed = false
        }
    }

    /// The global shortcut: the same switch as Command-B, plus a HUD that says which way it went.
    func globalShortcutPressed() {
        let wasOn = isWantedOn
        toggle()
        guard isTurningOff else { BypassHUD.shared.show(state: wasOn ? .stopped : .running); return }
        // macOS may refuse: show how it ended.
        Task {
            await proxySettled()
            BypassHUD.shared.show(state: engine.state)
        }
    }

    func turnOn() {
        isTurningOff = false
        proxy.lastError = nil
        writeLists()
        engine.start(command)
        settleProxy()
    }

    /// tpws stops at once when no app is sent to it. Otherwise the Mac's proxy
    /// settings go back first, and it keeps running when macOS refuses that.
    func turnOff() {
        proxy.lastError = nil
        let isInUse = !prefs.transparentMode && engine.isOn
            && (proxy.isApplied || proxy.isBusy || isPointingProxy || proxy.points(to: prefs.port))
        isTurningOff = isInUse
        if !isInUse { engine.stop() }
        settleProxy()
    }

    // MARK: - Transparent mode (S-081, S-082)

    static func runner(transparent: Bool, helper: HelperClient, blockQUIC: Bool) -> any TPWSRunner {
        transparent ? HelperTPWSRunner(caller: helper.caller, blockQUIC: blockQUIC) : LocalTPWSRunner()
    }

    /// Turns Transparent mode on or off. Turning it on needs the helper ready.
    /// While running, tpws stops, the engine swaps its runner, and starts again.
    @discardableResult
    func setTransparentMode(_ on: Bool) -> Bool {
        if on, helper.state != .ready { return false }
        // It would send a running scan's test connections through tpws: on when the scan ends.
        if on, finder.isRunning {
            prefs.transparentReturn = .paused
            return true
        }
        prefs.transparentReturn = .none
        if on || prefs.transparentMode { switchMode(transparent: on) }
        return true
    }

    /// The pf rules are loaded with tpws, so a running Transparent mode restarts.
    func setBlockQUIC(_ on: Bool) {
        guard on != prefs.blockQUIC else { return }
        prefs.blockQUIC = on
        if prefs.transparentMode { switchMode(transparent: true) }
    }

    /// On, but another app takes the web traffic before the pf rules see it.
    var transparentHasNoEffect: Bool {
        prefs.transparentMode && engine.state == .running && transparentCheck.isBypassed
    }

    static var transparentNoEffectText: String {
        String(localized: "Web traffic does not reach ZapretMac. An antivirus or VPN app may be taking it over. Use the system proxy instead.")
    }

    /// Asks once when it is time to. The helper watch calls it every few seconds.
    func checkTransparentTraffic(at now: Date = .now) async {
        guard prefs.transparentMode, engine.state == .running else {
            if transparentCheck != TransparentCheck() { transparentCheck = TransparentCheck() }
            return
        }
        guard transparentCheck.isDue(at: now) else { return }
        let had = transparentHasNoEffect
        let outcome = if let transparentProbe {
            await transparentProbe()
        } else {
            Store.isOverridden ? .unknown : await Task.detached { TransparentCheck.probe() }.value
        }
        // Turned off or restarted while it waited: the answer is about nothing.
        guard prefs.transparentMode, engine.state == .running else { return }
        transparentCheck.record(outcome, at: now)
        if transparentHasNoEffect, !had { Announce.now(Self.transparentNoEffectText) }
    }

    /// From Transparent mode to the system proxy, with the bypass on or off as it was.
    func useSystemProxyInstead() {
        prefs.useSystemProxy = true
        setTransparentMode(false)
    }

    private func switchMode(transparent on: Bool) {
        transparentCheck = TransparentCheck()
        let wasOn = isWantedOn
        prefs.transparentMode = on
        engine.use(Self.runner(transparent: on, helper: helper, blockQUIC: prefs.blockQUIC))
        if wasOn {
            turnOn()
        } else if on, proxy.isApplied || pacServer.isRunning {
            Task { await releaseProxy() }
        }
    }

    /// S-082: the helper was removed, needs approval, or is from another version
    /// while Transparent mode is on. Falls back to the local SOCKS proxy and says
    /// why. Turns the mode back on once the helper works again or a scan ended.
    func checkHelper() {
        if prefs.transparentMode {
            guard helper.state != .ready else {
                // Back on already; a crash can leave the wish behind.
                if prefs.transparentReturn != .none { prefs.transparentReturn = .none }
                return
            }
            prefs.transparentReturn = .notice
            moveMode(transparent: false)
        } else if prefs.transparentReturn != .none, !finder.isRunning, !helper.isWorking {
            if helper.state == .ready {
                moveMode(transparent: true)
                prefs.transparentReturn = .none
            } else if prefs.transparentReturn == .paused {
                prefs.transparentReturn = .notice
            }
        }
    }

    /// Why Transparent mode is off although the person had it on. Stays until they act on it.
    var transparentNotice: String? {
        guard prefs.transparentReturn == .notice, !prefs.transparentMode else { return nil }
        return switch helper.state {
        case .outdated:
            String(localized: "ZapretMac was updated, so its helper needs an update too. Then Transparent mode turns back on.")
        case .needsApproval:
            String(localized: "Its helper needs your approval in System Settings. Transparent mode turns back on after that.")
        default:
            String(localized: "Its helper is no longer installed. Install it again in Settings > Advanced, and Transparent mode turns back on.")
        }
    }

    /// Updates the helper from the notice; Transparent mode comes back with it.
    func updateHelper() async {
        await helper.register()
        checkHelper()
    }

    /// The app switches the mode, not the person: the bypass stays on if it was meant to be.
    private func moveMode(transparent on: Bool) {
        // A removed helper also takes tpws with it, and the restart through it
        // fails: run locally again whenever the bypass was meant to be on.
        let failed = if case .failed = engine.state { true } else { false }
        switchMode(transparent: on)
        if failed { turnOn() }
    }

    /// Running, but no app is sent through the bypass unless the person set the
    /// address by hand.
    var needsProxy: Bool {
        engine.state == .running && !prefs.transparentMode && !prefs.useSystemProxy
    }

    var needsProxyText: String {
        String(localized: "Apps do not use the bypass until you turn on the system proxy or point your browser at SOCKS5 127.0.0.1:\(String(prefs.port)).")
    }

    /// Removes the helper. The mode goes off first, so no rules point at a stopped tpws.
    func removeHelper() async {
        setTransparentMode(false)
        await helper.unregister()
    }

    /// Looks at the helper's state every few seconds while Transparent mode is
    /// on or waits for the helper: System Settings never calls back.
    func startHelperWatch() {
        Task { [weak self] in
            while let self {
                if prefs.transparentMode || prefs.transparentReturn != .none {
                    helper.refresh()
                    checkHelper()
                }
                if prefs.transparentMode {
                    reloadAutoSites()
                    if engine.state == .running, helper.helperVersion == nil { await helper.checkVersion() }
                }
                await checkTransparentTraffic()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    /// S-082, at launch: a force-quit app can leave pf rules behind. The helper
    /// removes them when the app's connection drops; this makes sure.
    func cleanUpHelperAtLaunch() async {
        helper.refresh()
        guard helper.state == .ready, !engine.isOn else { return }
        _ = await helper.caller.cleanUp()
    }

    func restartIfRunning() {
        guard engine.isOn else { return }
        writeLists()
        engine.start(command)
        proxyInputsChanged()
    }

    func systemProxyChanged() {
        guard engine.isOn, !prefs.transparentMode else { return }
        Task {
            if prefs.useSystemProxy { await applyProxy() } else { await releaseProxy() }
        }
    }

    func portChanged() {
        guard engine.isOn else { return }
        restartIfRunning()
        if proxy.isApplied {
            Task {
                await proxy.restore()
                await applyProxy()
            }
        }
    }

    // MARK: - System proxy mode (S-072)

    /// My list sends only the listed sites through the system proxy, with a
    /// PAC file; All sites sends everything to the SOCKS proxy. So does adding
    /// sites automatically: tpws must see a site fail before it can add it, and
    /// it leaves sites outside the lists unchanged.
    var proxyMode: ProxyMode { prefs.scope == .listOnly && !prefs.autoHostlist ? .pac : .socks }

    /// The PAC script for the enabled lists and the current port.
    func pacScript() -> String {
        PACFile.script(include: mergedDomains(excluded: false),
                       exclude: mergedDomains(excluded: true),
                       port: prefs.port)
    }

    /// Starts the PAC server (or gives it the current lists) and returns
    /// the PAC file's address.
    func servePAC() async -> URL? {
        await pacServer.start(preferredPort: prefs.port + 1, script: pacScript())
    }

    /// Applies the system proxy in the mode the Sites choice asks for.
    private func applyProxy() async {
        switch proxyMode {
        case .socks:
            await proxy.apply(port: prefs.port)
            if proxy.mode == .socks { pacServer.stop() }
        case .pac:
            // No port for the PAC file: every site goes to SOCKS rather than none.
            guard let url = await servePAC() else { await proxy.apply(port: prefs.port); return }
            await proxy.apply(port: prefs.port, pacURL: url)
        }
    }

    /// Brings the Mac's proxy settings in line with the bypass. One change at a
    /// time, each looking at the state when its turn comes, so turning the
    /// bypass off and on quickly ends with the right one.
    private func settleProxy() {
        let previous = proxyWork
        proxyWork = Task {
            await previous?.value
            // No app is sent to tpws before it listens; that can take a while (`TPWSPortWait`).
            while engine.state == .starting, !isTurningOff, !prefs.transparentMode { try? await Task.sleep(for: .milliseconds(50)) }
            if isWantedOn, !prefs.transparentMode {
                isPointingProxy = true
                defer { isPointingProxy = false }
                // Before any change. Test runs have no settings to guard unless they bring a pretend Mac.
                if !Store.isOverridden { proxyGuard.start(port: prefs.port) }
                else if SystemProxy.testProgram != nil { proxyGuard.start(port: prefs.port, suite: Prefs.testSuite) }
                if !prefs.useSystemProxy { await proxy.resumeManual(port: prefs.port) } else if !proxy.isApplied { await applyProxy() }
            } else {
                // tpws is no SOCKS proxy now, or stops next: apps get their own settings back.
                let isBack = await releaseProxyAsking()
                if isTurningOff {
                    isTurningOff = false
                    if isBack { engine.stop() } else { sayStillOn() }
                } else if !isBack {
                    proxy.lastError = proxyLeftText
                }
                if isBack { ProxyGuard.forgetReopening(prefs.defaults) }
                // A proxy that stays behind still needs its guard.
                if isBack, !engine.isOn || prefs.transparentMode { proxyGuard.stop() }
            }
        }
    }

    /// Puts back every setting that points to tpws, with a password prompt if
    /// macOS wants one. False when it was refused; nothing more is asked then.
    private func releaseProxyAsking() async -> Bool {
        if proxy.isApplied || pacServer.isRunning {
            await releaseProxy()
            guard !proxy.isApplied else { return false }
        }
        return await proxy.pauseManual(port: prefs.port)
    }

    /// Turning off was refused: tpws still runs, so sites still open.
    private func sayStillOn() {
        guard engine.isOn else { proxy.lastError = proxyLeftText; return }
        let reason = proxy.lastError ?? SystemProxy.cancelled
        let text = reason == SystemProxy.cancelled
            ? String(localized: "The bypass is still on. Turning it off changes this Mac's proxy settings, and macOS needs an administrator password for that. Turn it off again to enter the password.")
            : String(localized: "The bypass is still on. \(reason)")
        proxy.lastError = text
        Announce.now(text)
        // From the menu bar or a shortcut there is often no window to read it in.
        if !Store.isOverridden, !NSApp.windows.contains(where: { $0.canBecomeMain && $0.isVisible }) {
            Notifier.post(title: String(localized: "Bypass is on"), body: text)
        }
    }

    /// For a proxy that still points to tpws while no SOCKS tpws runs. nil while one does.
    private var proxyLeftText: String? {
        guard !engine.isOn || prefs.transparentMode else { return nil }
        return String(localized: "Sites may not open, because this Mac's proxy settings still point to ZapretMac. Turn the bypass on or off, and enter an administrator password when macOS asks for it.")
    }

    /// Waits for the proxy changes asked for so far.
    func proxySettled() async { await proxyWork?.value }

    /// At quit, before tpws stops: no app is left with a proxy that does not
    /// answer. Never asks for a password; false when macOS wants one.
    @discardableResult
    func releaseProxyNow() -> Bool { proxy.restoreNow() && proxy.pauseManualNow(port: prefs.port) }

    /// The same with a password prompt, after the changes asked for so far.
    func releaseProxyToQuit() async -> Bool {
        let previous = proxyWork
        let work = Task {
            await previous?.value
            while proxy.isBusy { try? await Task.sleep(for: .milliseconds(50)) }
            return await releaseProxyAsking()
        }
        proxyWork = Task { _ = await work.value }
        return await work.value
    }

    /// The person kept the app open after the proxy could not be put back.
    func staysOpen() { proxy.lastError = proxyLeftText }

    /// The app ends the normal way, so the guard has nothing to do.
    func endProxyGuard() { proxyGuard.stop() }

    /// Puts the old proxy settings back, then stops serving the PAC file.
    private func releaseProxy() async {
        await proxy.restore()
        if !proxy.isApplied { pacServer.stop() }
    }

    /// The lists, the port, or the Sites choice changed while on: serve the
    /// new PAC file, and switch between SOCKS and PAC mode when needed.
    private func proxyInputsChanged() {
        if pacServer.isRunning { pacServer.update(pacScript()) }
        guard proxy.isApplied, proxy.mode != proxyMode else { return }
        Task { await applyProxy() }
    }

    /// At launch: put back a proxy left pointing at a dead tpws by a crash.
    func recoverFromCrash() {
        guard !engine.isOn else { return }
        let previous = proxyWork
        proxyWork = Task {
            await previous?.value
            await ProxyGuard.waitForEarlier()
            proxy.reload()
            if proxy.isApplied { proxy.restoreNow() }
        }
        settleProxy()
    }

    func runCheck() {
        guard let url = SiteCheck.url(from: prefs.testURL) else { return }
        isChecking = true
        checkedURL = url
        check = nil
        checkDiagnosis = nil
        // In Transparent mode tpws is no SOCKS proxy: every fetch already goes through it.
        let port = engine.state == .running && !prefs.transparentMode ? prefs.port : nil
        let transparent = engine.state == .running && prefs.transparentMode
        checkTransparent = transparent
        let resolver = finder.resolver
        let flags = activeStrategy.arguments
        Task {
            let result = await SiteCheck.run(url, port: port)
            check = result
            isChecking = false
            if checkedURL == url { Announce.now(result.verdict(transparent: transparent)) }
            if let via = transparent ? result.direct : result.throughZapret, flags == activeStrategy.arguments {
                strategyWatch.siteChecked(url, opened: via.isOK)
            }
            guard !result.direct.isOK, let host = url.host else { return }
            isDiagnosingCheck = true
            let kind: BlockKind?
            if transparent {
                // The address test would connect to tpws instead of the site. The
                // DNS answers stay true: tpws does not change them.
                kind = await BlockCheck.checkDNS(host: host, resolver: resolver).verdict == .spoofed ? .dns : nil
            } else {
                kind = await BlockCheck.diagnose(host: host, opensDirectly: false, plainPort: PlainHTTP.port(of: url),
                                                 resolver: resolver)
            }
            // A newer check may have started meanwhile.
            if check == result { checkDiagnosis = kind }
            isDiagnosingCheck = false
        }
    }

    // MARK: - Find a strategy

    /// The window shows one sheet at a time; menu commands wait for it.
    var hasSheet: Bool { showWelcome || showFinder || showAddSubscription || showReport || draft != nil }

    func welcomeClosed() {
        prefs.welcomeSeen = true
        guard findAfterWelcome else { return }
        findAfterWelcome = false
        let host = SiteCheck.url(from: prefs.testURL)?.host
        if prefs.defaults.object(forKey: "finderSites") == nil {
            prefs.finderSites = prefs.testURL
        } else if !SiteCheck.urls(from: prefs.finderSites).contains(where: { $0.host == host }) {
            // Keep the sites the person already saved there.
            prefs.finderSites = prefs.testURL + "\n" + prefs.finderSites
        }
        openFinder()
    }

    func openFinder() {
        if SiteCheck.urls(from: prefs.finderSites).isEmpty {
            prefs.finderSites = SiteCheck.url(from: prefs.testURL) == nil ? "https://discord.com" : prefs.testURL
        }
        showFinder = true
    }

    /// Quick: every built-in strategy, then the user's own. Thorough:
    /// blockcheck's tpws matrix for the address, with a shorter wait per try.
    func startFinder(url: URL, depth: ScanDepth? = nil) {
        startFinder(urls: [url], depth: depth)
    }

    /// Every strategy is tried on every site. A thorough scan picks the HTTP
    /// or HTTPS set by the first address.
    func startFinder(urls: [URL], depth: ScanDepth? = nil) {
        guard let first = urls.first else { return }
        finder.stop()
        // pf would route the tries through the running tpws. `checkHelper` turns
        // the mode back on when the scan ends, or at the next launch after a crash.
        if prefs.transparentMode {
            prefs.transparentReturn = .paused
            switchMode(transparent: false)
        }
        rememberScan(before: first)
        let depth = depth ?? finderDepth
        finderDepth = depth
        switch depth {
        case .quick:
            finder.start(urls: urls, strategies: savedStrategies, depth: .quick)
        case .thorough:
            let list = ScanPlan.tries(for: first).map { (id: $0.id, name: $0.name, arguments: $0.arguments) }
            finder.start(urls: urls, strategies: list, depth: .thorough, timeout: 6, repeats: finderRepeats)
        }
    }

    // MARK: - Save what a scan found (S-091, S-093)

    /// The strategy editor shown on top of Find a Strategy.
    var finderDraft: StrategyDraft?
    /// The address the finder last ran on.
    private(set) var finderURL: URL?
    /// The fastest working row of earlier thorough scans of `keptHost`,
    /// for HTTP (true) and HTTPS (false), kept when the next scan starts.
    private var keptScanBest: [Bool: Trial] = [:]
    private var keptHost = ""

    private static func isHTTP(_ url: URL) -> Bool { url.scheme?.lowercased() == "http" }

    private static func fastest(_ trials: [Trial]) -> Trial? {
        trials.compactMap { t -> (Trial, Int)? in
            if case .works(let ms) = t.status { (t, ms) } else { nil }
        }
        .min { $0.1 < $1.1 }?.0
    }

    /// Keeps the best row of the scan that is about to be replaced, so an
    /// HTTP scan after an HTTPS one (or the other way) can join both.
    private func rememberScan(before next: URL) {
        if let last = finderURL, finder.depth == .thorough, let best = Self.fastest(finder.trials.filter(\.isScan)) {
            keptScanBest[Self.isHTTP(last)] = best
        }
        let host = next.host?.lowercased() ?? ""
        if host != keptHost { keptScanBest = [:]; keptHost = host }
        keptScanBest[Self.isHTTP(next)] = nil
        finderURL = next
    }

    /// The fastest working scan row for HTTP or HTTPS: from the scan on
    /// screen, or from the scan before it on the same site.
    func bestScanRow(http: Bool) -> Trial? {
        if finder.depth == .thorough, let url = finderURL, Self.isHTTP(url) == http,
           let live = Self.fastest(finder.trials.filter(\.isScan)) {
            return live
        }
        return keptScanBest[http]
    }

    /// Opens the strategy editor on top of the finder with a scan row's flags.
    func saveScanRow(_ trial: Trial) {
        let name = trial.name.isEmpty ? String(localized: "\(finder.site) strategy") : trial.name
        finderDraft = StrategyDraft(editing: nil, name: name, options: StrategyOptions(arguments: trial.arguments))
    }

    /// After a thorough scan of an https:// address with no HTTP result yet.
    var canAlsoScanHTTP: Bool {
        guard let url = finderURL, !finder.isRunning, finder.depth == .thorough, !finder.trials.isEmpty else { return false }
        return !Self.isHTTP(url) && keptScanBest[true] == nil
    }

    /// Runs blockcheck's HTTP set on http:// and the same host.
    func alsoScanHTTP() {
        guard let url = finderURL, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        parts.scheme = "http"
        parts.port = nil
        guard let http = parts.url else { return }
        startFinder(url: http, depth: .thorough)
    }

    /// The best HTTP and HTTPS rows joined into one two-profile strategy.
    var joinedScanStrategy: StrategyOptions? {
        guard finder.depth == .thorough, let http = bestScanRow(http: true), let https = bestScanRow(http: false) else { return nil }
        let profiles = StrategyProfiles(http: StrategyOptions(arguments: http.arguments),
                                        https: StrategyOptions(arguments: https.arguments))
        return StrategyOptions(arguments: profiles.arguments)
    }

    func saveJoinedScan() {
        guard let options = joinedScanStrategy else { return }
        finderDraft = StrategyDraft(editing: nil, name: String(localized: "\(finder.site) strategy"), options: options)
    }

    // MARK: - Login item

    var launchAtLogin: Bool {
        get { !Store.isOverridden && SMAppService.mainApp.status == .enabled }
        set {
            // Test and snapshot runs never register a real login item.
            guard !Store.isOverridden else { return }
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSSound.beep()
            }
        }
    }
}
