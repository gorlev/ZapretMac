import Foundation
import Observation
import ZapretMacKit

/// Whether Transparent mode turns back on by itself after it went off without
/// the person asking. Saved, so an update, a quit, or a crash does not lose it.
enum TransparentReturn: String {
    case none
    /// A scan needs it off for a while.
    case paused
    /// The helper stopped working, and the app says so.
    case notice
    /// The same, after the person turned the bypass on or off: no notice any more.
    case seen
}

/// The app's choices, saved in UserDefaults. Test, seed, and snapshot runs
/// (APP_STORE set) use their own suite, so they never change the real ones.
@Observable
final class Prefs {
    static let shared = Prefs()

    let defaults: UserDefaults

    var port: Int { didSet { defaults.set(port, forKey: "port") } }
    /// "preset:<id>" or "custom:<uuid>".
    var strategyID: String { didSet { defaults.set(strategyID, forKey: "strategy") } }
    var scope: Scope { didSet { defaults.set(scope.rawValue, forKey: "scope") } }
    var useSystemProxy: Bool { didSet { defaults.set(useSystemProxy, forKey: "systemProxy") } }
    var startOnLaunch: Bool { didSet { defaults.set(startOnLaunch, forKey: "startOnLaunch") } }
    /// Closing the window leaves the app in the menu bar. Off: closing it quits.
    var keepInMenuBar: Bool { didSet { defaults.set(keepInMenuBar, forKey: "keepInMenuBar") } }
    /// The welcome screen was closed once, or the app was in use before it existed.
    var welcomeSeen: Bool { didSet { defaults.set(welcomeSeen, forKey: "welcomeSeen") } }
    /// Ask GitHub once a day whether a newer version exists.
    var checkForUpdates: Bool { didSet { defaults.set(checkForUpdates, forKey: "checkForUpdates") } }
    var verboseLog: Bool { didSet { defaults.set(verboseLog, forKey: "verboseLog") } }
    /// S-081: tpws runs as root in the helper with pf rules, and no proxy setting is used.
    var transparentMode: Bool { didSet { defaults.set(transparentMode, forKey: "transparentMode") } }
    /// Transparent mode is off only for now.
    var transparentReturn: TransparentReturn { didSet { defaults.set(transparentReturn.rawValue, forKey: "transparentReturn") } }
    /// Transparent mode also refuses QUIC (UDP 443), which tpws cannot handle.
    var blockQUIC: Bool { didSet { defaults.set(blockQUIC, forKey: "blockQUIC") } }
    /// S-104: tpws also listens on the LAN address, so other devices can use it.
    var shareOnNetwork: Bool { didSet { defaults.set(shareOnNetwork, forKey: "shareOnNetwork") } }
    /// S-100: tpws adds sites whose connections keep failing to the automatic list.
    var autoHostlist: Bool { didSet { defaults.set(autoHostlist, forKey: "autoHostlist") } }
    /// Open the watched sites now and then, and say when the strategy stops working.
    var watchStrategy: Bool { didSet { defaults.set(watchStrategy, forKey: "watchStrategy") } }
    /// Use the strategy that works without asking.
    var switchAutomatically: Bool { didSet { defaults.set(switchAutomatically, forKey: "switchAutomatically") } }
    /// The addresses to watch. Empty: the ones the person checks.
    var watchSites: String { didSet { defaults.set(watchSites, forKey: "watchSites") } }
    /// The provider the encrypted DNS profile is made for.
    var dnsProvider: DNSProvider { didSet { defaults.set(dnsProvider.rawValue, forKey: "dnsProvider") } }
    var testURL: String { didSet { defaults.set(testURL, forKey: "testURL") } }
    /// The sites Find a Strategy tries, one per line or separated by spaces or commas.
    var finderSites: String { didSet { defaults.set(finderSites, forKey: "finderSites") } }
    /// The shortcut that turns the bypass on and off in any app. None until the person records one.
    var globalShortcut: GlobalShortcut? {
        didSet { defaults.set(globalShortcut.flatMap { try? JSONEncoder().encode($0) }, forKey: "globalShortcut") }
    }

    static let defaultPort = 1088

    /// ZM_SLOT=<n>: a parallel worker's test runs get their own defaults and port.
    static var slotNumber: Int { Int(ProcessInfo.processInfo.environment["ZM_SLOT"] ?? "") ?? 0 }
    static var testSuite: String { "com.gorlev.zapretmac.test" + slotSuffix }
    static var slotSuffix: String { slotNumber == 0 ? "" : ".slot\(slotNumber)" }

    private init() {
        if Store.isOverridden {
            let suite = Self.testSuite
            #if !UPDATE_TEST
            UserDefaults().removePersistentDomain(forName: suite)
            #endif
            defaults = UserDefaults(suiteName: suite)!
        } else {
            defaults = .standard
        }
        let d = defaults
        port = (d.object(forKey: "port") as? Int) ?? (Store.isOverridden ? 19881 + Self.slotNumber * 10 : Self.defaultPort)
        strategyID = d.string(forKey: "strategy") ?? "preset:\(Preset.defaultID)"
        scope = Scope(rawValue: d.string(forKey: "scope") ?? "") ?? .allSites
        useSystemProxy = (d.object(forKey: "systemProxy") as? Bool) ?? !Store.isOverridden
        startOnLaunch = d.bool(forKey: "startOnLaunch")
        keepInMenuBar = (d.object(forKey: "keepInMenuBar") as? Bool) ?? true
        welcomeSeen = Self.welcomeSeen(in: d)
        checkForUpdates = (d.object(forKey: "checkForUpdates") as? Bool) ?? true
        verboseLog = (d.object(forKey: "verboseLog") as? Bool) ?? true
        transparentMode = d.bool(forKey: "transparentMode")
        transparentReturn = TransparentReturn(rawValue: d.string(forKey: "transparentReturn") ?? "") ?? .none
        blockQUIC = (d.object(forKey: "blockQUIC") as? Bool) ?? true
        shareOnNetwork = d.bool(forKey: "shareOnNetwork")
        autoHostlist = d.bool(forKey: "autoHostlist")
        watchStrategy = (d.object(forKey: "watchStrategy") as? Bool) ?? true
        switchAutomatically = d.bool(forKey: "switchAutomatically")
        watchSites = d.string(forKey: "watchSites") ?? ""
        dnsProvider = DNSProvider(rawValue: d.string(forKey: "dnsProvider") ?? "") ?? .cloudflare
        let testURL = d.string(forKey: "testURL") ?? "https://discord.com"
        self.testURL = testURL
        finderSites = d.string(forKey: "finderSites") ?? testURL
        globalShortcut = Self.savedShortcut(in: d)
    }

    /// Versions before the welcome screen saved no answer; their window
    /// position or choices show that the person already knows the app.
    static func welcomeSeen(in defaults: UserDefaults) -> Bool {
        if let saved = defaults.object(forKey: "welcomeSeen") as? Bool { return saved }
        let seen = ["NSWindow Frame main", "strategy", "scope", "testURL", "systemProxy", "port"]
            .contains { defaults.object(forKey: $0) != nil }
        // Saved at once: from now on this launch leaves such traces too.
        defaults.set(seen, forKey: "welcomeSeen")
        return seen
    }

    /// The shortcut as saved, read straight from the defaults.
    static func savedShortcut(in defaults: UserDefaults) -> GlobalShortcut? {
        defaults.data(forKey: "globalShortcut").flatMap { try? JSONDecoder().decode(GlobalShortcut.self, from: $0) }
    }
}
