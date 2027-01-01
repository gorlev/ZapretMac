import AppKit
import IOKit.pwr_mgt
import SwiftUI
import ZapretMacKit

/// Screenshot mode for automated checks.
///   APP_STORE=/tmp/test.store APP_SNAPSHOT=/tmp/shots ~/Applications/ZapretMac.app/Contents/MacOS/ZapretMac
/// writes <page>-light.png and <page>-dark.png for every sidebar page, and
/// settings-<tab>-light.png and settings-<tab>-dark.png for every Settings tab, then quits.
/// Each PNG gets a <page>-<mode>-layout.json with the grid probes (tools/check-layout.swift).
/// APP_SNAPSHOT_PAGES=all,starred limits the pages. Add "settings" to include Settings.
/// Add APP_ACCENT=<id> to see the pages in another accent.
enum Snapshot {
    /// The page and picture the welcome screen opens with. Set only in a snapshot run.
    private(set) static var welcome: WelcomeSheet.Sample?

    static func runIfRequested(model: AppModel, openSettings: OpenSettingsAction) {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["APP_SNAPSHOT"], !dir.isEmpty else { return }
        // Snapshots never run against the real database.
        guard Store.isOverridden else {
            print("SNAPSHOT refused: set APP_STORE to a file in /tmp")
            NSApp.terminate(nil)
            return
        }
        let only = env["APP_SNAPSHOT_PAGES"].map { Set($0.split(separator: ",").map(String.init)) }
        Task {
            // A sleeping display gives screencapture nothing. Declaring user
            // activity wakes it; the assertion keeps it on until the run quits.
            var activity: IOPMAssertionID = 0
            IOPMAssertionDeclareUserActivity("Snapshots" as CFString, kIOPMUserActiveLocal, &activity)
            var awake: IOPMAssertionID = 0
            IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                        IOPMAssertionLevel(kIOPMAssertionLevelOn), "Snapshots" as CFString, &awake)
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? await Task.sleep(for: .seconds(1.5))
            // A sample newer version, so Overview and the menu bar panel show
            // its link: add "update" to the pages.
            if only?.contains("update") == true, let url = UpdateCheck.pageURL(tag: "v9.9.0") {
                model.updates.available = UpdateRelease(version: "9.9.0", url: url)
            }
            // "installer": the notice as the download shows it, with its button.
            if only?.contains("installer") == true { model.updates.installer.shownMethod = .inApp }
            for mode in ["light", "dark"] {
                NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                for page in SidebarItem.allCases where only?.contains(page.rawValue) ?? true {
                    model.sidebar = page
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/\(page.rawValue)-\(mode).png")
                }
            }
            // The question Import Backup asks (shown, never applied), and the
            // Backup section of Settings > General. "backup" takes only these.
            if only == nil || only?.contains("extras") == true || only?.contains("backup") == true {
                let main = NSApp.windows.first { $0.canBecomeMain && !$0.isSheet }
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    if let main {
                        // Kept until the capture: a released alert draws an empty window.
                        let alert = model.importQuestion(for: model.makeBackup().backup)
                        alert.beginSheetModal(for: main) { _ in }
                        try? await Task.sleep(for: .seconds(1))
                        // screencapture gets a blank page for an alert: draw its views instead.
                        draw(alert.window.contentView, to: "\(dir)/backup-import-\(mode).png")
                        withExtendedLifetime(alert) { main.endSheet(alert.window) }
                        try? await Task.sleep(for: .seconds(0.6))
                    }
                }
                model.settingsTab = .general
                openSettings()
                try? await Task.sleep(for: .seconds(1))
                let settings = NSApp.windows.first { $0.isVisible && $0 !== main && !$0.isSheet && $0.frame.width > 300 }
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    scrollToEnd(settings?.contentView)
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/backup-settings-\(mode).png", window: settings)
                }
                settings?.close()
            }
            // The global shortcut's HUD (S-073), on and off. "hud" takes only this.
            if only == nil || only?.contains("extras") == true || only?.contains("hud") == true {
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    for state in [Engine.State.running, .stopped] {
                        BypassHUD.shared.show(state: state)
                        try? await Task.sleep(for: .seconds(0.5))
                        capture(to: "\(dir)/hud-\(state == .running ? "on" : "off")-\(mode).png", window: BypassHUD.shared.window)
                    }
                }
                BypassHUD.shared.hide()
            }
            // The welcome screen: the animation held at one moment, the still picture
            // for Reduce Motion, Increase Contrast, and the steps, done and not. "welcome" takes only this.
            if only == nil || only?.contains("extras") == true || only?.contains("welcome") == true {
                let main = NSApp.windows.first { $0.canBecomeMain && !$0.isSheet }
                for _ in 0..<100 where model.isChecking { try? await Task.sleep(for: .milliseconds(100)) }
                let saved = (check: model.check, url: model.checkedURL, diagnosis: model.checkDiagnosis,
                             transparent: model.checkTransparent)
                for state in ["intro", "still", "contrast", "done", "dns", "start"] {
                    if state == "dns" {
                        // A site that stays blocked because of the provider's DNS answers.
                        let failed = SiteCheck.Outcome.failed("Timed out")
                        model.checkedURL = SiteCheck.url(from: model.prefs.testURL)
                        model.check = SiteCheck.Result(direct: failed, throughZapret: failed)
                        model.checkDiagnosis = .dns
                        model.checkTransparent = false
                    }
                    if state == "start" {
                        (model.check, model.checkedURL, model.checkDiagnosis, model.checkTransparent)
                            = (saved.check, saved.url, saved.diagnosis, saved.transparent)
                        model.turnOff()
                    }
                    welcome = .init(page: ["done", "dns", "start"].contains(state) ? .steps : .intro,
                                    isStill: state == "still", isHighContrast: state == "contrast")
                    model.showWelcome = true
                    try? await Task.sleep(for: .seconds(0.8))
                    for mode in ["light", "dark"] {
                        NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                        // Active before the capture, so the first one has its colors too.
                        NSApp.activate()
                        try? await Task.sleep(for: .seconds(0.6))
                        capture(to: "\(dir)/welcome-\(state)-\(mode).png", window: main?.attachedSheet)
                    }
                    model.showWelcome = false
                    try? await Task.sleep(for: .seconds(0.6))
                }
                model.turnOn()
                try? await Task.sleep(for: .seconds(1))
            }
            // The menu bar panel, on and off, in a window like the panel's.
            // "menubar" takes only this.
            if only == nil || only?.contains("extras") == true || only?.contains("menubar") == true {
                let panel = NSWindow(contentRect: NSRect(x: 200, y: 200, width: MenuBarContent.width, height: 480),
                                     styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
                panel.titlebarAppearsTransparent = true
                panel.titleVisibility = .hidden
                for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                    panel.standardWindowButton(button)?.isHidden = true
                }
                let blur = NSVisualEffectView()
                blur.material = .popover
                blur.state = .active
                let host = NSHostingView(rootView: MenuBarContent().environment(model).modelContainer(model.container).ignoresSafeArea())
                host.translatesAutoresizingMaskIntoConstraints = false
                blur.addSubview(host)
                NSLayoutConstraint.activate([host.topAnchor.constraint(equalTo: blur.topAnchor),
                                             host.bottomAnchor.constraint(equalTo: blur.bottomAnchor),
                                             host.leadingAnchor.constraint(equalTo: blur.leadingAnchor),
                                             host.trailingAnchor.constraint(equalTo: blur.trailingAnchor)])
                panel.contentView = blur
                panel.setContentSize(host.fittingSize)
                let wasOn = model.engine.isOn
                for state in ["on", "off"] {
                    if state == "off" { model.turnOff() } else if !model.engine.isOn { model.turnOn() }
                    for _ in 0..<50 where model.engine.isOn != (state == "on") || model.engine.state == .starting {
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                    for mode in ["light", "dark"] {
                        NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                        try? await Task.sleep(for: .seconds(0.6))
                        host.layoutSubtreeIfNeeded()
                        panel.setContentSize(NSSize(width: MenuBarContent.width, height: host.intrinsicContentSize.height > 0 ? host.intrinsicContentSize.height : host.fittingSize.height))
                        capture(to: "\(dir)/menubar-\(state)-\(mode).png", window: panel)
                    }
                }
                panel.orderOut(nil)
                if wasOn {
                    model.turnOn()
                    for _ in 0..<50 where model.engine.state != .running { try? await Task.sleep(for: .milliseconds(100)) }
                }
            }
            // Extras. The Add Subscription sheet also runs alone with
            // APP_SNAPSHOT_PAGES=domains,subscription (the rest scans for minutes).
            if only == nil || only?.contains("extras") == true || only?.contains("subscription") == true {
                let main = NSApp.windows.first { $0.canBecomeMain && !$0.isSheet }
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    model.requestAddSubscription(excluded: false)
                    try? await Task.sleep(for: .seconds(1))
                    capture(to: "\(dir)/subscription-\(mode).png", window: main?.attachedSheet)
                    model.showAddSubscription = false
                    try? await Task.sleep(for: .seconds(0.6))
                }
            }
            // S-103 S-106: the Add Subscription sheet with an IP list suggestion
            // chosen (the plain sheet above shows the suggestions). Sites with its
            // IP Addresses section is domains-<mode>.png (the seed has ranges).
            // Runs alone with APP_SNAPSHOT_PAGES=domains,suggestions.
            if only == nil || only?.contains("extras") == true || only?.contains("suggestions") == true {
                let main = NSApp.windows.first { $0.canBecomeMain && !$0.isSheet }
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    model.addSubscriptionSuggestion = SuggestedLists.list(kind: .addresses).first
                    model.requestAddSubscription(excluded: false)
                    try? await Task.sleep(for: .seconds(1))
                    capture(to: "\(dir)/subscription-suggested-\(mode).png", window: main?.attachedSheet)
                    model.showAddSubscription = false
                    try? await Task.sleep(for: .seconds(0.6))
                }
            }
            // Settings > Networks in every state, its sheet, and the line on Overview
            // and in the panel.
            // The networks are made up. "networks" takes only this.
            if only == nil || only?.contains("extras") == true || only?.contains("networks") == true {
                await networks(model: model, dir: dir, openSettings: openSettings)
            }
            // The strategy editor sheet and Find a Strategy.
            if only == nil || only?.contains("extras") == true {
                let main = NSApp.windows.first { $0.canBecomeMain && !$0.isSheet }
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    model.sidebar = .strategies
                    model.newStrategy(from: StrategyOptions(commandLine: "--split-pos=1,midsld --oob --disorder"),
                                      name: "My Provider")
                    try? await Task.sleep(for: .seconds(1))
                    capture(to: "\(dir)/editor-\(mode).png", window: main?.attachedSheet)
                    model.draft = nil
                    try? await Task.sleep(for: .seconds(0.6))
                }
                // Find a Strategy with real results for two sites.
                model.prefs.finderSites = "example.com wikipedia.org"
                model.openFinder()
                model.startFinder(urls: SiteCheck.urls(from: model.prefs.finderSites))
                for _ in 0..<600 where model.finder.isRunning { try? await Task.sleep(for: .milliseconds(100)) }
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/finder-\(mode).png", window: main?.attachedSheet)
                }
                // The same sheet after a thorough scan (blockcheck's matrix).
                if let url = URL(string: "https://example.com") {
                    model.prefs.finderSites = "https://example.com"
                    model.startFinder(url: url, depth: .thorough)
                    for _ in 0..<900 where model.finder.isRunning { try? await Task.sleep(for: .milliseconds(100)) }
                }
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/finder-thorough-\(mode).png", window: main?.attachedSheet)
                }
                model.finderDepth = .quick
                model.showFinder = false
                try? await Task.sleep(for: .seconds(0.6))
            }
            // S-107: the strategy editor's Advanced section with the remaining
            // tpws options set. "editor-advanced" takes only this.
            if only == nil || only?.contains("extras") == true || only?.contains("editor-advanced") == true {
                let main = NSApp.windows.first { $0.canBecomeMain && !$0.isSheet }
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    model.sidebar = .strategies
                    model.newStrategy(from: StrategyOptions(commandLine: "--split-pos=1,midsld --disorder=tls --oob=http"
                                                            + " --oob-data=0x01 --filter-l7=http,tls --tamper-start=n1 --tamper-cutoff=n3"),
                                      name: "My Provider")
                    try? await Task.sleep(for: .seconds(1))
                    if let sheet = main?.attachedSheet { scrollToEnd(sheet.contentView) }
                    try? await Task.sleep(for: .seconds(0.5))
                    capture(to: "\(dir)/editor-advanced-\(mode).png", window: main?.attachedSheet)
                    model.draft = nil
                    try? await Task.sleep(for: .seconds(0.6))
                }
            }
            // S-101 S-102: Find a Strategy with a verdict line (a fake system
            // resolver gives the DNS verdict) and a thorough scan's TLS columns,
            // stopped after a few rows. Runs alone with APP_SNAPSHOT_PAGES=verdict.
            if only == nil || only?.contains("verdict") == true, let url = URL(string: "https://example.com") {
                let main = NSApp.windows.first { $0.canBecomeMain && !$0.isSheet }
                model.prefs.finderSites = "https://example.com"
                model.finder.resolver = { _ in ["195.208.4.1"] }
                model.openFinder()
                model.finderDepth = .thorough
                model.startFinder(url: url, depth: .thorough)
                for _ in 0..<900 where model.finder.finishedCount < 6 && model.finder.isRunning {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                model.finder.stop()
                // One row that works only with TLS 1.3, to show its note.
                if let i = model.finder.trials.firstIndex(where: \.works) {
                    model.finder.pretendTLS12FailedForSnapshot(at: i)
                }
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/finder-verdict-\(mode).png", window: main?.attachedSheet)
                }
                model.finder.resolver = BlockCheck.systemResolver
                model.finderDepth = .quick
                model.showFinder = false
                try? await Task.sleep(for: .seconds(0.6))
            }
            // Overview before any site check, with the bypass on and off.
            if only == nil || only?.contains("overview") == true {
                for _ in 0..<100 where model.isChecking || model.isDiagnosingCheck { try? await Task.sleep(for: .milliseconds(100)) }
                let check = model.check
                model.check = nil
                model.sidebar = .overview
                for state in ["off", "idle"] {
                    if state == "off" { model.turnOff() } else { model.turnOn() }
                    for _ in 0..<50 where model.engine.state != (state == "off" ? .stopped : .running) {
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                    for mode in ["light", "dark"] {
                        NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                        try? await Task.sleep(for: .seconds(0.8))
                        capture(to: "\(dir)/overview-\(state)-\(mode).png")
                    }
                }
                model.check = check
            }
            // S-072: the System proxy caption in PAC mode (My list). Only the
            // preference is shown on; nothing applies the system proxy here.
            if only == nil || only?.contains("overview") == true {
                let scope = model.prefs.scope
                model.prefs.scope = .listOnly
                model.prefs.useSystemProxy = true
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    model.sidebar = .overview
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/overview-pac-\(mode).png")
                }
                model.prefs.useSystemProxy = false
                model.prefs.scope = scope
            }
            // S-104: Settings > General with sharing on (address and QR code).
            // Only the preference is set; tpws is not started. "share" runs it alone.
            if only == nil || only?.contains("share") == true {
                let main = NSApp.windows.first { $0.canBecomeMain && !$0.isSheet }
                let sharing = model.prefs.shareOnNetwork
                model.prefs.shareOnNetwork = true
                model.shareMonitor.refresh()
                model.settingsTab = .general
                openSettings()
                try? await Task.sleep(for: .seconds(1))
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    try? await Task.sleep(for: .seconds(0.8))
                    let settings = NSApp.windows.first { $0.isVisible && $0 !== main && !$0.isSheet && $0.frame.width > 300 }
                    capture(to: "\(dir)/settings-share-\(mode).png", window: settings)
                }
                model.prefs.shareOnNetwork = sharing
                NSApp.windows.first { $0.isVisible && $0 !== main && !$0.isSheet && $0.frame.width > 300 }?.close()
            }
            // S-100: Sites with a few automatically added sites, seeded into the
            // test store's automatic file. "autohostlist" runs this alone.
            if only == nil || only?.contains("domains") == true || only?.contains("autohostlist") == true {
                let scope = model.prefs.scope
                let autoText = (try? String(contentsOf: Store.autoHostlistURL, encoding: .utf8)) ?? ""
                try? "rutracker.org\nnnmclub.to\ninstagram.com\nlinkedin.com\n"
                    .write(to: Store.autoHostlistURL, atomically: true, encoding: .utf8)
                model.prefs.scope = .listOnly
                model.prefs.autoHostlist = true
                model.reloadAutoSites()
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    model.sidebar = .domains
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/domains-auto-\(mode).png")
                }
                try? autoText.write(to: Store.autoHostlistURL, atomically: true, encoding: .utf8)
                model.prefs.autoHostlist = false
                model.prefs.scope = scope
                model.reloadAutoSites()
            }
            // S-081: a fake helper shows as ready (nothing is installed or run as
            // root); Overview in Transparent mode, and Settings > Advanced with it on.
            if only == nil || only?.contains("overview") == true || only?.contains("settings") == true {
                HelperClient.shared.useFake(FakeHelperClient(), state: .ready)
                model.setTransparentMode(true)
                if !model.engine.isOn { model.turnOn() }
                for _ in 0..<50 where model.engine.state != .running { try? await Task.sleep(for: .milliseconds(100)) }
            }
            if only == nil || only?.contains("overview") == true {
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    model.sidebar = .overview
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/overview-transparent-\(mode).png")
                }
                // Another app takes the web traffic first.
                model.transparentProbe = { .missed }
                await model.checkTransparentTraffic(at: .now.addingTimeInterval(1 * 3600))
                await model.checkTransparentTraffic(at: .now.addingTimeInterval(2 * 3600))
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/overview-transparent-no-effect-\(mode).png")
                }
                model.transparentProbe = { .reached }
                await model.checkTransparentTraffic(at: .now.addingTimeInterval(3 * 3600))
            }
            if only == nil || only?.contains("settings") == true {
                let main = NSApp.windows.first { $0.canBecomeMain && !$0.isSheet }
                // A sample shortcut in the test suite, shown but never registered.
                if model.prefs.globalShortcut == nil {
                    model.prefs.globalShortcut = GlobalShortcut(keyCode: 11, modifiers: [.control, .option])
                }
                openSettings()
                try? await Task.sleep(for: .seconds(1))
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    for tab in SettingsTab.allCases {
                        model.settingsTab = tab
                        try? await Task.sleep(for: .seconds(0.8))
                        let settings = NSApp.windows.first { $0.isVisible && $0 !== main && !$0.isSheet && $0.frame.width > 300 }
                        capture(to: "\(dir)/settings-\(tab.rawValue)-\(mode).png", window: settings)
                    }
                }
            }
            // Settings > Advanced with a helper from before QUIC blocking.
            if only == nil || only?.contains("settings") == true {
                let main = NSApp.windows.first { $0.canBecomeMain && !$0.isSheet }
                HelperClient.shared.useFake(FakeHelperClient(protocolVersion: 1), state: .ready)
                await HelperClient.shared.checkVersion()
                model.settingsTab = .advanced
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    try? await Task.sleep(for: .seconds(0.8))
                    let settings = NSApp.windows.first { $0.isVisible && $0 !== main && !$0.isSheet && $0.frame.width > 300 }
                    capture(to: "\(dir)/settings-advanced-old-helper-\(mode).png", window: settings)
                }
            }
            // Settings > Advanced in a downloaded copy: the helper needs a password.
            if only == nil || only?.contains("settings") == true {
                let main = NSApp.windows.first { $0.canBecomeMain && !$0.isSheet }
                model.settingsTab = .advanced
                for (name, state) in [("password", HelperClient.State.notInstalled), ("outdated", .outdated)] {
                    HelperClient.shared.useFake(FakeHelperClient(), state: state, showsPassword: true)
                    model.checkHelper()
                    for mode in ["light", "dark"] {
                        NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                        try? await Task.sleep(for: .seconds(0.8))
                        let settings = NSApp.windows.first { $0.isVisible && $0 !== main && !$0.isSheet && $0.frame.width > 300 }
                        capture(to: "\(dir)/settings-advanced-\(name)-\(mode).png", window: settings)
                    }
                }
            }
            // Encrypted DNS: Overview with a DNS block and its button, then the
            // setup steps on the Settings window. "encrypteddns" takes only this.
            if only == nil || only?.contains("encrypteddns") == true {
                let main = NSApp.windows.first { $0.canBecomeMain && !$0.isSheet }
                for _ in 0..<100 where model.isChecking || model.isDiagnosingCheck { try? await Task.sleep(for: .milliseconds(100)) }
                let diagnosis = model.checkDiagnosis
                model.checkDiagnosis = .dns
                model.sidebar = .overview
                try? await Task.sleep(for: .seconds(0.8))
                // The check card is below the fold.
                scrollToEnd(main?.contentView)
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/overview-dns-\(mode).png", window: main)
                }
                model.checkDiagnosis = diagnosis
                model.settingsTab = .advanced
                openSettings()
                try? await Task.sleep(for: .seconds(1))
                let settings = NSApp.windows.first { $0.isVisible && $0 !== main && !$0.isSheet && $0.frame.width > 300 }
                model.showDNSSetup = true
                try? await Task.sleep(for: .seconds(1))
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/encrypteddns-\(mode).png", window: settings?.attachedSheet)
                }
                model.showDNSSetup = false
                try? await Task.sleep(for: .seconds(0.6))
            }
            // Transparent mode off after an update, a blocked site in it, and Find a
            // Strategy pausing it. "transparent" takes only this.
            if only == nil || only?.contains("transparent") == true {
                await transparentReturn(model: model, dir: dir)
            }
            // The strategy watch: its banner on Overview, its row in the menu bar
            // panel, and Settings > General. "strategywatch" takes only this.
            if only == nil || only?.contains("strategywatch") == true {
                await strategyWatch(model: model, dir: dir, openSettings: openSettings)
            }
            // The Problem Report sheet, and its button in Settings > About. "report" takes only this.
            if only == nil || only?.contains("extras") == true || only?.contains("report") == true {
                let main = NSApp.windows.first { $0.canBecomeMain && !$0.isSheet }
                for _ in 0..<100 where model.isChecking || model.isDiagnosingCheck { try? await Task.sleep(for: .milliseconds(100)) }
                model.openReport()
                try? await Task.sleep(for: .seconds(1.5))
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/report-\(mode).png", window: main?.attachedSheet)
                }
                try? await ProblemReport.current(model).makeText()
                    .write(toFile: "\(dir)/report.txt", atomically: true, encoding: .utf8)
                model.showReport = false
                try? await Task.sleep(for: .seconds(0.6))
                model.settingsTab = .about
                openSettings()
                try? await Task.sleep(for: .seconds(1))
                let settings = NSApp.windows.first { $0.isVisible && $0 !== main && !$0.isSheet && $0.frame.width > 300 }
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/report-settings-\(mode).png", window: settings)
                }
                settings?.close()
            }
            print("SNAPSHOT done \(dir)")
            // An open sheet refuses terminate, and the run would wait forever.
            for window in NSApp.windows { if let sheet = window.attachedSheet { window.endSheet(sheet) } }
            NSApp.terminate(nil)
        }
    }

    private static func networks(model: AppModel, dir: String, openSettings: OpenSettingsAction) async {
        guard let wifi = model.networks.source as? FakeWiFiName else { return }
        let main = NSApp.windows.first { $0.canBecomeMain && !$0.isSheet }
        func both(_ name: String, _ window: () -> NSWindow?) async {
            for mode in ["light", "dark"] {
                NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                try? await Task.sleep(for: .seconds(0.8))
                capture(to: "\(dir)/networks-\(name)-\(mode).png", window: window())
            }
        }
        func sheet(_ name: String, in window: NSWindow?) async {
            try? await Task.sleep(for: .seconds(1))
            await both(name) { window?.attachedSheet }
            model.networks.draft = nil
            try? await Task.sleep(for: .seconds(0.6))
        }
        let strategy = model.prefs.strategyID
        model.settingsTab = .networks
        openSettings()
        try? await Task.sleep(for: .seconds(1))
        let settings = NSApp.windows.first { $0.isVisible && $0 !== main && !$0.isSheet && $0.frame.width > 300 }
        await both("not-asked") { settings }
        for (access, name) in [(WiFiNameAccess.denied, "denied"), (.servicesOff, "services-off"), (.allowed, "allowed")] {
            wifi.set(access)
            await both(name) { settings }
        }
        await model.addCurrentNetwork()
        await sheet("add", in: settings)
        model.save(NetworkWatch.Draft(name: "Home", strategy: model.customStrategies().first?.selectionID, bypass: .on, ssid: "Home"))
        model.save(NetworkWatch.Draft(name: "Office", bypass: .off, ssid: "Office 5G"))
        await both("saved") { settings }
        if let office = model.networks.saved.last { model.edit(office) }
        await sheet("edit", in: settings)
        settings?.close()
        model.sidebar = .overview
        await both("overview") { main }
        let host = NSHostingView(rootView: MenuBarContent().environment(model).modelContainer(model.container))
        let panel = NSWindow(contentRect: NSRect(x: 200, y: 200, width: MenuBarContent.width, height: 480), styleMask: [.titled], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        await both("panel") { panel }
        panel.close()
        openSettings()
        try? await Task.sleep(for: .seconds(1))
        for (reading, name) in [(NetworkReading.wifi("Cafe"), "other"), (.wired, "wired"), (.unnamedWiFi, "unnamed"), (.offline, "offline")] {
            model.networks.stopLooking()
            model.networkRead(reading, isLast: true)
            await both(name) { settings }
        }
        wifi.set(.notAsked)
        await both("allow-again") { settings }
        settings?.close()
        for network in model.networks.saved { model.removeNetwork(network.id) }
        model.choose(strategy: strategy)
    }

    private static func draw(_ view: NSView?, to path: String) {
        guard let view, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return }
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            NSColor.windowBackgroundColor.setFill()
            view.bounds.fill()
            view.displayIgnoringOpacity(view.bounds, in: context)
            NSGraphicsContext.restoreGraphicsState()
        }
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: path))
            print("SNAPSHOT \(path) (drawn)")
        }
    }

    private static func transparentReturn(model: AppModel, dir: String) async {
        let main = NSApp.windows.first { $0.canBecomeMain && !$0.isSheet }
        for _ in 0..<100 where model.isChecking || model.isDiagnosingCheck { try? await Task.sleep(for: .milliseconds(100)) }
        func running() async {
            for _ in 0..<80 where model.engine.state != .running { try? await Task.sleep(for: .milliseconds(100)) }
        }
        func shoot(_ name: String, _ window: () -> NSWindow?) async {
            for mode in ["light", "dark"] {
                NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                try? await Task.sleep(for: .seconds(0.8))
                capture(to: "\(dir)/\(name)-\(mode).png", window: window())
            }
        }
        let helper = HelperClient.shared
        helper.useFake(FakeHelperClient(), state: .ready, showsPassword: true)
        model.sidebar = .overview
        model.setTransparentMode(true)
        if !model.engine.isOn { model.turnOn() }
        await running()

        // A blocked site, with changed DNS answers.
        let old = (model.check, model.checkDiagnosis, model.checkTransparent)
        model.check = .init(direct: .failed("Timed out"), throughZapret: nil)
        model.checkTransparent = true
        model.checkDiagnosis = .dns
        try? await Task.sleep(for: .seconds(0.5))
        scrollToEnd(main?.contentView)
        await shoot("transparent-blocked") { main }
        (model.check, model.checkDiagnosis, model.checkTransparent) = old

        model.openFinder()
        try? await Task.sleep(for: .seconds(1))
        await shoot("transparent-finder") { main?.attachedSheet }
        model.showFinder = false
        try? await Task.sleep(for: .seconds(0.6))

        let panel = NSWindow(contentRect: NSRect(x: 200, y: 200, width: MenuBarContent.width, height: 560),
                             styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(button)?.isHidden = true
        }
        let host = NSHostingView(rootView: MenuBarContent().environment(model).modelContainer(model.container).ignoresSafeArea())
        panel.contentView = host
        for (name, state) in [("outdated", HelperClient.State.outdated), ("removed", .notInstalled)] {
            helper.setTestState(.ready)
            model.setTransparentMode(true)
            await running()
            helper.setTestState(state)
            model.checkHelper()
            await running()
            await shoot("transparent-off-\(name)") { main }
            panel.setContentSize(host.fittingSize)
            await shoot("transparent-off-panel-\(name)") { panel }
        }
        panel.orderOut(nil)
        model.setTransparentMode(false)
    }

    private static func strategyWatch(model: AppModel, dir: String, openSettings: OpenSettingsAction) async {
        let main = NSApp.windows.first { $0.canBecomeMain && !$0.isSheet }
        for _ in 0..<100 where model.isChecking || model.isDiagnosingCheck { try? await Task.sleep(for: .milliseconds(100)) }
        model.setTransparentMode(false)
        if !model.engine.isOn { model.turnOn() }
        for _ in 0..<50 where model.engine.state != .running { try? await Task.sleep(for: .milliseconds(100)) }
        let sites = ["discord.com", "x.com"]
        let current = StrategyWatch.Strategy(id: "preset:a", name: model.activeStrategy.name, arguments: ["--split-pos=1"])
        let better = StrategyWatch.Strategy(id: "preset:split-disorder", name: "Split + Disorder", arguments: ["--disorder"])

        /// A state machine taken through a confirmed failure of the first site.
        func outage(works: Bool, transparent: Bool = false, automatic: Bool = false, kind: BlockKind = .dpi) -> StrategyWatch {
            var watch = StrategyWatch(conditions: .init(switchesAutomatically: automatic, isOn: true, isTransparent: transparent,
                                                        strategy: current), now: .distantPast)
            for site in sites { watch.addProof(site, strategy: current) }
            let now = Date.now
            _ = watch.tick(candidates: sites, at: now)
            _ = watch.checked(opened: ["x.com"], at: now)
            _ = watch.tick(candidates: sites, at: now.addingTimeInterval(60))
            _ = watch.checked(opened: [], at: now)
            _ = watch.verified(online: true, kinds: ["discord.com": kind], at: now)
            var trial = Trial(id: better.id, name: better.name, arguments: [better.flags])
            trial.finish(with: sites.map { SiteAttempt(site: $0, result: works ? .opens(milliseconds: 90) : .fails("")) })
            _ = watch.scanned([trial], at: now)
            return watch
        }
        let states = [("found", outage(works: true)), ("nothing", outage(works: false)), ("dns", outage(works: false, kind: .dns)),
                      ("transparent", outage(works: true, transparent: true)), ("switched", outage(works: true, automatic: true))]

        let panel = NSWindow(contentRect: NSRect(x: 200, y: 200, width: MenuBarContent.width, height: 560),
                             styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(button)?.isHidden = true
        }
        let host = NSHostingView(rootView: MenuBarContent().environment(model).modelContainer(model.container).ignoresSafeArea())
        panel.contentView = host

        for (name, state) in states {
            model.strategyWatch.showForSnapshot(state, watched: sites)
            model.sidebar = .overview
            for mode in ["light", "dark"] {
                NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                try? await Task.sleep(for: .seconds(0.8))
                capture(to: "\(dir)/watch-\(name)-\(mode).png", window: main)
                panel.setContentSize(host.fittingSize)
                try? await Task.sleep(for: .seconds(0.3))
                capture(to: "\(dir)/watch-panel-\(name)-\(mode).png", window: panel)
            }
        }
        panel.orderOut(nil)

        // Settings while everything works, right after Check Now.
        var working = StrategyWatch(conditions: .init(isOn: true, strategy: current), now: .now)
        _ = working.checkNow(candidates: sites, at: .now)
        _ = working.checked(opened: Set(sites), at: .now)
        model.strategyWatch.showForSnapshot(working, watched: sites)
        model.settingsTab = .general
        openSettings()
        try? await Task.sleep(for: .seconds(1))
        for mode in ["light", "dark"] {
            NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
            // Opening the page looks the watched sites up again: show the sample ones.
            model.strategyWatch.showForSnapshot(working, watched: sites)
            try? await Task.sleep(for: .seconds(0.8))
            let settings = NSApp.windows.first { $0.isVisible && $0 !== main && !$0.isSheet && $0.frame.width > 300 }
            capture(to: "\(dir)/watch-settings-\(mode).png", window: settings)
        }
    }

    /// Scrolls the first vertical scroll view under `view` to its end, to show
    /// the last sections of a long sheet.
    private static func scrollToEnd(_ view: NSView?) {
        guard let view else { return }
        if let scroll = view as? NSScrollView, let document = scroll.documentView,
           document.frame.height > scroll.contentView.bounds.height {
            let y = document.isFlipped ? document.frame.height - scroll.contentView.bounds.height : 0
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
            return
        }
        for sub in view.subviews { scrollToEnd(sub) }
    }

    /// Captures the real window with screencapture, so glass, sidebars, and
    /// materials look exactly as on screen. That needs Screen Recording
    /// permission for the app that started this one (for example, your terminal).
    /// Without it, falls back to drawing the view hierarchy, which leaves
    /// sidebars and glass blank.
    private static func capture(to path: String, window: NSWindow? = nil) {
        // Another app can hide this one while snapshots run (computer use hides
        // apps it does not control). Hidden windows cannot be captured.
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        guard let window = window ?? NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet }) else {
            print("SNAPSHOT no window")
            return
        }
        // Active, like a window someone is using: real accent colors and focus rings.
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        let size = window.contentView?.bounds.size ?? .zero
        GridProbes.shared.write(to: path.replacingOccurrences(of: ".png", with: "-layout.json"), window: size)
        try? FileManager.default.removeItem(atPath: path)
        // The first capture of a run sometimes misses the window. Try three times.
        for _ in 1...3 {
            let shot = Process()
            shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            shot.arguments = ["-x", "-o", "-l", String(window.windowNumber), path]
            try? shot.run()
            shot.waitUntilExit()
            if FileManager.default.fileExists(atPath: path) {
                print("SNAPSHOT \(path)")
                return
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        guard let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: path))
            print("SNAPSHOT \(path) (fallback: no Screen Recording permission, sidebars and glass are blank)")
        }
    }
}
