import AppKit
import SwiftData
import SwiftUI
import ZapretMacKit

// ZapretMac
//   ZapretMac                      the app
//   APP_STORE=<file> ZapretMac     use another database (tests, experiments)
//   APP_SNAPSHOT=<dir> ZapretMac   save a PNG of every sidebar page and Settings tab in light and dark mode, then quit
//   APP_SEED=1 ZapretMac           fill an empty /tmp store with sample data and turn bypass on (tools/snap.sh)
//   ZapretMac --selftest           run the self-test on a /tmp store and quit with 0 or 1 (tools/selftest.sh)
//   APP_ACCENT=<id> ZapretMac      run with another accent from Theme.all (UI/Theme.swift)
//   APP_GRID=1 ZapretMac           draw the 8 pt grid and the layout probes over the window
//   TPWS_PATH=<file> ZapretMac     use another tpws binary
//   NETWORKSETUP_PATH=<file> ZapretMac   with APP_STORE: a pretend networksetup (tools/guard-test.sh)
//   ZapretMac --proxy-guard        started by the app itself (Engine/ProxyGuard.swift)

@main
enum Launcher {
    static func main() {
        if ProxyGuard.requested { ProxyGuard.run() } else { ZapretMacApp.main() }
    }
}

struct ZapretMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: AppModel

    init() {
        #if UPDATE_TEST
        UpdateTestHook.prepare()
        #endif
        let model = AppModel(container: Store.makeContainer())
        _model = State(initialValue: model)
        AppDelegate.model = model
    }

    var body: some Scene {
        Window("ZapretMac", id: "main") {
            ContentView()
                .environment(model)
                .themed()
                .overlay { if GridOverlay.enabled { GridOverlay() } }
                .frame(minWidth: 780, minHeight: 560)
        }
        .modelContainer(model.container)
        .defaultSize(width: 1040, height: 720)
        .windowToolbarStyle(.unified)
        // The app opens in the menu bar only, except on the first launch (the
        // welcome screen) and in snapshot, seed, and self-test runs.
        .defaultLaunchBehavior(AppDelegate.isAutomated || model.showWelcome ? .presented : .suppressed)
        .restorationBehavior(.disabled)
        .commands {
            SidebarCommands()
            ToolbarCommands()
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { model.checkForUpdates() }
                    .keyboardShortcut("u", modifiers: [.command, .shift])
                    .disabled(model.updates.isChecking)
            }
            CommandGroup(replacing: .newItem) {
                Button("New Strategy…") { model.newStrategy() }
                    .keyboardShortcut("n")
                    .disabled(model.hasSheet)
                Button("New Strategy from Clipboard") { model.newStrategyFromClipboard() }
                    .keyboardShortcut("v", modifiers: [.command, .option])
                    .disabled(model.hasSheet)
                Button("Add Sites…") { model.requestAddSites() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Add Subscription…") { model.requestAddSubscription() }
                    .keyboardShortcut("n", modifiers: [.command, .option])
                    .disabled(model.hasSheet)
                Button("Update All Subscriptions") { model.updateAllSubscriptions() }
                    .keyboardShortcut("u", modifiers: [.command, .option])
            }
            CommandGroup(replacing: .importExport) {
                Button("Export Backup…") { model.exportBackup() }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(model.hasSheet)
                Button("Import Backup…") { model.importBackup() }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
                    .disabled(model.hasSheet)
            }
            CommandMenu("Bypass") {
                Button(model.engine.isOn ? String(localized: "Turn Off") : String(localized: "Turn On")) { model.toggle() }
                    .keyboardShortcut("b")
                Button("Check Site") { model.runCheck() }
                    .keyboardShortcut("t")
                Button("Find a Strategy…") { model.openFinder() }
                    .keyboardShortcut("t", modifiers: [.command, .shift])
                    .disabled(model.hasSheet)
                Button("Check Strategy Now") {
                    AppDelegate.openMainWindow?()
                    model.sidebar = .overview
                    model.strategyWatch.checkNow()
                }
                .keyboardShortcut("k", modifiers: [.command, .shift])
                .disabled(!model.strategyWatch.canCheckNow)
                Divider()
                Toggle("Use as System Proxy", isOn: Binding(
                    get: { model.prefs.useSystemProxy && !model.transparentHasNoEffect },
                    set: { on in
                        if model.prefs.transparentMode { model.useSystemProxyInstead(); return }
                        model.prefs.useSystemProxy = on
                        model.systemProxyChanged()
                    }))
                    .disabled(model.prefs.transparentMode && !model.transparentHasNoEffect)
                Toggle("Add Blocked Sites Automatically", isOn: Binding(
                    get: { model.prefs.autoHostlist },
                    set: { model.setAutoHostlist($0) }))
                    .keyboardShortcut("a", modifiers: [.command, .option])
                    .disabled(!model.autoHostlistAvailable)
                Button("Clear Automatically Added Sites") { model.clearAutoSites() }
                    .disabled(model.autoSites.isEmpty)
                Divider()
                NetworksButton(model: model)
                    .keyboardShortcut("k", modifiers: [.command, .option])
                EncryptedDNSButton(model: model)
                    .keyboardShortcut("e", modifiers: [.command, .option])
                Button("Copy tpws Command") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.command.commandLine(binary: Engine.binaryURL.path), forType: .string)
                }
            }
            CommandGroup(before: .help) {
                Button("Welcome to ZapretMac") {
                    AppDelegate.openMainWindow?()
                    model.showWelcome = true
                }
                .keyboardShortcut("1", modifiers: [.command, .shift])
                .disabled(model.hasSheet)
                Button("Problem Report…") { model.openReport() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(model.hasSheet)
            }
            CommandGroup(after: .sidebar) {
                ForEach(SidebarItem.allCases) { page in
                    Button(page.title) { model.sidebar = page }
                        .keyboardShortcut(KeyEquivalent(page.shortcut))
                }
                Divider()
            }
        }

        MenuBarExtra {
            // The panel lists your own strategies, so it needs the database too.
            MenuBarContent()
                .environment(model)
                .modelContainer(model.container)
        } label: {
            MenuBarIcon(model: model)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(model)
                .themed()
        }
        .windowResizability(.contentSize)
    }
}

