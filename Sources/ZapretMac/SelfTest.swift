import AppIntents
import AppKit
import JavaScriptCore
import Network
import SwiftData
import ZapretMacKit

/// Self-test: runs the app's real functions on a test store,
/// prints PASS or FAIL per check, and quits with exit code 0 or 1.
///   APP_STORE=/tmp/ZapretMac-self.store ~/Applications/ZapretMac.app/Contents/MacOS/ZapretMac --selftest
/// (tools/selftest.sh does this.) Add a check for every story with logic.
/// It never changes the system proxy.
@MainActor
enum SelfTest {
    static var requested: Bool { CommandLine.arguments.contains("--selftest") }
    /// Read by AppDelegate.applicationWillTerminate.
    static var exitCode: Int32 = 0
    private static var failures = 0
    private static var count = 0

    static func runIfRequested(model: AppModel) {
        guard requested else { return }
        // Print each line at once, so a crash keeps the lines before it.
        setvbuf(stdout, nil, _IOLBF, 0)
        guard Store.isOverridden else {
            print("SELFTEST refused: set APP_STORE to a file in /tmp")
            finish(code: 1)
            return
        }
        Task {
            try? await Task.sleep(for: .seconds(0.5))
            model.prefs.useSystemProxy = false

            check("tpws is inside the app", Engine.binaryExists, Engine.binaryURL.path)

            // The engine's restart-once and failure rules, on a fake tpws:
            // no real process is started or killed.
            await checkEngineWithFakeRunner()
            await checkProxyIsNotLeftBehind(model)
            await checkProxyNeedsPassword(model)

            // The page is remembered in real runs only.
            let savedPage = UserDefaults.standard.string(forKey: "sidebar.page")
            model.sidebar = .log
            check("test runs do not change the remembered page", UserDefaults.standard.string(forKey: "sidebar.page") == savedPage)
            model.sidebar = .overview

            // Closing the window: into the menu bar, or quit when the setting is off.
            check("closing the window keeps the app in the menu bar by default", model.prefs.keepInMenuBar)
            let mainID = NSApp.windows.first { $0.canBecomeMain && !$0.isSheet }?.identifier?.rawValue ?? "main"
            check("closing the main window quits when the setting is off",
                  MenuBarMode.closingQuits(windowID: mainID, keepInMenuBar: false), mainID)
            check("closing the main window does not quit when the setting is on",
                  !MenuBarMode.closingQuits(windowID: mainID, keepInMenuBar: true), mainID)
            check("closing another window never quits",
                  !MenuBarMode.closingQuits(windowID: "com_apple_SwiftUI_Settings_window", keepInMenuBar: false))

            // The welcome screen: once for a new person, never for one who used an older version.
            let suite = "com.gorlev.zapretmac.test.welcome" + Prefs.slotSuffix
            UserDefaults().removePersistentDomain(forName: suite)
            if let fresh = UserDefaults(suiteName: suite) {
                check("a first launch shows the welcome screen", !Prefs.welcomeSeen(in: fresh))
                fresh.set("0 0 1040 720", forKey: "NSWindow Frame main")
                check("the welcome screen stays until it is closed", !Prefs.welcomeSeen(in: fresh))
                fresh.removeObject(forKey: "welcomeSeen")
                check("an update does not show the welcome screen", Prefs.welcomeSeen(in: fresh))
            }
            UserDefaults().removePersistentDomain(forName: suite)
            model.welcomeClosed()
            check("closing the welcome screen is remembered", model.prefs.welcomeSeen && !model.showFinder)

            // Every built-in strategy is accepted by tpws.
            for preset in Preset.all {
                let result = await Engine.dryRun(preset.options.arguments)
                check("tpws accepts \(preset.name)", result.ok, result.output)
            }
            let bad = await Engine.dryRun(["--split-pos=nonsense"])
            check("tpws refuses bad flags", !bad.ok)

            // Sites
            let added = model.addDomains(from: "https://www.YouTube.com/x, discord.com\ndiscord.com", excluded: false)
            check("pasting sites adds each once", added == 2, "added \(added)")
            check("adding a known site adds nothing", model.addDomains(from: "youtube.com", excluded: false) == 0)
            model.addDomains(from: "apple.com", excluded: true)
            let hostlist = (try? String(contentsOf: Store.hostlistURL, encoding: .utf8)) ?? ""
            check("the hostlist file has the sites", hostlist == "discord.com\nyoutube.com\n", hostlist)
            let exclude = (try? String(contentsOf: Store.excludeURL, encoding: .utf8)) ?? ""
            check("the exclude file has the excluded site", exclude == "apple.com\n", exclude)

            // Strategies shared as text (the clipboard is put back after).
            let savedClipboard = NSPasteboard.general.string(forType: .string)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("--split-pos=3,midsld --oob --mss=88", forType: .string)
            let pasted = model.clipboardFlags
            check("flags on the clipboard become options", pasted?.splitPositions == "3,midsld" && pasted?.oob == true && pasted?.extra == ["--mss=88"])
            NSPasteboard.general.setString("hello", forType: .string)
            check("other clipboard text is not flags", model.clipboardFlags == nil)
            NSPasteboard.general.clearContents()
            if let savedClipboard { NSPasteboard.general.setString(savedClipboard, forType: .string) }

            // Strategies
            var draft = StrategyDraft(name: "Test", options: StrategyOptions(commandLine: "--split-pos=2 --disorder"))
            let saved = model.save(draft)
            check("saving a strategy selects it", model.prefs.strategyID == saved.selectionID)
            check("the active strategy uses its flags", model.activeStrategy.arguments == ["--split-pos=2", "--disorder"])
            draft.editing = saved.uuid
            draft.name = "Renamed"
            model.save(draft)
            check("editing keeps one strategy", model.customStrategies().count == 1)
            model.delete(saved)
            check("deleting the active strategy falls back to the default", model.prefs.strategyID == "preset:\(Preset.defaultID)")

            // A tpws left behind by a force-quit run holds the port: turning on
            // must stop it first.
            let strayCommand = TPWSCommand(port: model.prefs.port, strategy: [], scope: .allSites, debug: false,
                                           pidFile: Store.pidURL.path)
            let stray = try? LocalTPWSRunner().start(strayCommand, output: nil, exit: nil)
            try? await Task.sleep(for: .milliseconds(400))

            // On and off, with real traffic through tpws.
            model.prefs.scope = .allSites
            model.turnOn()
            for _ in 0..<30 where model.engine.state != .running { try? await Task.sleep(for: .milliseconds(100)) }
            check("turning on starts tpws", model.engine.state == .running, "\(model.engine.state)")
            check("a leftover tpws on the port is stopped first", stray?.isRunning == false)
            if let url = URL(string: "https://example.com") {
                let outcome = await SiteCheck.fetch(url, socksPort: model.prefs.port)
                check("a site opens through tpws", outcome.isOK, "\(outcome)")
            }
            try? await Task.sleep(for: .milliseconds(300))
            check("the log counts the connection", model.engine.connections > 0)
            check("the log names the site", model.engine.hostsSeen.contains("example.com"), "\(model.engine.hostsSeen)")
            model.prefs.scope = .listOnly
            model.restartIfRunning()
            try? await Task.sleep(for: .milliseconds(800))
            check("restarting with the site list keeps it running", model.engine.state == .running, "\(model.engine.state)")
            check("the list scope passes the hostlist", model.command.arguments.contains("--hostlist=\(Store.hostlistURL.path)"))
            // tpws quitting by itself is restarted once.
            if let pid = model.engine.pid {
                kill(pid, SIGKILL)
                for _ in 0..<30 where !(model.engine.state == .running && model.engine.pid != pid) {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                check("tpws quitting by itself is restarted", model.engine.state == .running && model.engine.autoRestarts == 1,
                      "\(model.engine.state), restarts \(model.engine.autoRestarts)")
                if let second = model.engine.pid {
                    kill(second, SIGKILL)
                    try? await Task.sleep(for: .milliseconds(800))
                    let failed = if case .failed = model.engine.state { true } else { false }
                    check("a second quit within a minute is a failure", failed, "\(model.engine.state)")
                    check("the menu bar shows a warning", model.engine.menuBarSymbol == "exclamationmark.shield")
                }
                model.turnOn()
                for _ in 0..<30 where model.engine.state != .running { try? await Task.sleep(for: .milliseconds(100)) }
            }

            // S-090
            // A thorough scan runs blockcheck's tpws matrix beside the bypass.
            let beforeScan = model.engine.commandLine
            if let url = URL(string: "https://example.com") {
                model.startFinder(url: url, depth: .thorough)
                check("a thorough scan of an https address has 39 tries", model.finder.trials.count == 39, "\(model.finder.trials.count)")
                // The full matrix is checked by ScanPlanTests; on a real network
                // a run takes minutes, so try the first few and stop.
                for _ in 0..<600 where model.finder.finishedCount < 4 && model.finder.isRunning {
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
            check("a thorough scan works through its tries", model.finder.finishedCount >= 4, "\(model.finder.finishedCount) done")
            check("at least one scan try opens example.com", model.finder.workingCount > 0)
            model.finder.stop()
            check("stopping a scan stops it", !model.finder.isRunning && model.finder.trials.allSatisfy { $0.status != .testing })
            check("the bypass keeps running through a thorough scan",
                  model.engine.state == .running && model.engine.commandLine == beforeScan)
            model.finderDepth = .quick

            // Find a strategy: runs beside the bypass without touching it.
            let before = model.engine.commandLine
            if let url = URL(string: "https://example.com") {
                model.startFinder(url: url)
                for _ in 0..<800 where model.finder.isRunning { try? await Task.sleep(for: .milliseconds(100)) }
            }
            check("finding a strategy tests every one", model.finder.isDone, "\(model.finder.trials.map(\.status))")
            check("at least one strategy opens example.com", model.finder.workingCount > 0)
            check("the bypass keeps running while it tests", model.engine.state == .running && model.engine.commandLine == before)

            // S-092
            // A quick find on two sites tries every strategy on both, a few at a time.
            let beforeMulti = model.engine.commandLine
            let multi = SiteCheck.urls(from: "https://example.com https://www.wikipedia.org")
            check("two sites typed with a space are read as two", multi.map { $0.host ?? "" } == ["example.com", "www.wikipedia.org"],
                  "\(multi)")
            model.startFinder(urls: multi, depth: .quick)
            for _ in 0..<1200 where model.finder.isRunning { try? await Task.sleep(for: .milliseconds(100)) }
            let rows = model.finder.trials
            check("a find on two sites finishes", model.finder.isDone, "\(rows.map(\.status))")
            check("every row has a result for both sites",
                  !rows.isEmpty && rows.allSatisfy { $0.sites.map(\.site) == ["example.com", "www.wikipedia.org"] },
                  "\(rows.map { $0.sites.map(\.site) })")
            check("the direct check covers both sites", model.finder.direct.map(\.site) == ["example.com", "www.wikipedia.org"])
            check("at least one strategy opens both sites", rows.contains { $0.works && $0.openCount == 2 },
                  "\(rows.map { "\($0.name): \($0.status)" })")
            check("the bypass keeps running through a find on two sites",
                  model.engine.state == .running && model.engine.commandLine == beforeMulti)

            // S-091 S-093
            // One strategy for HTTP and another for HTTPS, joined with --new.
            let joined = StrategyProfiles(http: StrategyOptions(arguments: ["--hostcase", "--split-pos=method+2"]),
                                          https: StrategyOptions(arguments: ["--tlsrec=sniext+1", "--split-pos=midsld"])).arguments
            let joinedRun = await Engine.dryRun(joined)
            check("tpws accepts an HTTP + HTTPS strategy", joinedRun.ok, joinedRun.output)
            // Saving a scan row: the editor opens with its flags; saving selects it.
            if let row = ScanPlan.https.first(where: { $0.arguments.contains("--oob") && $0.arguments.contains { $0.hasPrefix("--tlsrec") } }) {
                let trial = Trial(id: row.id, name: row.name, arguments: row.arguments, status: .works(milliseconds: 100))
                model.saveScanRow(trial)
                let scanDraft = model.finderDraft
                check("saving a scan row opens the editor with its flags and name",
                      scanDraft?.options.arguments == row.arguments && scanDraft?.name == row.name, "\(String(describing: scanDraft))")
                model.finderDraft = nil
                if let scanDraft {
                    let found = model.save(scanDraft)
                    check("a saved scan row is a custom strategy with exactly its flags, selected",
                          model.prefs.strategyID == found.selectionID && model.activeStrategy.arguments == row.arguments,
                          "\(model.activeStrategy.arguments)")
                }
            }
            // Turning on with the joined strategy and the site list: both parts get the list.
            model.prefs.scope = .listOnly
            model.save(StrategyDraft(name: "HTTP + HTTPS", options: StrategyOptions(arguments: joined)))
            check("a joined strategy round-trips through a saved strategy", model.activeStrategy.arguments == joined,
                  "\(model.activeStrategy.arguments)")
            try? await Task.sleep(for: .milliseconds(300))
            for _ in 0..<30 where model.engine.state != .running { try? await Task.sleep(for: .milliseconds(100)) }
            let line = model.engine.commandLine
            check("tpws runs with an HTTP + HTTPS strategy and the site list", model.engine.state == .running, "\(model.engine.state)")
            check("the command has two profiles, each with the hostlist",
                  line.contains(" --new ") && line.components(separatedBy: "--hostlist=").count - 1 == 2, line)

            // S-073
            // The global shortcut: saved, registered system-wide, and its handler flips the bypass.
            check("there is no global shortcut until one is recorded", model.prefs.globalShortcut == nil)
            let hotkey = GlobalShortcut(keyCode: 111, modifiers: [.control, .option, .shift]) // ⌃⌥⇧F12
            model.setGlobalShortcut(hotkey)
            check("the global shortcut is saved", Prefs.savedShortcut(in: model.prefs.defaults) == hotkey)
            check("the global shortcut registers", !model.globalShortcutFailed && GlobalHotKey.shared.registered == hotkey,
                  "\(String(describing: GlobalHotKey.shared.registered))")
            for _ in 0..<30 where model.engine.state != .running { try? await Task.sleep(for: .milliseconds(100)) }
            let wasRunning = model.engine.state == .running
            GlobalHotKey.shared.fire(GlobalHotKey.bypassID)
            check("the shortcut turns the bypass off", wasRunning && model.engine.state == .stopped, "\(model.engine.state)")
            check("the shortcut shows the HUD", BypassHUD.shared.window?.isVisible == true)
            GlobalHotKey.shared.fire(GlobalHotKey.bypassID)
            for _ in 0..<30 where model.engine.state != .running { try? await Task.sleep(for: .milliseconds(100)) }
            check("the shortcut turns the bypass back on", model.engine.state == .running, "\(model.engine.state)")
            model.setGlobalShortcut(nil)
            check("removing the shortcut unregisters it", GlobalHotKey.shared.registered == nil && model.prefs.globalShortcut == nil
                  && Prefs.savedShortcut(in: model.prefs.defaults) == nil)
            BypassHUD.shared.hide()

            // S-072
            // My list + system proxy uses a PAC file served on 127.0.0.1. The
            // system proxy itself is never applied here (useSystemProxy is off).
            model.prefs.scope = .listOnly
            check("my list uses PAC mode for the system proxy", model.proxyMode == .pac)
            model.prefs.scope = .allSites
            check("all sites uses SOCKS mode for the system proxy", model.proxyMode == .socks)
            model.prefs.scope = .listOnly
            check("the self-test never applies the system proxy", !model.proxy.isApplied)
            if let pacURL = await model.servePAC() {
                check("the PAC file is served on 127.0.0.1", pacURL.host == "127.0.0.1" && pacURL.path == PACFile.path, pacURL.absoluteString)
                let socks = PACFile.proxy(port: model.prefs.port)
                let first = await fetchPAC(pacURL)
                check("the PAC file has its content type", first.type == PACFile.contentType, first.type)
                check("the served PAC sends a listed site to SOCKS", route(first.body, "www.youtube.com") == socks,
                      route(first.body, "www.youtube.com"))
                check("the served PAC sends an unlisted site direct", route(first.body, "example.org") == "DIRECT")
                check("the served PAC sends an excluded site direct", route(first.body, "www.apple.com") == "DIRECT")
                var missing = pacURL
                missing.deletePathExtension()
                let notFound = await fetchPAC(missing.appendingPathExtension("txt"))
                check("other paths are not found", notFound.status == 404, "\(notFound.status)")
                model.addDomains(from: "example.org", excluded: false)
                let second = await fetchPAC(pacURL)
                check("a list change updates the served PAC", route(second.body, "example.org") == socks,
                      route(second.body, "example.org"))
                model.remove(model.domains(excluded: false).filter { $0.domain == "example.org" })
                model.pacServer.stop()
                let afterStop = await fetchPAC(pacURL)
                check("stopping the PAC server stops serving", !model.pacServer.isRunning && afterStop.status == 0, "\(afterStop.status)")
            } else {
                check("the PAC server starts", false)
            }

            // S-070 S-071
            // Subscribed lists, served from local files (never the internet),
            // feed the hostlist files tpws reads, next to My list.
            let listDir = Store.directory.appending(path: "selftest-lists", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: listDir, withIntermediateDirectories: true)
            let plainList = listDir.appending(path: "community.txt")
            try? "# community list\nblocked-one.example\nwww.Blocked-Two.example # mirror\n\nblocked-one.example\n"
                .write(to: plainList, atomically: true, encoding: .utf8)
            let neverText = listDir.appending(path: "never.txt")
            try? "# banks\nnever-one.example\n".write(to: neverText, atomically: true, encoding: .utf8)
            let gzip = Process()
            gzip.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
            gzip.arguments = ["-kf", neverText.path]
            try? gzip.run()
            gzip.waitUntilExit()
            let gzipList = listDir.appending(path: "never.txt.gz")
            @MainActor func waitRunning() async {
                for _ in 0..<30 where model.engine.state != .running { try? await Task.sleep(for: .milliseconds(100)) }
            }
            func file(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }

            await waitRunning()
            let pidBeforeList = model.engine.pid
            let addError = await model.addSubscription(url: plainList, name: "", excluded: false)
            check("subscribing to a local list works", addError == nil, addError ?? "")
            let subscription = model.subscriptions(excluded: false).first { $0.url == plainList.absoluteString }
            check("the list has its name, domain count, and update time",
                  subscription?.displayName == "community.txt" && subscription?.domainCount == 2 && subscription?.lastUpdated != nil,
                  "\(String(describing: subscription?.displayName)) \(String(describing: subscription?.domainCount))")
            let withList = file(Store.hostlistURL)
            check("the hostlist file has My list and the list's sites",
                  withList == "discord.com\nyoutube.com\nblocked-one.example\nblocked-two.example\n", withList)
            check("the PAC file includes a subscribed list's sites", model.pacScript().contains("blocked-two.example"))
            await waitRunning()
            check("tpws restarts with the new sites", model.engine.state == .running && model.engine.pid != pidBeforeList)
            check("a list under Sites to Unblock keeps the same hostlist option in every profile",
                  model.command.arguments.filter { $0 == "--hostlist=\(Store.hostlistURL.path)" }.count == 2)

            let gzipError = await model.addSubscription(url: gzipList, name: "Banks", excluded: true)
            check("subscribing to a gzip list works", gzipError == nil, gzipError ?? "")
            let neverFile = file(Store.excludeURL)
            check("a gzip list under Never Touch reaches the exclude file", neverFile == "apple.com\nnever-one.example\n", neverFile)
            check("the gzip list keeps the name it was given",
                  model.subscriptions(excluded: true).first?.displayName == "Banks")

            if let subscription {
                await waitRunning()
                let steadyPid = model.engine.pid
                await model.updateSubscription(subscription)
                check("updating an unchanged list does not restart tpws", model.engine.pid == steadyPid && model.engine.state == .running)
                check("a good update clears the error and sets the time", subscription.lastError == nil && subscription.lastUpdated != nil)

                // S-071: a failed download keeps the last good list.
                let lastGood = subscription.lastUpdated
                subscription.url = listDir.appending(path: "missing.txt").absoluteString
                await model.updateSubscription(subscription)
                let afterFail = file(Store.hostlistURL)
                check("a failed update keeps the old domains", afterFail == withList && subscription.domainCount == 2, afterFail)
                check("a failed update shows the error on the row", !(subscription.lastError ?? "").isEmpty)
                check("a failed update keeps the last update time", subscription.lastUpdated == lastGood)
                check("a failed update does not restart tpws", model.engine.pid == steadyPid)

                // Turning a list off takes its sites out; deleting it too.
                model.setEnabled(subscription, false)
                check("a list turned off leaves the hostlist file", file(Store.hostlistURL) == "discord.com\nyoutube.com\n")
                model.remove(model.subscriptions())
                check("deleting lists leaves only My list",
                      file(Store.hostlistURL) == "discord.com\nyoutube.com\n" && file(Store.excludeURL) == "apple.com\n")
                await waitRunning()
            }

            // S-080
            // The privileged helper ships inside the app. It is never registered,
            // and never run as root here: only its print and check modes run.
            let contents = Bundle.main.bundleURL.appending(path: "Contents")
            let helperBinary = Bundle.main.bundleURL.appending(path: HelperInfo.bundleProgram)
            check("the helper is inside the app", FileManager.default.isExecutableFile(atPath: helperBinary.path), helperBinary.path)
            let daemonPlist = contents.appending(path: "Library/LaunchDaemons/\(HelperInfo.plistName)")
            let plist = (try? Data(contentsOf: daemonPlist))
                .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] } ?? [:]
            check("the LaunchDaemon plist names the helper and its service",
                  plist["Label"] as? String == HelperInfo.machServiceName
                  && plist["BundleProgram"] as? String == HelperInfo.bundleProgram
                  && (plist["MachServices"] as? [String: Any])?[HelperInfo.machServiceName] != nil
                  && (plist["AssociatedBundleIdentifiers"] as? [String]) == [HelperInfo.appBundleID], "\(plist)")
            let rules = runTool(helperBinary, ["--print-rules", "1088"])
            check("the helper prints the pf rules for its anchor",
                  rules.status == 0 && rules.output.contains("anchor: \(HelperInfo.anchor)")
                  && rules.output.contains("rdr pass on lo0 inet proto tcp from !127.0.0.0/8 to any port {80,443} -> 127.0.0.1 port 1088")
                  && rules.output.contains("pass out route-to (lo0 127.0.0.1) inet proto tcp from any to any port {80,443} user { >root }"),
                  rules.output)
            check("the helper runs tpws from its own app as root on 127.0.0.1",
                  rules.output.contains("tpws: \(Engine.binaryURL.path) --user=root --port=1088 --bind-addr=127.0.0.1"), rules.output)
            let refused = runTool(helperBinary, ["--validate", "--user=nobody"])
            check("the helper refuses --user", refused.status == 1 && refused.output.hasPrefix("refused"), refused.output)
            let allowed = runTool(helperBinary, ["--validate"] + model.command.arguments.filter { !$0.hasPrefix("--socks")
                && !$0.hasPrefix("--port") && !$0.hasPrefix("--bind-addr") && !$0.hasPrefix("--pidfile") })
            check("the helper accepts the app's strategy and list flags", allowed.status == 0, allowed.output)
            let hash = CodeSignature.hash ?? ""
            let requirement = runTool(helperBinary, HelperClient.usesPassword ? ["--requirement", hash] : ["--requirement"])
            check("the helper only accepts ZapretMac signed by its team, or the copy that installed it",
                  requirement.status == 0 && requirement.output.contains("identifier \"\(HelperInfo.appBundleID)\""), requirement.output)
            check("the helper trusts a code hash only once it is installed for root",
                  runTool(helperBinary, [LocalHelper.clientFlag, hash]).status == 2)
            let stopped = runTool(helperBinary, ["--check-stop"])
            check("the helper cleans up when macOS stops it", stopped.status == 0 && stopped.output.contains("stopped"), "exit \(stopped.status)")
            // The script is only made here, never run.
            let installScript = LocalHelperInstaller.installScript() ?? ""
            check("this copy can make its helper's install script", CodeSignature.problem() == nil
                  && LocalHelper.isCodeHash(hash) && installScript.contains("launchctl bootstrap"), CodeSignature.problem() ?? hash)
            HelperClient.shared.refresh()
            print("INFO helper state on this Mac: \(HelperClient.shared.state)")
            check("the app reports the helper's state without installing it",
                  [.notInstalled, .needsApproval, .ready, .notFound, .outdated].contains(HelperClient.shared.state))

            // S-081 S-082
            // Transparent mode with a fake helper: it checks the arguments with
            // the helper's rules and runs tpws as the user in SOCKS mode. Nothing
            // runs as root, pf is never touched, and the system proxy stays off.
            await checkTransparentMode(model: model)

            // S-105 S-107
            // IPv6 in Transparent mode (only printed, never loaded into pf), and
            // the remaining tpws options: tpws and the helper's validator accept them.
            let rules6 = runTool(helperBinary, ["--print-rules", "1088"])
            check("the helper's pf rules send IPv6 web traffic to tpws on fe80::1",
                  rules6.status == 0
                  && rules6.output.contains("rdr pass on lo0 inet6 proto tcp from !::1 to any port {80,443} -> fe80::1 port 1088")
                  && rules6.output.contains("pass out route-to (lo0 fe80::1) inet6 proto tcp from any to any port {80,443} user { >root }"),
                  rules6.output)
            check("the helper binds tpws to 127.0.0.1 and lo0's link-local address",
                  rules6.output.contains("--bind-addr=127.0.0.1 --bind-iface6=lo0 --bind-linklocal=force"), rules6.output)
            let advanced = StrategyOptions(commandLine: "--split-pos=1,midsld --disorder=tls --oob=http --oob-data=0x01"
                                           + " --filter-l7=http,tls,unknown --tamper-start=n1 --tamper-cutoff=n3")
            check("the editor reads every new option into its own field",
                  advanced.extra.isEmpty && advanced.disorderScope == .tls && advanced.oobScope == .http
                  && advanced.oobData == "0x01" && advanced.protocolFilter == "http,tls,unknown"
                  && advanced.tamperStart == "n1" && advanced.tamperCutoff == "n3", "\(advanced.extra)")
            let advancedRun = await Engine.dryRun(advanced.arguments)
            check("tpws accepts a strategy using every new option", advancedRun.ok, advancedRun.output)
            let bindRun = await Engine.dryRun(["--bind-addr=127.0.0.1", "--bind-iface6=lo0", "--bind-linklocal=force"])
            check("tpws accepts the IPv6 link-local bind", bindRun.ok, bindRun.output)
            let advancedCommand = TPWSCommand(port: model.prefs.port, strategy: advanced.arguments, scope: .allSites,
                                              debug: true, mode: .transparent)
            check("the transparent arguments for that strategy pass the validator",
                  HelperArguments.problem(in: advancedCommand.arguments,
                                          allowedFolders: HelperArguments.allowedFolders(home: NSHomeDirectory())) == nil,
                  advancedCommand.arguments.joined(separator: " "))
            let advancedHelper = runTool(helperBinary, ["--validate"] + advancedCommand.arguments)
            check("the helper accepts that strategy", advancedHelper.status == 0, advancedHelper.output)

            // S-104
            // Sharing with the network: tpws also listens on the LAN address.
            // Connecting from this Mac to its own LAN address needs no other device.
            do {
                /// Whether ip:port takes a TCP connection, and whether it answers a
                /// SOCKS5 greeting (no authentication) on it.
                @MainActor func socksProbe(_ ip: String, _ port: Int) async -> (connects: Bool, greets: Bool) {
                    await Task.detached {
                        let fd = socket(AF_INET, SOCK_STREAM, 0)
                        guard fd >= 0 else { return (false, false) }
                        defer { close(fd) }
                        var timeout = timeval(tv_sec: 3, tv_usec: 0)
                        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
                        var addr = sockaddr_in()
                        addr.sin_family = sa_family_t(AF_INET)
                        addr.sin_port = in_port_t(UInt16(port).bigEndian)
                        addr.sin_addr.s_addr = inet_addr(ip)
                        let connected = withUnsafePointer(to: &addr) {
                            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
                            }
                        }
                        guard connected else { return (false, false) }
                        let hello: [UInt8] = [5, 1, 0]
                        guard write(fd, hello, hello.count) == hello.count else { return (true, false) }
                        var reply = [UInt8](repeating: 0, count: 2)
                        return (true, read(fd, &reply, 2) == 2 && reply == [5, 0])
                    }.value
                }
                @MainActor func socksGreets(_ ip: String, _ port: Int) async -> Bool { await socksProbe(ip, port).greets }
                @MainActor func waitRunning() async {
                    for _ in 0..<50 where model.engine.state != .running { try? await Task.sleep(for: .milliseconds(100)) }
                }
                check("sharing is off by default", !model.prefs.shareOnNetwork && model.sharedAddress == nil)
                if !model.engine.isOn { model.turnOn() }
                await waitRunning()
                model.shareMonitor.refresh()
                if let lan = model.shareMonitor.address {
                    let port = model.prefs.port
                    print("INFO sharing on \(lan.interface) \(lan.ip)")
                    check("before sharing, the LAN address does not take connections", !(await socksProbe(lan.ip, port).connects))
                    let pidBefore = model.engine.pid
                    model.setShareOnNetwork(true)
                    await waitRunning()
                    check("sharing restarts tpws with a LAN bind next to 127.0.0.1",
                          model.engine.state == .running && model.engine.pid != pidBefore
                          && model.command.arguments.contains("--bind-addr=127.0.0.1")
                          && model.command.arguments.contains("--bind-addr=\(lan.ip)")
                          && model.engine.commandLine.contains("--bind-addr=\(lan.ip)"), model.engine.commandLine)
                    check("the shared address is the LAN address and port", model.sharedProxyText == "\(lan.ip):\(port)")
                    // With the macOS firewall on, the kernel takes the connection but
                    // holds it until someone clicks Allow in its prompt for tpws (or
                    // tpws is listed in System Settings > Network > Firewall).
                    let lanProbe = await socksProbe(lan.ip, port)
                    let firewall = "/usr/libexec/ApplicationFirewall/socketfilterfw"
                    let firewallOn = runTool(URL(fileURLWithPath: firewall), ["--getglobalstate"]).output.contains("State = 1")
                    let listed = runTool(URL(fileURLWithPath: firewall), ["--listapps"]).output.contains(Engine.binaryURL.path)
                    if !lanProbe.greets, lanProbe.connects, firewallOn, !listed {
                        print("INFO the macOS firewall holds connections to tpws until it is allowed: the LAN SOCKS5 check was skipped")
                        check("tpws listens on the LAN address", lanProbe.connects)
                    } else {
                        check("tpws takes SOCKS5 connections on the LAN address", lanProbe.greets, "connects \(lanProbe.connects), firewall on \(firewallOn), listed \(listed)")
                    }
                    check("tpws still takes SOCKS5 connections on 127.0.0.1", await socksGreets("127.0.0.1", port))
                    model.setShareOnNetwork(false)
                    await waitRunning()
                    let loopbackAfter = await socksGreets("127.0.0.1", port)
                    check("turning sharing off keeps tpws running on 127.0.0.1 only",
                          model.engine.state == .running && !model.engine.commandLine.contains("--bind-addr=\(lan.ip)")
                          && loopbackAfter, model.engine.commandLine)
                    check("after sharing, the LAN address no longer takes connections", !(await socksProbe(lan.ip, port).connects))
                } else {
                    print("INFO no LAN address on this Mac: the LAN checks were skipped")
                }
                check("Transparent mode never shares", {
                    model.prefs.shareOnNetwork = true
                    model.prefs.transparentMode = true
                    defer { model.prefs.transparentMode = false; model.prefs.shareOnNetwork = false }
                    return model.sharedAddress == nil && !model.command.arguments.contains { $0.hasPrefix("--bind") }
                }())
            }

            // S-101 S-102
            await checkBlockDiagnosisAndTLS(model: model)


            // S-103 S-106
            // IP addresses and ranges reach tpws as ipset files, from My list
            // and from a local IP list. Nothing is downloaded from the internet.
            do {
                let scopeBefore = model.prefs.scope
                model.prefs.scope = .listOnly
                let routedAdd = model.addDomains(from: "203.0.113.9/24 2001:DB8::1 not_a_site", excluded: false)
                model.addDomains(from: "198.51.100.0/24", excluded: true)
                check("pasted IP addresses are added as ranges", routedAdd == 2
                      && Set(model.domains(excluded: false).filter(\.isAddress).map(\.domain)) == ["2001:db8::1", "203.0.113.0/24"],
                      "\(routedAdd) \(model.domains(excluded: false).map(\.domain))")
                check("IP addresses stay out of the hostlist", file(Store.hostlistURL) == "discord.com\nyoutube.com\n",
                      file(Store.hostlistURL))
                let ipList = listDir.appending(path: "ipsum.lst")
                try? "# ipsum\n192.0.2.0/24\n203.0.113.5/24\n".write(to: ipList, atomically: true, encoding: .utf8)
                let asDomains = await model.addSubscription(url: ipList, name: "", excluded: false, kind: .domains)
                check("an IP list subscribed as sites says it holds addresses", asDomains?.contains("IP") == true, asDomains ?? "")
                let ipError = await model.addSubscription(url: ipList, name: "Ranges", excluded: false, kind: .addresses)
                check("subscribing to a local IP list works", ipError == nil, ipError ?? "")
                let ipSubscription = model.subscriptions(excluded: false).first { $0.url == ipList.absoluteString }
                check("the IP list keeps its kind and count", ipSubscription?.listKind == .addresses && ipSubscription?.domainCount == 2,
                      "\(String(describing: ipSubscription?.kind)) \(String(describing: ipSubscription?.domainCount))")
                let ipset = file(Store.ipsetURL)
                let ipsetLines = ipset.split(separator: "\n").map(String.init)
                check("the ipset file has My list's addresses, then the list's, each once",
                      ipsetLines.count == 3 && Set(ipsetLines.prefix(2)) == ["2001:db8::1", "203.0.113.0/24"]
                      && ipsetLines.last == "192.0.2.0/24", ipset)
                let ipsetExclude = file(Store.ipsetExcludeURL)
                check("the ipset exclude file has Never Touch's range", ipsetExclude == "198.51.100.0/24\n", ipsetExclude)

                let arguments = model.command.arguments
                let profiles = StrategyProfiles.split(arguments)
                let strategyProfiles = StrategyProfiles.split(model.activeStrategy.arguments).count
                let include = "--ipset=\(Store.ipsetURL.path)"
                check("My list has the ipset once for every strategy profile",
                      profiles.filter { $0.contains(include) }.count == strategyProfiles
                      && profiles.allSatisfy { $0.contains(include) != $0.contains("--hostlist=\(Store.hostlistURL.path)") },
                      arguments.joined(separator: " "))
                check("every profile has the ipset exclude list",
                      profiles.allSatisfy { $0.contains("--ipset-exclude=\(Store.ipsetExcludeURL.path)") }, arguments.joined(separator: " "))
                model.prefs.scope = .allSites
                let allSites = StrategyProfiles.split(model.command.arguments)
                check("All sites keeps only the ipset exclude list in every profile",
                      allSites.count == strategyProfiles && allSites.allSatisfy {
                          !$0.contains(include) && $0.contains("--ipset-exclude=\(Store.ipsetExcludeURL.path)")
                      }, model.command.arguments.joined(separator: " "))
                model.prefs.scope = .listOnly

                var transparent = model.command
                transparent.mode = .transparent
                check("the transparent arguments with ipset files pass the helper's check",
                      HelperArguments.problem(in: transparent.arguments, allowedFolders: HelperArguments.allowedFolders(home: NSHomeDirectory())) == nil,
                      transparent.arguments.joined(separator: " "))
                let validated = runTool(helperBinary, ["--validate"] + transparent.arguments)
                check("the helper accepts the ipset flags", validated.status == 0, validated.output)
                let dry = await Engine.dryRun(HelperArguments.fillingAutoList(in: transparent.arguments, path: Store.helperAutoURL.path))
                check("tpws accepts the ipset files", dry.ok, dry.output)
                model.turnOn()
                await waitRunning()
                check("tpws runs with the ipset files", model.engine.state == .running, "\(model.engine.state)")

                let suggestion = SuggestedLists.list(kind: .addresses).first
                check("an IP list is among the suggestions", suggestion?.kind == .addresses && suggestion?.country != nil)

                if let ipSubscription { model.remove([ipSubscription]) }
                model.remove(model.domains(excluded: false).filter(\.isAddress) + model.domains(excluded: true).filter(\.isAddress))
                check("deleting the addresses empties the ipset files",
                      file(Store.ipsetURL).isEmpty && file(Store.ipsetExcludeURL).isEmpty
                      && !model.command.arguments.contains { $0.hasPrefix("--ipset") })
                model.prefs.scope = scopeBefore
            }

            // S-100
            // tpws refuses SOCKS connections to this Mac's own addresses, so a
            // local server that resets cannot be reached through it without
            // changing the system. Instead: tpws runs with the options, and lines
            // written into the automatic file stand in for the sites tpws adds.
            await checkAutoHostlist(model: model)

            // QUIC in Transparent mode
            await checkBlockQUIC(model: model, helperBinary: helperBinary)
            // Encrypted DNS: a valid profile per provider, never opened in test runs.
            await checkEncryptedDNS()
            // Update notice
            await checkUpdates(model: model)

            // Backup
            await checkBackup(model: model)

            // Shortcuts actions
            await checkShortcutActions(model: model)

            // The strategy watch, on fake sites and its own clock.
            await checkStrategyWatch(model: model)
            // Settings per network, on made-up networks and a fake tpws
            await checkNetworks(model: model)

            // Plain http:// sites open; other downloads still refuse http.
            await checkPlainHTTP(model: model)

            // Problem Report
            await checkProblemReport(model: model)

            model.turnOff()
            check("turning off stops tpws", model.engine.state == .stopped)

            print(failures == 0 ? "SELFTEST PASS \(count) checks" : "SELFTEST FAIL \(failures) of \(count) checks")
            finish(code: failures == 0 ? 0 : 1)
        }
    }

