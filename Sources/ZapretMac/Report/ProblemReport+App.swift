import AppKit
import Darwin
import SystemConfiguration
import UniformTypeIdentifiers
import ZapretMacKit

extension AppModel {
    /// Help > Problem Report…, also on the Log page and in Settings > About.
    func openReport() {
        guard !hasSheet else { return }
        AppDelegate.openMainWindow?()
        MenuBarMode.windowOpened()
        showReport = true
    }

    func saveReport(_ text: String) {
        let panel = NSSavePanel()
        panel.title = String(localized: "Save Problem Report")
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = String(localized: "ZapretMac Problem Report") + ".txt"
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Data(text.utf8).write(to: url, options: .atomic)
        } catch {
            let alert = NSAlert()
            alert.messageText = String(localized: "Could not save the report")
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }
}

extension ProblemReport {
    /// Everything the app knows now. Reads only what is in memory and the app's
    /// own files: no network, and nothing that needs an administrator.
    static func current(_ model: AppModel) -> ProblemReport {
        model.reloadAutoSites()
        var report = ProblemReport()
        report.system = system()
        report.state = switch model.engine.state {
        case .stopped: "off"
        case .starting: "starting"
        case .running: "on for \(minutes(since: model.engine.startedAt)) min, \(model.engine.connections) connections, \(model.engine.hostsSeen.count) sites seen"
        case .failed: "stopped with an error"
        }
        if case .failed(let reason) = model.engine.state { report.failures.append(.init("Last failure", reason)) }
        if let error = model.proxy.lastError { report.failures.append(.init("System proxy error", error)) }
        if model.transparentHasNoEffect { report.failures.append(.init("Transparent mode", "web traffic does not reach tpws")) }
        if let message = model.helper.message { report.failures.append(.init("Helper error", message)) }

        let id = model.prefs.strategyID
        // A deleted strategy falls back to the default one.
        let isOwn = model.customStrategies().contains { $0.selectionID == id }
        let preset = Preset.with(id: String(id.dropFirst("preset:".count)))?.id ?? Preset.defaultID
        report.strategy = Strategy(builtIn: isOwn ? nil : preset, flags: model.activeStrategy.arguments)
        report.commandLine = model.engine.commandLine
        report.settings = settings(model)
        report.check = check(model)
        report.scan = scan(model.finder)
        report.log = model.engine.lines
        report.known = known(model)
        return report
    }

    /// The text, made off the main thread: long lists take a moment to look for.
    @concurrent nonisolated func makeText() async -> String { text() }

    // MARK: - Parts

    private static func onOff(_ value: Bool) -> String { value ? "on" : "off" }
    private static func minutes(since date: Date?) -> Int { date.map { Int(Date.now.timeIntervalSince($0) / 60) } ?? 0 }

    private static func system() -> [Fact] {
        func info(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "?" }
        let version = ProcessInfo.processInfo.operatingSystemVersion
        var isARM: Int32 = 0
        var size = MemoryLayout<Int32>.size
        // Also true for an Intel build that runs through Rosetta.
        sysctlbyname("hw.optional.arm64", &isARM, &size, nil, 0)
        #if arch(arm64)
        let build = "Apple silicon"
        #else
        let build = "Intel"
        #endif
        return [
            Fact("App", "\(info("CFBundleShortVersionString")) (\(info("CFBundleVersion"))), \(build) build"),
            Fact("zapret", String(ZapretSource.commit.prefix(10))),
            Fact("Mac", "\(isARM == 1 ? "Apple silicon" : "Intel"), macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"),
            Fact("App language", Bundle.main.preferredLocalizations.first ?? "en"),
        ]
    }

    private static func settings(_ model: AppModel) -> [Fact] {
        let prefs = model.prefs
        func sites(_ excluded: Bool) -> String {
            let all = model.domains(excluded: excluded)
            return "\(all.filter(\.isEnabled).count) of \(all.count) on, \(all.filter(\.isAddress).count) of them IP addresses"
        }
        func lists(_ excluded: Bool) -> String {
            let all = model.subscriptions(excluded: excluded)
            let on = all.filter(\.isEnabled)
            let failed = all.filter { $0.lastError != nil }.count
            return "\(on.count) of \(all.count) on, \(on.reduce(0) { $0 + $1.domainCount }) entries"
                + (failed > 0 ? ", \(failed) could not be updated" : "")
        }
        let routing = if prefs.transparentMode {
            "Transparent mode"
        } else if model.proxy.isApplied {
            "system proxy (\(model.proxy.mode == .pac ? "PAC file" : model.proxy.mode == .socks ? "SOCKS" : "from an earlier run"))"
        } else {
            prefs.useSystemProxy ? "system proxy chosen, not in use now" : "SOCKS port only"
        }
        let sharing = if !prefs.shareOnNetwork { "off" }
            else if prefs.transparentMode { "on, not used in Transparent mode" }
            else { model.sharedAddress == nil ? "on, no network address" : "on" }
        let dns = switch EncryptedDNSSetup.lastStatus {
        case .encrypted: "yes"
        case .notEncrypted: "no"
        case .unknown: "could not tell"
        case nil: "not looked at since the app opened"
        }
        return [
            Fact("Traffic goes through", routing),
            Fact("SOCKS port", "\(prefs.port)"),
            Fact("Helper", helper(model.helper)),
            Fact("Block QUIC", onOff(prefs.blockQUIC) + (prefs.transparentMode ? "" : ", only used in Transparent mode")),
            Fact("Encrypted DNS", dns),
            Fact("Sharing on the network", sharing),
            Fact("Sites", prefs.scope == .allSites ? "all" : "My list"),
            Fact("My list", sites(false)),
            Fact("Never Touch", sites(true)),
            Fact("Subscriptions", lists(false)),
            Fact("Never Touch subscriptions", lists(true)),
            Fact("Automatic list", "\(onOff(prefs.autoHostlist)), \(model.autoSites.count) entries"),
            Fact("Strategy watch", watch(model)),
            Fact("Network rules", networks(model.networks)),
            Fact("Log every connection", onOff(prefs.verboseLog)),
            Fact("Turn on when ZapretMac opens", onOff(prefs.startOnLaunch)),
        ]
    }