/// The menu bar item. It exists as long as the app runs, so it also gives the
/// app delegate a way to open the window.
private struct MenuBarIcon: View {
    var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: model.engine.menuBarSymbol)
            .accessibilityLabel(Text(verbatim: "ZapretMac, \(model.engine.state.title)"))
            .onAppear { AppDelegate.openMainWindow = { openWindow(id: "main") } }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    static var model: AppModel?
    static var openMainWindow: (() -> Void)?
    private static let quit = QuitFlow()
    /// When the launch work below was done. Shortcuts actions wait for it.
    static var launchedAt: Date?
    static var isLaunched: Bool { launchedAt != nil }

    /// Snapshot, seed, and self-test runs.
    static var isAutomated: Bool {
        let env = ProcessInfo.processInfo.environment
        return SelfTest.requested || env["APP_SNAPSHOT"] != nil || env["APP_SEED"] != nil
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let model = Self.model else { return }
        if Self.isAutomated {
            // Started from a terminal, the process is not a foreground app yet.
            NSApp.setActivationPolicy(.regular)
            NSApp.activate()
        } else {
            MenuBarMode.start(prefs: model.prefs)
            if model.showWelcome { MenuBarMode.windowOpened() }
        }
        // The self-test needs no window, so it runs even when macOS does not
        // open one (a locked screen, restored state with no windows).
        SelfTest.runIfRequested(model: model)
        #if UPDATE_TEST
        UpdateTestHook.run(model: model)
        #endif
        model.recoverFromCrash()
        // Test runs never register the person's shortcut (their prefs are a test suite anyway).
        if !Store.isOverridden { model.registerGlobalShortcut() }
        model.startSubscriptionSchedule()
        model.updates.startSchedule { model.prefs.checkForUpdates }
        model.startHelperWatch()
        model.strategyWatch.start()
        Task {
            // S-082: no ZapretMac pf rules stay from a force-quit, and Transparent
            // mode falls back to SOCKS when the helper is gone. Then turn on.
            await model.cleanUpHelperAtLaunch()
            model.checkHelper()
            await model.turnOnAtLaunch()
            Self.launchedAt = .now
        }
    }

    /// Opening the app again, from Finder or Spotlight, shows its window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard !hasVisibleWindows, let open = Self.openMainWindow else { return true }
        open()
        MenuBarMode.windowOpened()
        return false
    }

    /// The menu bar item keeps the app, and the bypass, running. With
    /// `keepInMenuBar` off, closing the main window quits (MenuBarMode).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// The proxy goes back before the app ends. macOS can want a password for
    /// that, and then the app stays open until the person has answered.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model = Self.model else { return .terminateNow }
        let event = NSAppleEventManager.shared().currentAppleEvent
        return Self.quit.mayQuit(model, sessionEnds: QuitFlow.sessionEnds(event)) ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        GlobalHotKey.shared.unregister()
        Self.model?.strategyWatch.stop()
        Self.model?.endProxyGuard()
        // In Transparent mode this waits (at most a few seconds) for the helper
        // to remove the pf rules and stop tpws before the app exits.
        Self.model?.engine.stop()
        // The self-test's result becomes the exit code, after a normal quit.
        if SelfTest.requested { exit(SelfTest.exitCode) }
    }
}