    /// Runs the strategy watch on the running bypass with a fake network:
    /// an outage, the suggestion, the switch, an automatic switch and back.
    private static func checkStrategyWatch(model: AppModel) async {
        let watch = model.strategyWatch
        let prefs = model.prefs
        let before = (prefs.strategyID, prefs.scope, prefs.testURL, prefs.finderSites)
        let host = "watched.example"
        var time = Date.now
        var opens = true, online = true
        var asked = 0, scans = 0, withdrawn = 0
        var notified: [StrategyWatch.Notice] = []
        let old = Preset.all[0], better = Preset.all[1]
        watch.probe = .init(open: { urls, _ in asked += 1; return urls.map { _ in opens } },
                            isOnline: { online },
                            diagnose: { _ in .dpi },
                            scan: { urls in
                                scans += 1
                                return model.savedStrategies.map { saved in
                                    var trial = Trial(id: saved.id, name: saved.name, arguments: saved.arguments)
                                    let works = saved.id == "preset:\(better.id)"
                                    trial.finish(with: urls.map { SiteAttempt(site: $0.host ?? "", result: works ? .opens(milliseconds: 9) : .fails("Timed out")) })
                                    return trial
                                }
                            },
                            notify: { notified.append($0) }, withdraw: { withdrawn += 1 }, now: { time })
        func running() async {
            for _ in 0..<100 where model.engine.state != .running { try? await Task.sleep(for: .milliseconds(100)) }
            watch.sync()
        }
        /// Moves the clock to the next step and lets its answer arrive.
        func advance() async {
            time = watch.machine.nextWake ?? time.addingTimeInterval(60)
            watch.tick()
            for _ in 0..<100 {
                switch watch.machine.phase {
                case .idle, .waiting: return
                default: try? await Task.sleep(for: .milliseconds(20))
                }
            }
        }

        check("watching the strategy is on at first, and switching by itself is off", prefs.watchStrategy && !prefs.switchAutomatically)
        prefs.scope = .allSites
        prefs.testURL = host
        prefs.finderSites = host
        prefs.strategyID = "preset:\(old.id)"
        model.turnOn()
        await running()
        await advance()
        check("a site that never opened is not opened in the background", asked == 0 && watch.watched.isEmpty, "\(asked) \(watch.watched)")

        watch.checkNow()
        for _ in 0..<100 where watch.isAnswering { try? await Task.sleep(for: .milliseconds(20)) }
        check("checking now opens the site and starts watching it",
              asked == 1 && watch.watched == [host] && watch.notice == .working(sites: [host]), "\(asked) \(String(describing: watch.notice))")
        await advance()
        check("the answer goes away", watch.notice == nil)

        opens = false
        online = false
        await advance()
        await advance()
        check("no internet is not reported", asked == 3 && scans == 0 && notified.isEmpty && watch.notice == nil, "\(asked) \(scans) \(notified)")
        online = true
        await advance()
        check("one failure is not reported", notified.isEmpty && watch.notice == nil)
        await advance()
        let next = StrategyWatch.Strategy(id: "preset:\(better.id)", name: better.name, arguments: better.options.arguments)
        check("a confirmed failure suggests the strategy that works", scans == 1 && watch.notice == .found(sites: [host], strategy: next)
              && notified == [.found(sites: [host], strategy: next)], "\(scans) \(notified)")
        check("nothing switches by itself", prefs.strategyID == "preset:\(old.id)")
        await advance()
        check("the same outage is reported once", notified.count == 1 && scans == 1)

        watch.use(next)
        await running()
        check("Switch uses the suggested strategy and clears the banner",
              prefs.strategyID == next.id && watch.notice == nil && withdrawn > 0 && model.engine.state == .running)

        // The automatic switch, back to the first strategy and forward again.
        model.choose(strategy: "preset:\(old.id)")
        await running()
        prefs.switchAutomatically = true
        watch.sync()
        await advance()
        await advance()
        await running()
        let switched = if case .switched(_, let from, let to) = watch.notice { from.id == "preset:\(old.id)" && to == next } else { false }
        check("the automatic switch changes the strategy and says so", switched && prefs.strategyID == next.id && notified.count == 2,
              "\(String(describing: watch.notice)) \(prefs.strategyID)")
        watch.goBack()
        await running()
        await advance()
        check("Go Back returns to the old strategy and stays there",
              prefs.strategyID == "preset:\(old.id)" && watch.notice == nil && notified.count == 2 && scans == 2, "\(prefs.strategyID) \(scans)")

        let askedBefore = asked
        model.turnOff()
        watch.sync()
        await advance()
        check("nothing is opened while the bypass is off", asked == askedBefore && watch.machine.nextWake == nil && !watch.canCheckNow)

        prefs.switchAutomatically = false
        watch.probe = nil
        (prefs.strategyID, prefs.scope, prefs.testURL, prefs.finderSites) = before
        model.turnOn()
        for _ in 0..<100 where model.engine.state != .running { try? await Task.sleep(for: .milliseconds(100)) }
    }