    private static func helper(_ helper: HelperClient) -> String {
        let state = switch helper.state {
        case .notInstalled, .notFound: "not installed"
        case .needsApproval: "needs approval in Login Items"
        case .ready: "installed"
        case .outdated: "installed by another version of the app"
        }
        guard helper.state == .ready else { return state }
        guard let version = helper.helperVersion else { return state + ", version not asked" }
        return state + ", version \(version)" + (helper.needsUpdate ? ", older than the app needs" : "")
    }

    private static func watch(_ model: AppModel) -> String {
        guard model.prefs.watchStrategy else { return "off" }
        let watcher = model.strategyWatch
        let problem = switch watcher.machine.problem {
        case .found(let sites, _): "\(sites.count) stopped opening, another strategy works"
        case .nothingFound(let sites, let kind): "\(sites.count) stopped opening, no strategy works, kind of block: \(kind)"
        case .transparent(let sites): "\(sites.count) stopped opening in Transparent mode"
        case .switched(let sites, _, _): "switched to another strategy for \(sites.count) sites"
        default: "no problem found"
        }
        return "on, \(watcher.watched.count) sites, \(problem)" + (model.prefs.switchAutomatically ? ", switches by itself" : "")
    }

    private static func networks(_ networks: NetworkWatch) -> String {
        let saved = networks.saved
        guard !saved.isEmpty else { return "none" }
        var isOnSaved = false
        if case .named(let ssid) = networks.status { isOnSaved = saved.contains { $0.ssid == ssid } }
        return "\(saved.count) saved, \(saved.filter { $0.strategy != nil }.count) with a strategy, "
            + "\(saved.filter { $0.bypass == .on }.count) turn the bypass on, \(saved.filter { $0.bypass == .off }.count) turn it off, "
            + (isOnSaved ? "on one of them now" : "not on one of them now")
    }

    private static func outcome(_ outcome: SiteCheck.Outcome) -> Outcome {
        if case .ok(let status, let ms) = outcome { return .opened(status: status, milliseconds: ms) }
        if case .failed(let reason) = outcome { return .failed(reason) }
        return .failed("\(outcome)")
    }

    private static func check(_ model: AppModel) -> Check? {
        guard let url = model.checkedURL, let result = model.check else { return nil }
        // In Transparent mode the only try already went through tpws.
        return Check(address: url.absoluteString,
                     direct: model.checkTransparent ? nil : outcome(result.direct),
                     throughBypass: model.checkTransparent ? outcome(result.direct) : result.throughZapret.map(outcome),
                     block: model.checkDiagnosis.map { "\($0)" })
    }

    private static func scan(_ finder: StrategyFinder) -> Scan? {
        guard !finder.trials.isEmpty else { return nil }
        return Scan(depth: finder.depth == .quick ? "quick" : "thorough",
                    end: finder.isRunning ? "running" : finder.isDone ? "finished" : "stopped",
                    sites: finder.sites.count, openDirectly: finder.direct.filter(\.outcome.isOK).count,
                    blocks: finder.diagnoses.map { "\($0.kind)" }, trials: finder.trials)
    }

    /// Every name the app and macOS can tell, so that the report can take them out.
    private static func known(_ model: AppModel) -> ReportRedactor.Known {
        let prefs = model.prefs
        var known = ReportRedactor.Known()
        known.sites = (model.domains(excluded: false) + model.domains(excluded: true)).map(\.domain)
        known.sites += model.autoSites + model.engine.hostsSeen + model.finder.sites + model.strategyWatch.watched
        known.sites += [prefs.testURL, prefs.finderSites, prefs.watchSites]
        known.sites += model.subscriptions().map(\.url)
        known.wifi = model.networks.saved.map(\.ssid)
        if case .named(let ssid) = model.networks.status { known.wifi.append(ssid) }
        known.names = model.customStrategies().map(\.name) + model.subscriptions().map(\.name)
            + model.networks.saved.map(\.name) + model.proxy.serviceNames
        known.users = [NSUserName(), NSFullUserName()]
        known.computers = computerNames()
        known.flags = model.customStrategies().map(\.options.arguments)
        known.folders = [Store.directory.path, Bundle.main.bundlePath]
        known.home = NSHomeDirectory()
        return known
    }

    /// The Mac's names, read from its settings: asking for the full host name can wait on the network.
    private static func computerNames() -> [String] {
        var buffer = [CChar](repeating: 0, count: 256)
        gethostname(&buffer, buffer.count - 1)
        let host = String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
        return [host, host.split(separator: ".").first.map(String.init),
                SCDynamicStoreCopyComputerName(nil, nil) as String?, SCDynamicStoreCopyLocalHostName(nil) as String?].compactMap(\.self)
    }
}