/// Where the data lives: ~/Library/Application Support/ZapretMac/
enum Store {
    /// True when APP_STORE points somewhere else (tests, snapshots, seed data).
    static var isOverridden: Bool {
        !(ProcessInfo.processInfo.environment["APP_STORE"] ?? "").isEmpty
    }

    static var url: URL {
        if let path = ProcessInfo.processInfo.environment["APP_STORE"], !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        return directory.appending(path: "ZapretMac.store")
    }

    /// The folder for the store and the hostlist files tpws reads.
    static var directory: URL {
        if let path = ProcessInfo.processInfo.environment["APP_STORE"], !path.isEmpty {
            let dir = URL(fileURLWithPath: path + "-files", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir
        }
        let dir = URL.applicationSupportDirectory.appending(path: "ZapretMac", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var hostlistURL: URL { directory.appending(path: "hostlist.txt") }
    static var excludeURL: URL { directory.appending(path: "hostlist-exclude.txt") }
    /// IP addresses and ranges for tpws `--ipset` and `--ipset-exclude` (S-103).
    static var ipsetURL: URL { directory.appending(path: "ipset.txt") }
    static var ipsetExcludeURL: URL { directory.appending(path: "ipset-exclude.txt") }
    /// S-100: sites tpws added by itself (`--hostlist-auto`), written by tpws.
    static var autoHostlistURL: URL { directory.appending(path: "hostlist-auto.txt") }
    /// The same in Transparent mode, in the helper's file; the app only reads it.
    static var helperAutoURL: URL {
        isOverridden ? directory.appending(path: "helper-auto.txt")
            : URL(fileURLWithPath: HelperInfo.autoListPath(service: HelperClient.serviceName))
    }
    static var pidURL: URL { directory.appending(path: "tpws.pid") }
    /// The cleaned domains of one subscribed list, one per line.
    static func subscriptionURL(_ id: UUID) -> URL {
        let dir = directory.appending(path: "subscriptions", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: "\(id.uuidString).txt")
    }

    static func makeContainer() -> ModelContainer {
        do {
            return try ModelContainer(for: DomainEntry.self, CustomStrategy.self, ListSubscription.self,
                                      configurations: ModelConfiguration(url: url))
        } catch {
            fatalError("Could not open the database at \(url.path): \(error)")
        }
    }
}