    private static func checkNetworks(model: AppModel) async {
        let prefs = model.prefs, networks = model.networks
        guard let wifi = networks.source as? FakeWiFiName else { return check("test runs use a made-up Wi-Fi name", false) }
        func on(_ name: String) {
            networks.stopLooking()
            model.networkRead(.wifi(name), isLast: false)
        }
        let strategy = prefs.strategyID, startOnLaunch = prefs.startOnLaunch
        let general = "preset:\(Preset.all[1].id)", own = "preset:\(Preset.all[2].id)", byHand = "preset:\(Preset.all[3].id)"
        let fake = FakeTPWSRunner()
        model.turnOff()
        model.engine.use(fake)
        model.choose(strategy: general)

        for key in ["NSLocationUsageDescription", "NSLocationWhenInUseUsageDescription"] {
            check("Info.plist says why, in \(key)", (Bundle.main.object(forInfoDictionaryKey: key) as? String)?.isEmpty == false)
        }
        await model.turnOnAtLaunch()
        await model.refreshNetworkAccess()
        model.lookAtNetwork()
        check("with no saved networks nothing asks, looks, or watches", wifi.requests == 0 && wifi.looks == 0 && !wifi.isWatching
              && networks.access == .notAsked)
        await model.addCurrentNetwork()
        check("adding the first network asks once, before reading the name", wifi.requests == 1 && wifi.looks == 0 && networks.draft == nil)
        wifi.set(.denied)
        try? await Task.sleep(for: .milliseconds(200))
        check("after a no there is no sheet and no reading", networks.draft == nil && wifi.looks == 0 && networks.access == .denied)
        await model.addCurrentNetwork()
        check("a denied access is not asked for again", wifi.requests == 1)
        wifi.answer = .notAsked
        await model.addCurrentNetwork()
        wifi.set(.allowed)
        for _ in 0..<50 where networks.draft == nil { try? await Task.sleep(for: .milliseconds(20)) }
        guard var draft = networks.draft else { return check("the sheet opens after the person allows it", false) }
        check("the sheet has the Wi-Fi name and the strategy in use", draft.name == "Home" && draft.ssid == "Home" && draft.strategy == general)
        check("nothing changes or is watched before saving", prefs.strategyID == general && !model.engine.isOn && !wifi.isWatching)
        networks.draft = nil
        for carrier in [NetworkReading.Carrier.wired, .none] {
            wifi.carrier = carrier
            await model.addCurrentNetwork()
            check("a network without Wi-Fi traffic cannot be added (\(carrier))", networks.draft == nil)
        }
        wifi.carrier = .wifi
        await model.addCurrentNetwork()
        networks.draft = nil
        draft.name = " Home "
        draft.strategy = own
        draft.bypass = .on
        model.save(draft)
        check("a saved network is watched", wifi.isWatching)
        check("saving the current network applies it", networks.current?.name == "Home" && prefs.strategyID == own && model.engine.isOn)
        check("the general strategy is on disk", prefs.defaults.string(forKey: "networkGeneralStrategy") == general)
        check("a backup holds the general strategy and no networks", model.makeBackup().backup.settings.strategy == general
              && (try? model.makeBackup().backup.data()).map { !String(decoding: $0, as: UTF8.self).contains("Home") } == true)
        let reopened = NetworkWatch(defaults: prefs.defaults)
        check("saved networks and the general strategy survive a restart", reopened.saved == networks.saved && reopened.generalStrategy == general)

        model.choose(strategy: byHand)
        model.networkRead(.offline, isLast: true)
        check("offline shows no network", networks.current == nil)
        on("Home")
        check("a change by hand stays on the same network", prefs.strategyID == byHand && networks.saved.first?.strategy == own)
        if let url = URL(string: "https://127.0.0.1:9") { model.startFinder(url: url, depth: .quick) }
        let starts = fake.handles.count
        model.networkRead(.unnamedWiFi, isLast: false)
        check("a Wi-Fi with no name yet changes nothing", prefs.strategyID == byHand && networks.current == nil)
        model.networkRead(.unnamedWiFi, isLast: true)
        check("a network with no name gets the general setting", prefs.strategyID == general && !model.engine.isOn
              && networks.status == .unnamed && prefs.defaults.string(forKey: "networkGeneralStrategy") == nil)
        on("Home")
        check("joining again applies the saved choice with one start", prefs.strategyID == own && model.engine.isOn
              && fake.handles.count == starts + 1 && fake.latest?.command.strategy == model.activeStrategy.arguments)
        check("a scan goes on while the network changes", model.finder.isRunning)
        model.finder.stop()

        // At launch: a network's "off" comes before "turn the bypass on when ZapretMac opens".
        model.save(NetworkWatch.Draft(name: "Office", bypass: .off, ssid: "Office"))
        model.turnOff()
        prefs.startOnLaunch = true
        model.launch(on: .known("Office"))
        check("at launch a network's off wins, with the general strategy", !model.engine.isOn && prefs.strategyID == general)
        on("Cafe")
        check("leaving it turns the bypass on as at launch", model.engine.isOn)
        model.turnOff()
        prefs.startOnLaunch = false
        model.launch(on: .known("Home"))
        check("at launch a network's on wins", model.engine.isOn && networks.turnedOnAtLaunch && prefs.strategyID == own)
        on("Home")

        let custom = model.save(StrategyDraft(name: "Network test", options: StrategyOptions(commandLine: "--split-pos=2")))
        if let home = networks.saved.first {
            model.save(NetworkWatch.Draft(editing: home.id, name: "Home", strategy: custom.selectionID, ssid: home.ssid))
        }
        on("Cafe")
        model.delete(custom)
        on("Home")
        check("a deleted strategy sets nothing", prefs.strategyID == general && networks.current?.name == "Home")

        // Access is taken away in System Settings, through the real looks.
        if let home = networks.saved.first {
            model.save(NetworkWatch.Draft(editing: home.id, name: "Home", strategy: own, ssid: home.ssid))
        }
        check("an edit applies to the current network", prefs.strategyID == own)
        wifi.set(.denied)
        for _ in 0..<100 where prefs.strategyID != general { try? await Task.sleep(for: .milliseconds(100)) }
        check("without access the general setting comes back and entries stay", prefs.strategyID == general
              && networks.saved.count == 2 && networks.current == nil)
        wifi.set(.allowed)
        for _ in 0..<100 where prefs.strategyID != own { try? await Task.sleep(for: .milliseconds(100)) }
        check("with access again the saved network applies", prefs.strategyID == own && wifi.requests == 2)

        for network in networks.saved { model.removeNetwork(network.id) }
        check("removing the networks leaves the general setting", !wifi.isWatching && networks.saved.isEmpty && prefs.strategyID == general
              && networks.generalStrategy == nil)
        prefs.startOnLaunch = startOnLaunch
        model.networkRead(.offline, isLast: true)
        model.engine.use(AppModel.runner(transparent: prefs.transparentMode, helper: model.helper, blockQUIC: prefs.blockQUIC))
        model.choose(strategy: strategy)
        model.turnOn()
    }

    private static func checkEncryptedDNS() async {
        for provider in DNSProvider.allCases {
            do {
                try await EncryptedDNSSetup.openProfile(for: provider)
                let url = Store.directory.appending(path: DNSProfile.fileName)
                let lint = runTool(URL(fileURLWithPath: "/usr/bin/plutil"), ["-lint", url.path])
                let server = runTool(URL(fileURLWithPath: "/usr/bin/plutil"),
                                     ["-extract", "PayloadContent.0.DNSSettings.ServerURL", "raw", url.path])
                check("the \(provider.name) DNS profile is a valid property list", lint.status == 0, lint.output)
                check("the \(provider.name) DNS profile names its server",
                      server.output.trimmingCharacters(in: .whitespacesAndNewlines) == provider.serverURL.absoluteString, server.output)
            } catch {
                check("the \(provider.name) DNS profile is written", false, error.localizedDescription)
            }
        }
        // Encrypted for this one connection only: macOS reports it as encrypted.
        var answered = false
        for provider in DNSProvider.allCases where !answered { answered = await EncryptedDNSSetup.answers(provider) }
        check("a lookup over HTTPS is recognized as encrypted", answered)
        let first = await EncryptedDNSSetup.status()
        let second = await EncryptedDNSSetup.status()
        check("checking DNS encryption again gives the same answer", first != .unknown && first == second, "\(first) \(second)")
    }

    /// Export, change things, import: a round trip through the app's own data.
    private static func checkBackup(model: AppModel) async {
        // Backup
        let shared = model.prefs.shareOnNetwork
        let transparent = model.prefs.transparentMode
        model.addDomains(from: "backup-one.example, backup-two.example", excluded: false)
        if let off = model.domains(excluded: false).first(where: { $0.domain == "backup-two.example" }) {
            off.isEnabled = false
            model.listsChanged()
        }
        let mine = model.save(StrategyDraft(editing: nil, name: "Backup strategy",
                                            options: StrategyOptions(commandLine: "--split-pos=2 --oob")))
        let id = mine.uuid
        let portBefore = model.prefs.port
        let (backup, _) = model.makeBackup()
        guard let data = try? backup.data() else { check("a backup can be written", false); return }
        check("the export holds the chosen strategy and a turned-off site",
              backup.settings.strategy == "custom:\(id.uuidString)"
              && backup.sites.contains { $0.domain == "backup-two.example" && !$0.enabled })

        model.delete(mine)
        model.remove(model.domains(excluded: false).filter { $0.domain.hasPrefix("backup-") })
        model.addDomains(from: "backup-extra.example", excluded: false)
        model.prefs.port = portBefore + 1

        let count = model.domains(excluded: false).count
        for bad in ["junk", #"{"app":"ZapretMac","version":99}"#,
                    String(decoding: data, as: UTF8.self).replacingOccurrences(of: "backup-one.example", with: "bad value")] {
            let accepted = (try? model.readBackup(Data(bad.utf8))) != nil
            check("a bad backup is refused: \(bad.prefix(24))", !accepted)
        }
        check("a refused backup changes nothing", model.domains(excluded: false).count == count && model.prefs.port == portBefore + 1)

        guard let read = try? model.readBackup(data) else { check("the export can be read back", false); return }
        model.apply(read, mode: .add)
        check("Add keeps settings and what is there",
              model.prefs.port == portBefore + 1 && model.domains(excluded: false).contains { $0.domain == "backup-extra.example" }
              && model.customStrategies().contains { $0.uuid == id })
        model.apply(read, mode: .add)
        check("adding twice adds nothing", model.customStrategies().filter { $0.uuid == id }.count == 1
              && model.domains(excluded: false).filter { $0.domain == "backup-one.example" }.count == 1)

        model.apply(read, mode: .replace)
        await settle(model)
        check("Replace Everything restores the export", model.makeBackup().backup == backup)
        check("the restored strategy is still the chosen one", model.activeStrategy.name == "Backup strategy")
        let hostlist = (try? String(contentsOf: Store.hostlistURL, encoding: .utf8)) ?? ""
        check("the hostlist file follows the import", hostlist.contains("backup-one.example")
              && !hostlist.contains("backup-two.example") && !hostlist.contains("backup-extra.example"), hostlist)
        check("tpws restarts with the imported strategy",
              model.engine.state == .running && model.engine.commandLine.contains("--oob"), model.engine.commandLine)
        check("import leaves Transparent mode and sharing alone",
              model.prefs.shareOnNetwork == shared && model.prefs.transparentMode == transparent)

        if let restored = model.customStrategies().first(where: { $0.uuid == id }) { model.delete(restored) }
        model.remove(model.domains(excluded: false).filter { $0.domain.hasPrefix("backup-") })
    }

    private static func settle(_ model: AppModel) async {
        for _ in 0..<100 where model.engine.state != .running { try? await Task.sleep(for: .milliseconds(100)) }
    }

    /// Update notice, on a fake GitHub: no request leaves this Mac.
    private static func checkUpdates(model: AppModel) async {
        // Update notice
        let updates = model.updates
        check("test runs have no way to ask GitHub", updates.fetcher == nil)
        var posted: [String] = []
        let post = updates.post
        updates.post = { posted.append($0.version) }
        updates.currentVersion = "1.0.0"
        updates.fetcher = FakeReleases(status: 200, body: #"{"tag_name":"v1.1.0"}"#)
        let found = await updates.check(announce: true)
        check("a newer release is offered", updates.available?.version == "1.1.0", "\(found)")
        _ = await updates.check(announce: true)
        check("a version is announced once", posted == ["1.1.0"], "\(posted)")
        check("after an answer the next check is a day away",
              !updates.isDue() && updates.isDue(now: .now + UpdateChecker.interval + 1))
        updates.fetcher = FakeReleases(status: 403, body: "")
        let limited = await updates.check(announce: true)
        check("a rate limit keeps the known release", limited == .failed(.rateLimited) && updates.available != nil, "\(limited)")
        updates.fetcher = FakeReleases(status: 200, body: #"{"tag_name":"v1.0.0"}"#)
        let current = await updates.check(announce: true)
        check("the installed version is up to date", current == .upToDate && updates.available == nil, "\(current)")
        updates.fetcher = FakeReleases(status: 0, body: "", offline: true)
        let offline = await updates.check(announce: true)
        check("being offline is a quiet failure", offline == .failed(.offline) && posted.count == 1, "\(offline)")
        updates.fetcher = FakeReleases(status: 200, body: #"{"tag_name":"v1.1.0"}"#)
        _ = await updates.check(announce: false)
        updates.skipAvailable()
        _ = await updates.check(announce: true)
        check("a skipped version stays quiet in the daily check", updates.available == nil)
        _ = await updates.check(announce: false)
        check("a skipped version is offered when the person asks", updates.available?.version == "1.1.0")
        updates.available = nil
        updates.fetcher = nil
        updates.post = post
        checkInstaller(model: model)
    }

    /// In-app updates: nothing here downloads or installs. tools/update-test.sh does a real update.
    private static func checkInstaller(model: AppModel) {
        let installer = model.updates.installer
        check("a test run never installs an update", installer.method == .releasePage(.testRun) && !installer.start() && !installer.isActive)
        check("the app's own signature is readable", CodeSignature.running != .unknown, "\(CodeSignature.running)")
        let info = Bundle.main.infoDictionary ?? [:]
        check("the updater never looks or installs by itself, and sends no profile",
              ["SUEnableAutomaticChecks", "SUAllowsAutomaticUpdates", "SUEnableSystemProfiling", "SUAllowsPackageUpdates"]
                .allSatisfy { info[$0] as? Bool == false })
        check("archive and feed must be signed",
              ["SUVerifyUpdateBeforeExtraction", "SURequireSignedFeed", "SURequireFeedBundleIdentifier"].allSatisfy { info[$0] as? Bool == true })
        let key = info["SUPublicEDKey"] as? String
        check("the public key is empty or a real one", key?.isEmpty == true || UpdateInstall.isPublicKey(key), key ?? "missing")
        let sparkle = Bundle.main.privateFrameworksURL.flatMap { Bundle(url: $0.appending(path: "Sparkle.framework")) }
        let languages = Set(sparkle?.localizations ?? [])
        check("the update window speaks every language of the app",
              languages.isSuperset(of: ["Base", "tr", "de", "es", "it", "fr", "pt-BR", "ru"]), "\(languages.sorted())")
        let licenses = Bundle.main.url(forResource: "Acknowledgements", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        check("the licenses of zapret and Sparkle ship", licenses.contains("bol-van") && licenses.contains("Andy Matuschak"))
        let bypassIsOn = installer.bypassIsOn
        installer.bypassIsOn = { true }
        installer.saveResume()
        check("the bypass comes back on after an update, once", installer.takeResume() == true && installer.takeResume() == nil)
        installer.bypassIsOn = { false }
        installer.saveResume()
        check("a bypass that was off stays off after an update", installer.takeResume() == false)
        installer.saveResume(now: .now - UpdateResume.limit - 1)
        check("an update that never reopened the app is forgotten", installer.takeResume() == nil)
        installer.bypassIsOn = bypassIsOn
    }

    private nonisolated struct FakeReleases: ReleaseFetching {
        let status: Int
        let body: String
        var offline = false

        func latestRelease() async throws -> (status: Int, data: Data) {
            if offline { throw URLError(.notConnectedToInternet) }
            return (status, Data(body.utf8))
        }
    }

    /// S-101 S-102: the block diagnosis with real DNS over HTTPS (and a fake
    /// system resolver for the DNS verdict), then TLS 1.3 and 1.2 per scan row.
    private static func checkBlockDiagnosisAndTLS(model: AppModel) async {
        // S-101 S-102
        let doh = await BlockCheck.dohAll("example.com")
        check("DNS over HTTPS answers for example.com", doh.contains { !($0 ?? []).isEmpty }, "\(doh)")
        // As if example.com failed directly: the address test runs too.
        let real = await BlockCheck.diagnose(host: "example.com", opensDirectly: false)
        check("example.com is not a DNS or IP block", real == .dpi, "\(real)")
        let fakeResolver: BlockCheck.Resolver = { _ in ["195.208.4.1"] }
        let spoofed = await BlockCheck.diagnose(host: "example.com", opensDirectly: false, resolver: fakeResolver)
        check("a system answer unlike DNS over HTTPS is a DNS block", spoofed == .dns, "\(spoofed)")

        // The finder shows the DNS verdict before any try finishes, then a quick find still works.
        guard let url = URL(string: "https://example.com") else { return }
        model.finder.resolver = fakeResolver
        model.startFinder(url: url, depth: .quick)
        for _ in 0..<200 where model.finder.isDiagnosing { try? await Task.sleep(for: .milliseconds(50)) }
        check("the finder shows the DNS verdict before trying strategies",
              model.finder.diagnoses.map(\.kind) == [.dns] && model.finder.finishedCount == 0,
              "\(model.finder.diagnoses), \(model.finder.finishedCount) done")
        for _ in 0..<800 where model.finder.isRunning { try? await Task.sleep(for: .milliseconds(100)) }
        check("a quick find still works after the diagnosis", model.finder.isDone && model.finder.workingCount > 0,
              "\(model.finder.trials.map(\.status))")
        model.finder.resolver = BlockCheck.systemResolver

        // A thorough scan, repeats 1: the first finished rows have both TLS versions.
        model.finderRepeats = 1
        model.startFinder(url: url, depth: .thorough)
        check("a thorough https scan tries TLS 1.3 and 1.2", model.finder.versions == [.tls13, .tls12] && model.finder.repeats == 1)
        for _ in 0..<900 where model.finder.finishedCount < 3 && model.finder.isRunning {
            try? await Task.sleep(for: .milliseconds(100))
        }
        let finished = model.finder.trials.filter { $0.status != .waiting && $0.status != .testing }
        check("finished scan rows record both TLS versions", finished.count >= 3
              && finished.allSatisfy { $0.versions.map(\.version) == [.tls13, .tls12] },
              "\(finished.map { "\($0.name): \($0.versions.map { "\($0.version.name) \($0.opens)" })" })")
        check("the diagnosis of a site that opens finds no block", model.finder.diagnoses.map(\.kind) == [.none],
              "\(model.finder.diagnoses)")
        model.finder.stop()
        check("stopping a scan with TLS versions stops it", !model.finder.isRunning)
        model.finderDepth = .quick
    }

    /// S-081 S-082 on a `FakeHelperClient`.
    private static func checkTransparentMode(model: AppModel) async {
        let fake = FakeHelperClient()
        let helper = HelperClient.shared
        @MainActor func waitRunning() async {
            for _ in 0..<80 where model.engine.state != .running { try? await Task.sleep(for: .milliseconds(100)) }
        }
        func usesHelper() -> Bool { model.engine.runner is HelperTPWSRunner }
        let folders = HelperArguments.allowedFolders(home: NSHomeDirectory())

        helper.useFake(fake, state: .notInstalled)
        check("Transparent mode does not turn on without the helper",
              !model.setTransparentMode(true) && !model.prefs.transparentMode && !usesHelper())

        // Launch: a ready helper is asked to clean up while the bypass is off.
        model.turnOff()
        await model.cleanUpHelperAtLaunch()
        check("launch does not call a helper that is not installed", fake.count("cleanUp") == 0, "\(fake.calls)")
        helper.setTestState(.ready)
        await model.cleanUpHelperAtLaunch()
        check("launch asks a ready helper to clean up", fake.count("cleanUp") == 1, "\(fake.calls)")

        // Turning on in Transparent mode goes through the helper.
        check("turning Transparent mode on works with the helper ready", model.setTransparentMode(true) && usesHelper())
        model.turnOn()
        await waitRunning()
        let sent = fake.startedArguments.last ?? []
        check("turning on in Transparent mode calls startTransparent", fake.count("start") == 1 && model.engine.state == .running,
              "\(model.engine.state), \(fake.calls)")
        check("the helper gets only arguments it accepts", !sent.isEmpty
              && HelperArguments.problem(in: sent, allowedFolders: folders) == nil
              && !sent.contains { $0.hasPrefix("--socks") || $0.hasPrefix("--port") || $0.hasPrefix("--pidfile") || $0.hasPrefix("--bind") },
              "\(sent)")
        check("the command line shows what the helper adds", model.engine.commandLine.contains("--user=root --port=\(model.prefs.port)"),
              model.engine.commandLine)
        check("the log says tpws output is not shown", model.engine.lines.contains { $0.text.hasPrefix("Transparent mode:") })
        check("Transparent mode never applies the system proxy", !model.proxy.isApplied && !model.pacServer.isRunning)
        try? await Task.sleep(for: .seconds(1))
        check("the pid comes from the helper's status", model.engine.pid != nil && fake.count("status") > 0, "\(fake.calls)")

        // A strategy change restarts through the helper.
        let strategy = model.prefs.strategyID
        let other = Preset.all.first { "preset:\($0.id)" != strategy }.map { "preset:\($0.id)" } ?? strategy
        model.choose(strategy: other)
        await waitRunning()
        check("a strategy change restarts through the helper",
              fake.count("start") == 2 && fake.count("stop") == 1 && model.engine.state == .running && usesHelper(),
              "\(model.engine.state), \(fake.calls)")
        model.choose(strategy: strategy)
        await waitRunning()

        // Switching the toggle while running restarts with the other runner.
        let stopsBefore = fake.count("stop")
        model.setTransparentMode(false)
        await waitRunning()
        check("turning Transparent mode off while on restarts tpws locally",
              !usesHelper() && model.engine.state == .running && !fake.isRunning && fake.count("stop") == stopsBefore + 1
              && model.command.arguments.first == "--socks", "\(model.engine.state), \(fake.calls)")
        let startsBefore = fake.count("start")
        model.setTransparentMode(true)
        await waitRunning()
        check("turning Transparent mode on while on restarts tpws through the helper",
              usesHelper() && model.engine.state == .running && fake.isRunning && fake.count("start") == startsBefore + 1,
              "\(model.engine.state), \(fake.calls)")

        // Another app takes the web traffic before the pf rules see it.
        check("Transparent mode is not called useless before it is known", !model.transparentHasNoEffect)
        model.transparentProbe = { .missed }
        await model.checkTransparentTraffic(at: .now.addingTimeInterval(1 * 3600))
        await model.checkTransparentTraffic(at: .now.addingTimeInterval(2 * 3600))
        check("two misses say that Transparent mode has no effect", model.transparentHasNoEffect)
        model.transparentProbe = { .reached }
        await model.checkTransparentTraffic(at: .now.addingTimeInterval(3 * 3600))
        check("traffic that arrives again takes the warning away", !model.transparentHasNoEffect)
        model.transparentProbe = { .unknown }

        // Turning off reaches the helper.
        let stopsBeforeOff = fake.count("stop")
        model.turnOff()
        check("turning off in Transparent mode stops tpws in the helper", fake.count("stop") == stopsBeforeOff + 1 && !fake.isRunning,
              "\(fake.calls)")

        // S-082: the helper is removed while on: back to the local SOCKS proxy.
        model.turnOn()
        await waitRunning()
        fake.remove()
        helper.setTestState(.notInstalled)
        try? await Task.sleep(for: .milliseconds(300))
        model.checkHelper()
        await waitRunning()
        check("a removed helper turns Transparent mode off", !model.prefs.transparentMode && model.transparentNotice != nil)
        check("the bypass runs locally again after the helper is gone",
              !usesHelper() && model.engine.state == .running && model.command.arguments.first == "--socks",
              "\(model.engine.state)")
        check("the local tpws takes connections", LocalTPWSRunner.isListening(model.prefs.port))
        model.turnOff()

        // A downloaded copy after an update: its helper trusts only the version before.
        helper.useFake(FakeHelperClient(), state: .ready, showsPassword: true)
        model.setTransparentMode(true)
        helper.setTestState(.outdated)
        model.checkHelper()
        check("a helper of another version turns Transparent mode off and says to update it",
              !model.prefs.transparentMode && model.transparentNotice?.contains("needs an update") == true, model.transparentNotice ?? "")
        check("Settings offers to update that helper", helper.isRegistered && helper.stateTitle == String(localized: "Needs an update"))
        await checkTransparentReturn(model: model)
        model.turnOff()
        model.turnOn()
        await waitRunning()
    }

    /// Transparent mode that went off by itself, after an update or for a scan, and its way back. On fakes.
    private static func checkTransparentReturn(model: AppModel) async {
        let helper = HelperClient.shared
        let prefs = model.prefs
        @MainActor func wait(_ done: () -> Bool) async {
            for _ in 0..<300 where !done() { try? await Task.sleep(for: .milliseconds(100)) }
        }
        func usesHelper() -> Bool { model.engine.runner is HelperTPWSRunner }
        func saved() -> String? { prefs.defaults.string(forKey: "transparentReturn") }
        var fake = FakeHelperClient()
        /// Transparent mode is on, then the app was updated.
        func fallBack() {
            fake = FakeHelperClient()
            helper.useFake(fake, state: .ready, showsPassword: true)
            model.setTransparentMode(true)
            helper.setTestState(.outdated)
            model.checkHelper()
        }

        // The launch after an update: the bypass comes back on, and the reason stays.
        model.turnOff()
        fallBack()
        model.launch(on: .unknown, resumed: true)
        await wait { model.engine.state == .running }
        check("the reason stays when the bypass comes back after an update",
              model.engine.state == .running && model.transparentNotice != nil && !usesHelper(), "\(model.engine.state)")
        check("without the system proxy the app still says that apps do not use the bypass", model.needsProxy)
        check("the wish for Transparent mode is saved", saved() == "notice", saved() ?? "nothing")
        model.toggle()
        check("turning the bypass off by hand takes the reason away, not the wish",
              model.transparentNotice == nil && saved() == "seen", saved() ?? "nothing")
        model.toggle()
        await wait { model.engine.state == .running }
        helper.setTestState(.ready)
        model.checkHelper()
        await wait { model.engine.state == .running }
        check("Transparent mode turns back on once its helper is updated",
              prefs.transparentMode && usesHelper() && fake.isRunning && model.engine.state == .running && saved() == "none",
              "\(model.engine.state), \(fake.calls)")

        model.turnOff()
        fallBack()
        model.setTransparentMode(false)
        helper.setTestState(.ready)
        model.checkHelper()
        check("Transparent mode left off stays off after the helper's update", !prefs.transparentMode && model.transparentNotice == nil)
        fallBack()
        // The bypass is off: no proxy setting is touched.
        prefs.useSystemProxy = true
        model.systemProxyChanged()
        prefs.useSystemProxy = false
        helper.setTestState(.ready)
        model.checkHelper()
        check("the system proxy used meanwhile does not keep Transparent mode off", prefs.transparentMode && model.transparentNotice == nil)
        model.setTransparentMode(false)

        // A scan pauses it.
        guard let url = URL(string: "https://example.com"), let closed = URL(string: "http://127.0.0.1:9") else { return }
        let strategy = prefs.strategyID
        model.setTransparentMode(true)
        model.turnOn()
        await wait { model.engine.state == .running }
        model.startFinder(url: url, depth: .quick)
        check("a scan pauses Transparent mode", model.finder.isRunning && !prefs.transparentMode && !fake.isRunning && saved() == "paused",
              "\(fake.calls)")
        check("the bypass stays on while a scan runs", model.engine.isOn && !usesHelper())
        helper.setTestState(.ready)
        model.checkHelper()
        check("Transparent mode waits for the scan", model.setTransparentMode(true) && !prefs.transparentMode)
        let other = Preset.all.first { "preset:\($0.id)" != strategy }
        if let other { model.choose(strategy: "preset:\(other.id)") }
        model.finder.stop()
        await wait { prefs.transparentMode && model.engine.state == .running }
        check("a stopped scan turns Transparent mode back on with the strategy chosen meanwhile",
              prefs.transparentMode && fake.isRunning && saved() == "none"
              && other.map { Set($0.options.arguments).isSubset(of: fake.startedArguments.last ?? []) } == true,
              "\(fake.startedArguments.last ?? [])")
        model.startFinder(url: closed, depth: .quick)
        let paused = !prefs.transparentMode
        await wait { !model.finder.isRunning && prefs.transparentMode }
        check("a finished scan turns Transparent mode back on", paused && model.finder.isDone && prefs.transparentMode)
        model.turnOff()
        model.startFinder(url: url, depth: .quick)
        model.finder.stop()
        await wait { prefs.transparentMode }
        check("a scan with the bypass off leaves it off", prefs.transparentMode && model.engine.state == .stopped)
        // What a crash in the middle of a scan leaves behind.
        func crashed() { model.setTransparentMode(false); prefs.transparentReturn = .paused }
        crashed()
        model.checkHelper()
        check("the launch after a crash in a scan turns Transparent mode back on", prefs.transparentMode && saved() == "none")
        crashed()
        helper.setTestState(.outdated)
        model.checkHelper()
        check("a scan that an update interrupted ends in the reason", !prefs.transparentMode && model.transparentNotice != nil)
        prefs.strategyID = strategy

        // A blocked site: the DNS answers can be trusted, the address test cannot.
        helper.setTestState(.ready)
        model.setTransparentMode(true)
        model.turnOn()
        await wait { model.engine.state == .running }
        let testURL = prefs.testURL
        prefs.testURL = "https://example.com:81"
        for (resolver, kind) in [({ _ in ["195.208.4.1"] } as BlockCheck.Resolver, BlockKind.dns as BlockKind?), (BlockCheck.systemResolver, nil)] {
            model.finder.resolver = resolver
            model.runCheck()
            await wait { !model.isChecking }
            await wait { !model.isDiagnosingCheck }
            check(kind == nil ? "a check in Transparent mode guesses no other kind of block" : "a check in Transparent mode finds a DNS block",
                  model.check?.direct.isOK == false && model.checkTransparent && model.checkDiagnosis == kind,
                  "\(String(describing: model.check)), \(String(describing: model.checkDiagnosis))")
        }
        model.finder.resolver = BlockCheck.systemResolver
        prefs.testURL = testURL
        model.check = nil
        model.checkDiagnosis = nil
        model.turnOff()
        model.setTransparentMode(false)
        model.finder.reset()
    }

    /// Blocking QUIC in Transparent mode, with a current and an old helper, on fakes.
    private static func checkBlockQUIC(model: AppModel, helperBinary: URL) async {
        @MainActor func waitRunning() async {
            for _ in 0..<80 where model.engine.state != .running { try? await Task.sleep(for: .milliseconds(100)) }
        }
        let helper = HelperClient.shared
        let wasOn = model.engine.isOn
        model.turnOff()

        let plain = runTool(helperBinary, ["--print-rules", "1088"]).output
        let blocking = runTool(helperBinary, ["--print-rules", "1088", "--block-quic"]).output
        check("the helper refuses QUIC only when asked",
              !plain.contains("udp")
              && blocking.contains("block return out on !lo0 inet proto udp from any to any port 443 user { >root }")
              && blocking.contains("block return out on !lo0 inet6 proto udp from any to any port 443 user { >root }"), blocking)
        check("the helper takes no other text for its rules",
              runTool(helperBinary, ["--print-rules", "1088", "pass all"]).status == 2)

        let fake = FakeHelperClient()
        helper.useFake(fake, state: .ready)
        check("blocking QUIC is on by default", model.prefs.blockQUIC)
        model.setTransparentMode(true)
        model.turnOn()
        await waitRunning()
        check("Transparent mode asks the helper to block QUIC",
              model.engine.state == .running && fake.startedBlockQUIC == [true], "\(fake.startedBlockQUIC)")
        model.setBlockQUIC(false)
        await waitRunning()
        check("turning QUIC blocking off while on restarts without it",
              model.engine.state == .running && fake.isRunning && fake.startedBlockQUIC == [true, false], "\(fake.startedBlockQUIC)")
        model.setBlockQUIC(true)
        await waitRunning()
        check("turning QUIC blocking on while on restarts with it",
              model.engine.state == .running && fake.startedBlockQUIC == [true, false, true], "\(fake.startedBlockQUIC)")
        await helper.checkVersion()
        check("a current helper needs no update", helper.helperVersion == HelperInfo.protocolVersion && !helper.needsUpdate)
        model.setTransparentMode(false)
        await waitRunning()
        model.setBlockQUIC(false)
        check("without Transparent mode the choice restarts nothing",
              model.engine.state == .running && fake.count("start") == 3, "\(fake.calls)")
        model.setBlockQUIC(true)
        model.turnOff()

        // A helper from before QUIC blocking still runs after an app update.
        let old = FakeHelperClient(protocolVersion: 1)
        helper.useFake(old, state: .ready)
        model.setTransparentMode(true)
        model.turnOn()
        await waitRunning()
        check("Transparent mode starts with an old helper, through the start it knows",
              model.engine.state == .running && old.isRunning && old.startedBlockQUIC == [nil],
              "\(model.engine.state), \(old.startedBlockQUIC)")
        check("the log says an old helper does not block QUIC", model.engine.lines.contains { $0.text.hasPrefix("QUIC is not blocked:") })
        await helper.checkVersion()
        check("Settings says an old helper needs an update",
              helper.needsUpdate && helper.stateTitle == String(localized: "Needs an update") && helper.message == nil, helper.stateTitle)
        model.turnOff()

        // A helper that does not answer fails with a message instead of hanging.
        old.remove()
        model.turnOn()
        let failed = if case .failed = model.engine.state { true } else { false }
        check("a helper that does not answer ends in an error", failed && old.count("start") == 1, "\(model.engine.state)")

        // An old helper whose start fails: the error says to update it.
        helper.useFake(FakeHelperClient(protocolVersion: 1, startError: "pfctl could not load the rules"), state: .ready)
        model.setTransparentMode(true)
        model.turnOn()
        var reason = ""
        if case .failed(let message) = model.engine.state { reason = message }
        check("an old helper that cannot start says to update it",
              reason.contains("older version") && reason.contains("pfctl could not load the rules"), reason)

        model.setTransparentMode(false)
        helper.setTestState(.notInstalled)
        if wasOn {
            model.turnOn()
            await waitRunning()
        }
    }

    /// S-100: the automatic site list: tpws options, reading the file, and the
    /// move, delete, and clear actions with Undo.
    private static func checkAutoHostlist(model: AppModel) async {
        @MainActor func waitRunning() async {
            try? await Task.sleep(for: .milliseconds(200))
            for _ in 0..<80 where model.engine.state != .running { try? await Task.sleep(for: .milliseconds(100)) }
        }
        func file(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }
        func hasAutoFlag(_ arguments: [String]) -> Bool { arguments.contains { $0.hasPrefix("--hostlist-auto") } }
        let autoURL = Store.autoHostlistURL
        let autoFlag = "--hostlist-auto=\(autoURL.path)"
        let folders = HelperArguments.allowedFolders(home: NSHomeDirectory())

        check("adding sites automatically is off at first",
              !model.prefs.autoHostlist && !hasAutoFlag(model.command.arguments) && !model.prefs.transparentMode)
        model.prefs.scope = .listOnly
        model.restartIfRunning()
        await waitRunning()
        let pidBefore = model.engine.pid
        model.setAutoHostlist(true)
        await waitRunning()
        check("with the option on, the system proxy sends every site to tpws, so it can see one fail", model.proxyMode == .socks)
        let arguments = model.command.arguments
        let profiles = StrategyProfiles.split(model.activeStrategy.arguments).count
        check("with the option on, every profile gets the automatic list with threshold and time",
              arguments.filter { $0 == autoFlag }.count == profiles
              && arguments.filter { $0 == "--hostlist-auto-fail-threshold=3" }.count == profiles
              && arguments.filter { $0 == "--hostlist-auto-fail-time=60" }.count == profiles, "\(profiles) profiles: \(arguments)")
        check("tpws runs with the automatic list", model.engine.state == .running && model.engine.pid != pidBefore
              && model.engine.commandLine.contains(autoFlag), "\(model.engine.state) \(model.engine.commandLine)")
        check("tpws creates the automatic file", FileManager.default.fileExists(atPath: autoURL.path))
        model.prefs.scope = .allSites
        check("All sites leaves the automatic list out", !hasAutoFlag(model.command.arguments))
        model.prefs.scope = .listOnly
        // Only the preference: nothing starts through the helper here.
        model.prefs.transparentMode = true
        let transparent = model.command.arguments
        check("Transparent mode asks for the automatic list without naming a file, and the helper accepts it",
              HelperArguments.wantsAutoList(transparent) && !transparent.contains { $0.hasPrefix("--hostlist-auto=") }
              && HelperArguments.problem(in: transparent, allowedFolders: folders) == nil, "\(transparent)")
        model.prefs.transparentMode = false

        // Lines as tpws appends them.
        let samples = ["blocked-one.auto.example", "blocked-two.auto.example", "blocked-three.auto.example"]
        try? (samples.joined(separator: "\n") + "\n").write(to: autoURL, atomically: false, encoding: .utf8)
        model.reloadAutoSites()
        check("the app reads the sites tpws added", model.autoSites == samples && model.showsAutoSites, "\(model.autoSites)")
        if let handle = try? FileHandle(forWritingTo: autoURL) {
            handle.seekToEndOfFile()
            handle.write(Data("Late.Auto.Example\n".utf8))
            try? handle.close()
        }
        model.reloadAutoSites()
        check("a site tpws appends later shows up", model.autoSites == samples + ["late.auto.example"], "\(model.autoSites)")
        // Through a fake helper: the local tpws must never get the option without a file.
        let fake = FakeHelperClient()
        HelperClient.shared.useFake(fake, state: .ready)
        model.setTransparentMode(true)
        await waitRunning()
        check("tpws runs in Transparent mode with the helper's file for the automatic list",
              model.engine.state == .running && fake.isRunning && fake.startedArguments.last.map(HelperArguments.wantsAutoList) == true
              && FileManager.default.fileExists(atPath: Store.helperAutoURL.path), "\(model.engine.state) \(fake.startedArguments)")
        check("Transparent mode bypasses the sites tpws added too",
              samples.allSatisfy { file(Store.hostlistURL).contains($0 + "\n") }, file(Store.hostlistURL))
        // The helper's tpws adds a site to its own file.
        try? "helper.auto.example\n".write(to: Store.helperAutoURL, atomically: true, encoding: .utf8)
        model.reloadAutoSites()
        check("a site added in Transparent mode reaches the app's list",
              model.autoSites.contains("helper.auto.example") && file(autoURL).contains("helper.auto.example\n"), "\(model.autoSites)")
        model.deleteAutoSites(["helper.auto.example"])
        model.reloadAutoSites()
        check("a deleted site does not come back from the helper's file", !model.autoSites.contains("helper.auto.example"), "\(model.autoSites)")
        await waitRunning()
        model.setTransparentMode(false)
        await waitRunning()
        try? FileManager.default.removeItem(at: Store.helperAutoURL)
        check("without Transparent mode the hostlist has only My list again", !file(Store.hostlistURL).contains(".auto.example"))

        func inList(_ site: String, excluded: Bool) -> Bool { model.domains(excluded: excluded).contains { $0.domain == site } }

        // Moves go through the same SwiftData path as adding sites (its Undo
        // is the window's). A private UndoManager with SwiftData stalls here.
        model.moveAutoSites([samples[0]], excluded: false)
        check("Move to My List puts the site in My list and the hostlist file",
              inList(samples[0], excluded: false) && file(Store.hostlistURL).contains(samples[0] + "\n"))
        check("a moved site leaves the automatic list", !model.autoSites.contains(samples[0]) && !file(autoURL).contains(samples[0]))
        model.moveAutoSites([samples[1]], excluded: true)
        check("Move to Never Touch puts the site in Never Touch and the exclude file",
              inList(samples[1], excluded: true) && file(Store.excludeURL).contains(samples[1] + "\n")
              && !model.autoSites.contains(samples[1]))
        await waitRunning()
        check("tpws keeps running after a move", model.engine.state == .running, "\(model.engine.state)")

        // Delete and Clear All change only the file: Undo as Edit > Undo does
        // it, one group per action, on a private UndoManager.
        let context = model.container.mainContext
        let savedUndo = context.undoManager
        let undo = UndoManager()
        undo.groupsByEvent = false
        context.undoManager = undo
        func step(_ action: () -> Void) {
            undo.beginUndoGrouping()
            action()
            undo.endUndoGrouping()
        }
        step { model.deleteAutoSites([samples[2]]) }
        check("Delete takes a site out of the automatic file", !model.autoSites.contains(samples[2]) && !file(autoURL).contains(samples[2]))
        undo.undo()
        check("Undo brings a deleted site back", model.autoSites.contains(samples[2]), "\(model.autoSites)")

        let before = model.autoSites
        step { model.clearAutoSites() }
        check("Clear All empties the automatic list", model.autoSites.isEmpty && file(autoURL).isEmpty && model.showsAutoSites)
        model.prefs.scope = .allSites
        check("the empty automatic section hides with All sites, and the option stays on", !model.showsAutoSites && model.prefs.autoHostlist)
        model.prefs.scope = .listOnly
        undo.undo()
        check("Undo brings every cleared site back", model.autoSites == before, "\(model.autoSites)")
        undo.redo()
        check("Redo clears them again", model.autoSites.isEmpty)
        context.undoManager = savedUndo

        model.remove((model.domains(excluded: false) + model.domains(excluded: true)).filter { samples.contains($0.domain) })
        model.setAutoHostlist(false)
        await waitRunning()
        check("with the option off, tpws runs without the automatic list",
              model.engine.state == .running && !model.engine.commandLine.contains("--hostlist-auto"), model.engine.commandLine)
        check("the section hides when the option is off and the list is empty", !model.showsAutoSites)
    }

    /// A report made while the real tpws runs, with a made-up name in every place that can hold one.
    private static func checkProblemReport(model: AppModel) async {
        let saved = (strategy: model.prefs.strategyID, test: model.prefs.testURL, check: model.check, url: model.checkedURL,
                     diagnosis: model.checkDiagnosis, scope: model.prefs.scope)
        model.prefs.scope = .listOnly
        model.addDomains(from: "hidden-site.example 10.66.7.0/24", excluded: false)
        let own = model.save(StrategyDraft(name: "Hidden name", options: StrategyOptions(
            arguments: ["--split-pos=2", "--hostlist-exclude-domains=hidden-flag.example"])))
        model.save(NetworkWatch.Draft(name: "Hidden home", strategy: nil, bypass: .leave, ssid: "Hidden Wifi"))
        model.prefs.testURL = "https://hidden-check.example/hidden-page"
        model.checkedURL = URL(string: model.prefs.testURL)
        model.check = SiteCheck.Result(direct: .failed("Timed out"), throughZapret: .ok(status: 200, milliseconds: 90))
        model.checkTransparent = false
        model.checkDiagnosis = .dpi
        if !model.engine.isOn { model.turnOn() }
        for _ in 0..<100 where model.engine.state != .running { try? await Task.sleep(for: .milliseconds(100)) }

        let text = await ProblemReport.current(model).makeText()
        let lower = text.lowercased()
        let secrets = ["hidden", "10.66", "/users/", "/tmp/", NSUserName().lowercased(), Host.current().localizedName?.lowercased() ?? "hidden"]
        check("a problem report holds no names", secrets.allSatisfy { !lower.contains($0) },
              secrets.filter(lower.contains).joined(separator: ", ") + "\n" + text)
        for part in ["Bypass: on for", "Strategy: custom, --split-pos=2 --hostlist-exclude-domains=site-", "Traffic goes through: SOCKS port only",
                     "--hostlist=hostlist.txt", "Without the bypass: did not open: Timed out", "Through the bypass: opened in 90 ms (HTTP 200)",
                     "Kind of block: dpi", "Network rules: 1 saved", "$ tpws --socks"] {
            check("a problem report says \(part)", text.contains(part), text)
        }

        model.openReport()
        check("Problem Report opens one sheet", model.showReport && model.hasSheet)
        model.showReport = false

        model.networks.saved.filter { $0.ssid == "Hidden Wifi" }.forEach { model.removeNetwork($0.id) }
        model.remove(model.domains(excluded: false).filter { ["hidden-site.example", "10.66.7.0/24"].contains($0.domain) })
        model.prefs.scope = saved.scope
        model.delete(own)
        model.choose(strategy: saved.strategy)
        model.prefs.testURL = saved.test
        (model.check, model.checkedURL, model.checkDiagnosis) = (saved.check, saved.url, saved.diagnosis)
    }

    /// The Shortcuts actions' own perform(), on the test store: first with the
    /// real tpws on the test port, then a failing start on a fake one.
    private static func checkShortcutActions(model: AppModel) async {
        func problem(_ action: () async throws -> Void) async -> BypassActionError? {
            do { try await action() } catch { return error as? BypassActionError }
            return nil
        }
        let savedStrategy = model.prefs.strategyID
        model.turnOff()
        do {
            _ = try await TurnOnBypassIntent().perform()
            check("Turn On Bypass returns with the engine running", model.engine.state == .running, "\(model.engine.state)")
            let pid = model.engine.pid
            _ = try await TurnOnBypassIntent().perform()
            check("Turn On Bypass leaves a running engine alone", model.engine.pid == pid)
            check("Get Bypass Status returns true while on", try await GetBypassStatusIntent().perform().value == true)

            let custom = model.save(StrategyDraft(name: "Shortcut test", options: StrategyOptions(commandLine: "--split-pos=2")))
            model.choose(strategy: "preset:\(Preset.defaultID)")
            let entities = try await StrategyQuery().suggestedEntities()
            check("the action lists built-in and own strategies",
                  entities.count == Preset.all.count + model.customStrategies().count
                  && entities.contains { $0.id == custom.selectionID && $0.name == "Shortcut test" }, "\(entities.map(\.id))")
            check("a strategy is found by name", try await StrategyQuery().entities(matching: "shortcut t").map(\.id) == [custom.selectionID])
            let entity = StrategyEntity(id: custom.selectionID, name: custom.name)
            _ = try await ChooseStrategyIntent(strategy: entity).perform()
            check("Choose Strategy restarts the engine with the strategy", model.prefs.strategyID == custom.selectionID
                  && model.engine.state == .running && model.engine.commandLine.contains("--split-pos=2"), model.engine.commandLine)
            model.delete(custom)
            check("a deleted strategy is no longer found", try await StrategyQuery().entities(for: [entity.id]).isEmpty)
            check("Choose Strategy refuses a deleted strategy",
                  await problem { _ = try await ChooseStrategyIntent(strategy: entity).perform() } == .strategyMissing)

            check("Toggle Bypass turns a running bypass off", try await ToggleBypassIntent().perform().value == false
                  && model.engine.state == .stopped, "\(model.engine.state)")
            check("Get Bypass Status returns false while off", try await GetBypassStatusIntent().perform().value == false)
            check("Toggle Bypass turns it on again", try await ToggleBypassIntent().perform().value == true
                  && model.engine.state == .running, "\(model.engine.state)")
            _ = try await TurnOffBypassIntent().perform()
            check("Turn Off Bypass stops the engine", model.engine.state == .stopped)
        } catch {
            check("the Shortcuts actions run", false, "\(error)")
        }

        let fake = FakeTPWSRunner()
        fake.ready = false
        model.engine.use(fake)
        check("Turn On Bypass gives up when the engine never answers",
              await problem { try await model.turnOnAndWait(limit: .milliseconds(200)) } == .timedOut)
        // Keep awake while Find a Strategy scans
        do {
            let finder = StrategyFinder()
            let urls = SiteCheck.urls(from: "https://127.0.0.1:1")
            let tries = [(id: "a", name: "a", arguments: ["--split-pos=2"])]
            check("an idle finder lets the Mac sleep", !finder.isHoldingAwake)
            finder.start(urls: urls, strategies: tries, timeout: 2)
            check("a scan keeps the Mac awake", finder.isRunning && finder.isHoldingAwake)
            for _ in 0..<600 where finder.isRunning { try? await Task.sleep(for: .milliseconds(100)) }
            check("a finished scan lets the Mac sleep", finder.isDone && !finder.isHoldingAwake)
            finder.start(urls: urls, strategies: tries, timeout: 2)
            finder.start(urls: urls, strategies: tries, timeout: 2)
            check("a restarted scan still keeps the Mac awake", finder.isHoldingAwake)
            finder.stop()
            check("a stopped scan lets the Mac sleep", !finder.isHoldingAwake)
            let background = StrategyFinder(isBackground: true)
            background.start(urls: urls, strategies: tries, timeout: 2)
            check("a background check does not keep the Mac awake", background.isRunning && !background.isHoldingAwake)
            background.stop()
        }

        model.turnOff()
        let started = fake.handles.count
        Task {
            // tpws quits, is restarted once, and quits again.
            for n in 1...2 {
                for _ in 0..<100 where fake.handles.count < started + n { try? await Task.sleep(for: .milliseconds(20)) }
                fake.latest?.print(["bind: Address already in use"])
                fake.latest?.quit(code: 1)
            }
        }
        check("Turn On Bypass reports why the engine failed",
              await problem { _ = try await TurnOnBypassIntent().perform() } == .failed("bind: Address already in use"), "\(model.engine.state)")
        model.engine.use(AppModel.runner(transparent: false, helper: model.helper, blockQUIC: model.prefs.blockQUIC))
        model.choose(strategy: savedStrategy)

        await checkAnnouncements()

        // What macOS reads to find the actions, written by tools/appintents.sh.
        let metadata = Bundle.main.url(forResource: "extract", withExtension: "actionsdata", subdirectory: "Metadata.appintents")
        let json = metadata.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        let actions = (json?["actions"] as? [String: Any])?.keys.sorted() ?? []
        // macOS finds each action's code by this name, so stripping must not lose it.
        let types = (json?["actions"] as? [String: [String: Any]])?.values.compactMap { $0["mangledTypeNameV2"] as? String } ?? []
        check("every listed action has its code in the app",
              !types.isEmpty && types.allSatisfy { _typeByName($0) is any AppIntent.Type }, "\(types)")
        check("the app lists its actions for Shortcuts",
              actions == ["ChooseStrategyIntent", "GetBypassStatusIntent", "ToggleBypassIntent", "TurnOffBypassIntent", "TurnOnBypassIntent"],
              "\(actions)")
    }

    /// Runs an engine on a `FakeTPWSRunner` through start, output, a crash and
    /// restart, a second crash, and stop.
    /// After the bypass stops, no network service may still send apps to tpws's
    /// port, whoever set it. Runs on a pretend `networksetup`.
    private static func checkProxyIsNotLeftBehind(_ model: AppModel) async {
        let suite = "com.gorlev.zapretmac.test.proxy" + Prefs.slotSuffix
        UserDefaults().removePersistentDomain(forName: suite)
        guard let defaults = UserDefaults(suiteName: suite) else { return }
        let real = model.proxy
        let port = model.prefs.port
        let mac = FakeNetworkSettings()
        func fresh() { model.proxy = SystemProxy(defaults: defaults, networksetup: { mac.run($0) }) }
        func on() async { model.turnOn(); await model.proxySettled() }
        func off() async { model.turnOff(); await model.proxySettled() }
        fresh()

        // Entered by hand in System Settings, with the app's own option off.
        await on()
        mac.set("Wi-Fi", server: "127.0.0.1", port: port, on: true)
        mac.set("USB LAN", server: "10.0.0.1", port: 1080, on: true)
        await off()
        check("turning the bypass off turns off a proxy set by hand", !mac.isOn("Wi-Fi"), mac.summary)
        check("another proxy stays as it is", mac.isOn("USB LAN"), mac.summary)
        await on()
        check("turning the bypass on brings the proxy set by hand back", mac.isOn("Wi-Fi") && model.proxy.paused.isEmpty, mac.summary)
        model.releaseProxyNow()
        check("quitting turns off a proxy set by hand", !mac.isOn("Wi-Fi"), mac.summary)
        mac.set("Wi-Fi", server: "10.0.0.2", port: 1080, on: false)
        await off()
        await on()
        check("a proxy changed in the meantime is left alone", !mac.isOn("Wi-Fi") && model.proxy.paused.isEmpty, mac.summary)
        await off()
        mac.set("Wi-Fi", server: "127.0.0.1", port: port, on: true)
        model.recoverFromCrash()
        await model.proxySettled()
        check("opening the app turns off a proxy left on with the bypass off", !mac.isOn("Wi-Fi"), mac.summary)

        // The app's own system proxy.
        mac.set("Wi-Fi", server: "", port: 0, on: false)
        model.prefs.useSystemProxy = true
        let auto = model.prefs.autoHostlist
        model.prefs.autoHostlist = true
        await on()
        check("the system proxy option sets every service", mac.isOn("Wi-Fi") && mac.isOn("USB LAN") && model.proxy.isApplied, mac.summary)
        mac.rename("Wi-Fi", to: "Wi-Fi 2")
        await off()
        check("a service renamed while on is turned off too", !mac.isOn("Wi-Fi 2") && !model.proxy.isApplied, mac.summary)
        check("the other service gets its own proxy back", mac.isOn("USB LAN") && mac.server("USB LAN") == "10.0.0.1", mac.summary)
        await on()
        model.turnOff()
        model.turnOn()
        await model.proxySettled()
        check("turning off and on quickly keeps the proxy on", mac.isOn("Wi-Fi 2") && model.proxy.isApplied, mac.summary)
        mac.refuses = true
        model.releaseProxyNow()
        check("a refused change at quit stays saved", model.proxy.isApplied)
        mac.refuses = false
        await off()
        let detail = "\(mac.summary), \(model.engine.state), \(model.proxy.lastError ?? "no error"), \(mac.changes)"
        fresh()
        check("nothing is saved once the proxy is back", !model.proxy.isApplied && !mac.isOn("Wi-Fi 2"), detail)

        model.prefs.useSystemProxy = false
        model.prefs.autoHostlist = auto
        model.proxy = real
        UserDefaults().removePersistentDomain(forName: suite)
    }

    /// A Mac that changes its proxy settings only with an administrator password:
    /// tpws never goes away under a proxy that still points to it.
    private static func checkProxyNeedsPassword(_ model: AppModel) async {
        let suite = "com.gorlev.zapretmac.test.password" + Prefs.slotSuffix
        UserDefaults().removePersistentDomain(forName: suite)
        guard let defaults = UserDefaults(suiteName: suite) else { return }
        let real = model.proxy, auto = model.prefs.autoHostlist, port = model.prefs.port
        let mac = FakeNetworkSettings()
        func fresh() {
            model.proxy = SystemProxy(defaults: defaults, networksetup: { mac.run($0) }, askAdmin: { mac.askAdmin($0) })
        }
        func wait(until done: () -> Bool) async {
            for _ in 0..<250 where !done() { try? await Task.sleep(for: .milliseconds(20)) }
        }
        func on() async { mac.refuses = false; model.turnOn(); await model.proxySettled(); mac.refuses = true }
        var asked = 0
        /// Password prompts since the last look.
        func prompts() -> Int { defer { asked = mac.prompts }; return mac.prompts - asked }
        var detail: String { "\(mac.summary), \(model.engine.state), \(model.proxy.lastError ?? "no error")" }
        fresh()
        model.prefs.useSystemProxy = true
        model.prefs.autoHostlist = true

        // Turning off.
        await on()
        model.turnOff()
        await wait { mac.prompts == 1 }
        check("tpws runs while macOS asks for a password", model.engine.state == .running && mac.isOn("Wi-Fi"), detail)
        mac.password = false
        await model.proxySettled()
        check("a cancelled password keeps the bypass on", model.engine.state == .running && model.isWantedOn && model.proxy.isApplied, detail)
        check("and says why", model.proxy.lastError?.contains("password") == true, detail)
        check("and asks only once", prompts() == 1)
        var said: BypassActionError?
        do { try await model.turnOffAndWait() } catch { said = error as? BypassActionError }
        check("the Turn Off action says the bypass is still on", said == .stillOn, detail)
        mac.password = true
        model.turnOff()
        await model.proxySettled()
        check("with the password the bypass turns off", model.engine.state == .stopped && !mac.isOn("Wi-Fi") && !model.proxy.isApplied
              && model.proxy.lastError == nil, detail)

        // Quick clicks while the prompt is open: the last one counts.
        for end in ["off", "on"] {
            await on()
            _ = prompts()
            mac.password = nil
            model.toggle()
            await wait { mac.prompts > asked }
            model.toggle()
            if end == "off" { model.toggle() }
            mac.password = true
            await model.proxySettled()
            check("quick clicks end with the bypass \(end)", model.engine.isOn == (end == "on") && mac.isOn("Wi-Fi") == (end == "on"), detail)
        }
        model.turnOff()
        await model.proxySettled()

        // Set by hand in System Settings.
        model.prefs.useSystemProxy = false
        await on()
        mac.set("Wi-Fi", server: "127.0.0.1", port: port, on: true)
        mac.password = false
        model.turnOff()
        await model.proxySettled()
        check("a proxy set by hand keeps the bypass on too", model.engine.state == .running && mac.isOn("Wi-Fi"), detail)
        mac.set("Wi-Fi", server: "", port: 0, on: false)
        model.turnOff()
        check("with no proxy to put back, turning off is immediate", model.engine.state == .stopped, detail)
        await model.proxySettled()
        model.prefs.useSystemProxy = true

        // Quitting.
        await on()
        _ = prompts()
        var answers: [QuitFlow.Answer] = [], quits = 0
        let quit = QuitFlow(ask: {
            let answer = answers.isEmpty ? .keepOpen : answers.removeFirst()
            if answer == .tryAgain { mac.password = true }
            return answer
        }, quit: { quits += 1 })
        func quitAndWait(answers wanted: [QuitFlow.Answer]) async -> Bool {
            answers = wanted
            mac.password = false
            let now = quit.mayQuit(model, sessionEnds: false)
            _ = quit.mayQuit(model, sessionEnds: false)
            await wait { prompts() > 0 }
            await model.proxySettled()
            await wait { quits > 0 || model.proxy.lastError == nil }
            return now
        }
        let atOnce = await quitAndWait(answers: [.keepOpen])
        check("quitting waits for the password", !atOnce && quits == 0, detail)
        check("keeping the app open keeps the bypass on", model.engine.state == .running && model.proxy.isApplied, detail)
        check("a logout never waits for a password", quit.mayQuit(model, sessionEnds: true) && prompts() == 0 && model.proxy.isApplied, detail)
        _ = await quitAndWait(answers: [.quitAnyway])
        check("Quit Anyway quits, and the old settings stay saved", quits == 1 && model.proxy.isApplied, "\(quits), \(detail)")
        quits = 0
        _ = await quitAndWait(answers: [.tryAgain])
        check("Try Again quits with the proxy put back", quits == 1 && !model.proxy.isApplied && !mac.isOn("Wi-Fi"), "\(quits), \(detail)")
        check("then the next quit asks nothing", quit.mayQuit(model, sessionEnds: false))
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEQuitApplication), targetDescriptor: nil,
                                           returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        check("an ordinary quit is no logout", !QuitFlow.sessionEnds(event) && !QuitFlow.sessionEnds(nil))
        event.setAttribute(NSAppleEventDescriptor(typeCode: kAEShutDown), forKeyword: AEKeyword(kAEQuitReason))
        check("a shutdown is known by its quit event", QuitFlow.sessionEnds(event))

        // The launch after a crash.
        await on()
        model.engine.stop()
        fresh()
        _ = prompts()
        mac.password = false
        model.recoverFromCrash()
        await model.proxySettled()
        check("the launch after a crash asks for the password once", prompts() == 1)
        check("Cancel there keeps the old settings saved", model.proxy.isApplied && model.proxy.lastError?.contains("password") == true, detail)
        mac.password = true
        fresh()
        model.recoverFromCrash()
        await model.proxySettled()
        check("the password there puts the proxy back", !model.proxy.isApplied && !mac.isOn("Wi-Fi"), detail)
        check("a crash opens the app again", ProxyGuard.shouldReopen(defaults))
        check("but not a second time right after", !ProxyGuard.shouldReopen(defaults))
        check("a crash much later opens it again", ProxyGuard.shouldReopen(defaults, now: .now + 3600))

        model.prefs.useSystemProxy = false
        model.prefs.autoHostlist = auto
        model.proxy = real
        UserDefaults().removePersistentDomain(forName: suite)
    }

    private static func checkEngineWithFakeRunner() async {
        let fake = FakeTPWSRunner()
        let engine = Engine(runner: fake)
        var failure: String?
        engine.onFailure = { failure = $0 }
        func settle(until done: () -> Bool) async {
            for _ in 0..<100 where !done() { try? await Task.sleep(for: .milliseconds(20)) }
        }
        let command = TPWSCommand(port: 1, strategy: ["--split-pos=2"], scope: .allSites)
        engine.start(command)
        await settle { engine.state == .running }
        check("a fake tpws that accepts connections is running", engine.state == .running && fake.handles.count == 1,
              "\(engine.state), \(fake.handles.count) starts")
        check("the engine passes its command to the runner", fake.latest?.command == command)
        check("the command line names the runner's tpws", engine.commandLine.hasPrefix("/fake/tpws --socks"), engine.commandLine)

        guard let first = fake.latest else { return }
        first.print(["127.0.0.1:50000 connected from 127.0.0.1:50001", "hostname='fake.example'"])
        await settle { engine.connections > 0 && engine.hostsSeen.contains("fake.example") }
        check("output lines from the runner reach the log", engine.connections == 1 && engine.hostsSeen.contains("fake.example"),
              "\(engine.connections) \(engine.hostsSeen)")

        first.quit(code: 1)
        await settle { fake.handles.count == 2 && engine.state == .running }
        check("a fake tpws quitting by itself is restarted once", engine.autoRestarts == 1 && fake.handles.count == 2
              && engine.state == .running, "\(engine.state), restarts \(engine.autoRestarts), starts \(fake.handles.count)")
        let linesBefore = engine.lines.count
        first.print(["late line from the old tpws"])
        try? await Task.sleep(for: .milliseconds(100))
        check("output from a replaced tpws is ignored", engine.lines.count == linesBefore)

        guard let second = fake.latest else { return }
        second.print(["bind: Address already in use"])
        second.quit(code: 2)
        await settle { failure != nil }
        check("a second quit within a minute fails with the last error", engine.state == .failed("bind: Address already in use")
              && failure == "bind: Address already in use" && fake.handles.count == 2, "\(engine.state)")

        engine.start(command)
        await settle { engine.state == .running }
        guard let third = fake.latest else { return }
        engine.stop()
        try? await Task.sleep(for: .milliseconds(100))
        check("stopping asks the runner to stop and does not restart", third.stopCount == 1 && !third.isRunning
              && engine.state == .stopped && fake.handles.count == 3, "\(engine.state), starts \(fake.handles.count)")

        // Closing connections of tpws as root hold the port: wait, then start.
        let busy = FakeTPWSRunner()
        busy.ready = false
        busy.held = true
        let waiting = Engine(runner: busy)
        waiting.portWait = TPWSPortWait(limit: .seconds(2), interval: .milliseconds(20))
        waiting.start(command)
        busy.latest?.print(["bind: Address already in use"])
        busy.latest?.quit(code: 1)
        try? await Task.sleep(for: .milliseconds(200))
        check("a held port is waited for, not a failure", waiting.state == .starting && busy.handles.count == 1, "\(waiting.state)")
        busy.ready = true
        busy.held = false
        await settle { waiting.state == .running }
        check("tpws starts once the port is free", waiting.state == .running && busy.handles.count == 2 && waiting.autoRestarts == 0,
              "\(waiting.state), starts \(busy.handles.count)")
        busy.ready = false
        busy.held = true
        waiting.start(command)
        busy.latest?.quit(code: 1)
        try? await Task.sleep(for: .milliseconds(100))
        waiting.stop()
        busy.held = false
        try? await Task.sleep(for: .milliseconds(200))
        check("turning off ends the wait", waiting.state == .stopped && busy.handles.count == 3, "\(waiting.state)")
        busy.held = true
        waiting.portWait = TPWSPortWait(limit: .milliseconds(100), interval: .milliseconds(20))
        waiting.start(command)
        busy.latest?.quit(code: 1)
        await settle { busy.handles.count == 5 }
        busy.latest?.quit(code: 1)
        await settle { if case .failed = waiting.state { true } else { false } }
        check("a port that stays held fails in the end", { if case .failed = waiting.state { true } else { false } }(), "\(waiting.state)")
        check("a free port is not held", await !LocalTPWSRunner().isPortHeld(port: Prefs.shared.port + 7))

        // A tpws that quits before its port answers fails with its exit code.
        let silent = FakeTPWSRunner()
        silent.ready = false
        let quiet = Engine(runner: silent)
        quiet.start(TPWSCommand(port: 1, strategy: [], scope: .allSites, debug: false))
        check("a fake tpws whose port does not answer stays starting", quiet.state == .starting)
        silent.latest?.quit(code: 3)
        await settle { silent.handles.count == 2 }
        silent.latest?.quit(code: 3)
        await settle { quiet.state != .starting }
        check("quitting twice before ready fails with the exit code", quiet.state == .failed("tpws quit with code 3."),
              "\(quiet.state)")
    }

    /// http:// in the site check and Find a Strategy, and nowhere else.
    /// Everything runs against a server on this Mac.
    private static func checkPlainHTTP(model: AppModel) async {
        let server = LocalSite()
        guard let port = await server.start(), let base = URL(string: "http://127.0.0.1:\(port)") else {
            check("the local http server starts", false)
            return
        }
        defer { server.stop() }

        // A name that exists nowhere: macOS would refuse it before looking it up
        // if the app had no exception for plain HTTP.
        let nowhere = URL(string: "http://zapretmac-selftest.invalid")!
        let missing = await SiteCheck.fetch(nowhere, socksPort: nil)
        check("macOS does not refuse an http address", missing == .failed(String(localized: "Site not found")), "\(missing)")

        let ok = await SiteCheck.fetch(base.appending(path: "ok"), socksPort: nil)
        check("an http page opens", ok.isOK, "\(ok)")
        let same = await SiteCheck.fetch(base.appending(path: "same"), socksPort: nil)
        check("a redirect on the same site still counts as open", same.isOK, "\(same)")
        let away = await SiteCheck.fetch(base.appending(path: "away"), socksPort: nil)
        check("a redirect to another site does not count as open",
              away == .failed(String(localized: "Sent to another site: \("localhost")")), "\(away)")

        // tpws cannot find the name either. Addresses on this Mac skip the proxy,
        // so a local page would not show what happens through it.
        let trial = await StrategyFinder.trial(urls: [nowhere], arguments: ["--split-pos=method+2"])
        let reason: String? = if case .fails(let text) = trial?.sites.first?.result { text } else { nil }
        check("macOS does not refuse an http address through tpws",
              reason?.contains("Transport Security") == false, "\(String(describing: trial))")

        let finder = StrategyFinder()
        finder.resolver = { _ in nil }
        finder.start(url: base.appending(path: "ok"), strategies: [], depth: .thorough)
        check("a thorough scan of an http site does not split TLS versions", finder.versions.isEmpty)
        finder.stop()

        let answers = await BlockCheck.tcpAnswers(ip: "127.0.0.1", port: Int(port))
        check("the address test of an http site uses its own port", answers)

        let refused = PlainHTTP.Refused().errorDescription
        let remote = await model.addSubscription(url: URL(string: "http://zapretmac-selftest.invalid/list.txt")!,
                                                 name: "", excluded: false)
        check("an http list on the internet is still refused", remote == refused, remote ?? "added")
        let redirected = await model.addSubscription(url: base.appending(path: "out"), name: "", excluded: false)
        check("a list that redirects to the internet over http is refused", redirected == refused, redirected ?? "added")
        var request = URLRequest(url: base.appending(path: "out"))
        request.timeoutInterval = 3
        let answer = try? await URLSession.shared.secureData(for: request)
        check("a secure download never follows a redirect to plain http", answer == nil)
    }

    /// VoiceOver: what is said when the bypass changes, on a fake tpws.
    private static func checkAnnouncements() async {
        let on = String(localized: "Bypass is on"), off = String(localized: "Bypass is off")
        let failed = String(localized: "tpws stopped") + ". boom"
        check("turning on is announced", Announce.bypass(from: .stopped, to: .running) == on)
        check("turning off is announced", Announce.bypass(from: .running, to: .stopped) == off
              && Announce.bypass(from: .failed("boom"), to: .stopped) == off)
        check("a failure is announced with its message", Announce.bypass(from: .running, to: .failed("boom")) == failed)
        check("no change and starting are not announced", Announce.bypass(from: .running, to: .running) == nil
              && Announce.bypass(from: .stopped, to: .starting) == nil)

        let fake = FakeTPWSRunner()
        let engine = Engine(runner: fake)
        var said: [String] = []
        let announcer = BypassAnnouncer(engine: engine) { said.append($0) }
        let command = TPWSCommand(port: 1, strategy: [], scope: .allSites, debug: false)
        func pause() async { try? await Task.sleep(for: .milliseconds(100)) }
        engine.start(command)
        await pause()
        engine.start(command)
        await pause()
        check("a restart that ends up on is announced once", said == [on], "\(said)")
        fake.latest?.quit(code: 1)
        await pause()
        check("tpws restarted by itself is not announced", said == [on], "\(said)")
        engine.stop()
        await pause()
        check("stopping the engine is announced", said == [on, off], "\(said)")
        withExtendedLifetime(announcer) {}
    }

    /// Fetches a URL with no proxy. Status 0 when nothing answers.
    private static func fetchPAC(_ url: URL) async -> (status: Int, type: String, body: String) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        configuration.timeoutIntervalForRequest = 3
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        guard let (data, response) = try? await session.data(from: url), let http = response as? HTTPURLResponse else {
            return (0, "", "")
        }
        return (http.statusCode, http.value(forHTTPHeaderField: "Content-Type") ?? "", String(decoding: data, as: UTF8.self))
    }

    /// Runs a command line tool and returns its exit status and output.
    private static func runTool(_ url: URL, _ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = url
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (-1, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    /// Runs a PAC script's FindProxyForURL for a host in JavaScriptCore.
    private static func route(_ script: String, _ host: String) -> String {
        let context = JSContext()
        context?.evaluateScript(script)
        return context?.objectForKeyedSubscript("FindProxyForURL")?
            .call(withArguments: ["https://\(host)/", host])?.toString() ?? "no result"
    }

    private static func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        count += 1
        if !ok { failures += 1 }
        print(ok ? "PASS \(name)" : "FAIL \(name)\(detail.isEmpty ? "" : ": \(detail)")")
    }

    /// Quits through NSApp.terminate, never exit(), and closes sheets first:
    /// an open sheet refuses terminate, and the run would wait forever.
    static func finish(code: Int32) {
        exitCode = code
        for window in NSApp.windows { if let sheet = window.attachedSheet { window.endSheet(sheet) } }
        NSApp.terminate(nil)
    }
}

/// A web server on 127.0.0.1 with one page and a few redirects.
private nonisolated final class LocalSite: Sendable {
    private let queue = DispatchQueue(label: "ZapretMac.SelfTest.LocalSite")
    private let listener: NWListener? = {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        return try? NWListener(using: parameters)
    }()

    func start() async -> UInt16? {
        guard let listener else { return nil }
        listener.newConnectionHandler = { [queue] connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, _ in
                let request = String(decoding: data ?? Data(), as: UTF8.self)
                let path = request.split(separator: " ").dropFirst().first.map(String.init) ?? ""
                let port = listener.port?.rawValue ?? 0
                let location: String? = switch path {
                case "/same": "/ok"
                case "/away": "http://localhost:\(port)/ok"
                case "/out": "http://zapretmac-selftest.invalid/list.txt"
                default: nil
                }
                let head = location.map { "302 Found\r\nLocation: \($0)" } ?? "200 OK"
                let answer = "HTTP/1.1 \(head)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(answer.utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        return await withCheckedContinuation { continuation in
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    continuation.resume(returning: listener.port?.rawValue)
                case .failed, .cancelled:
                    listener.stateUpdateHandler = nil
                    continuation.resume(returning: nil)
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() { listener?.cancel() }
}
