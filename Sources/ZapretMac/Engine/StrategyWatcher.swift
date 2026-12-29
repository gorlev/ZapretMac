import AppKit
import Foundation
import Network
import Observation
import ZapretMacKit

/// Watches whether the strategy still opens the person's sites. `StrategyWatch`
/// decides; this carries its decisions out with the site check, the block
/// diagnosis, and a finder of its own, so Find a Strategy stays as it was left.
@Observable
final class StrategyWatcher {
    /// Everything that touches the network, so the self-test can use fakes.
    struct Probe {
        /// Opens each address through the bypass; a nil port in Transparent mode.
        var open: ([URL], _ port: Int?) async -> [Bool]
        /// Opens a site no filter blocks, without the proxy.
        var isOnline: () async -> Bool
        var diagnose: (_ host: String) async -> BlockKind
        /// Tries every saved strategy on the addresses.
        var scan: ([URL]) async -> [Trial]
        var notify: (StrategyWatch.Notice) -> Void
        var withdraw: () -> Void
        var now: () -> Date = { .now }
    }

    private(set) var machine = StrategyWatch(conditions: .init(strategy: .init(id: "", name: "", arguments: [])), now: .now)
    /// The sites watched now, for Settings.
    private(set) var watched: [String] = []
    private(set) var isOnline = true
    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored var probe: Probe?
    @ObservationIgnored private let scanner = StrategyFinder(isBackground: true)
    @ObservationIgnored private var network = ""
    @ObservationIgnored private var addresses: [String: URL] = [:]
    @ObservationIgnored private var candidates: [String] = []
    @ObservationIgnored private var isLive = false
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var monitor: NWPathMonitor?
    @ObservationIgnored private var settling: Task<Void, Never>?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Bumped on every step, so a stopped one never answers.
    @ObservationIgnored private var run = 0

    private static let proofsKey = "watchProofs"

    var notice: StrategyWatch.Notice? { machine.notice }
    /// A check the person asked for is running.
    var isAnswering: Bool { machine.isManual && machine.phase != .idle }
    var canCheckNow: Bool { model?.engine.state == .running && !isBusy && !isAnswering }

    // MARK: - Start and stop

    /// Timers, the network, and the Mac waking. Never in test runs.
    func start() {
        guard !Store.isOverridden, !isLive else { return }
        isLive = true
        load()
        probe = realProbe()
        observe()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.perform(self.machine.woke(at: self.now))
            }
        }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            // The interface and its IPv4 router tell networks apart.
            let routers = path.gateways.compactMap { if case .hostPort(.ipv4(let ip), _) = $0 { "\(ip)" } else { nil } }
            let name = ([path.availableInterfaces.first?.name ?? ""] + routers.sorted()).joined(separator: " ")
            Task { @MainActor in self?.pathChanged(online: online, network: name) }
        }
        monitor.start(queue: .main)
        self.monitor = monitor
    }

    /// Ends a running check and every tpws it started. Called when the app quits.
    func stop() {
        isLive = false
        timer?.invalidate()
        monitor?.cancel()
        cancel()
        scanner.stop()
    }

    /// Reads what earlier checks have shown.
    func load() {
        guard let model, let data = model.prefs.defaults.data(forKey: Self.proofsKey),
              let proofs = try? JSONDecoder().decode([StrategyWatch.Proof].self, from: data) else { return }
        machine = StrategyWatch(conditions: machine.conditions, proofs: proofs, now: now)
    }

    /// A path changes several times while a network comes up: wait until it rests.
    private func pathChanged(online: Bool, network name: String) {
        settling?.cancel()
        settling = Task {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            isOnline = online
            network = online ? name : ""
            sync()
        }
    }

    /// Snapshots only: shows what a state machine that went through an outage shows.
    func showForSnapshot(_ machine: StrategyWatch, watched: [String]) {
        self.machine = machine
        self.watched = watched
    }

    // MARK: - What the app is doing

    private var now: Date { probe?.now() ?? .now }

    private var isBusy: Bool {
        guard let model else { return false }
        return model.finder.isRunning || model.isChecking || model.isDiagnosingCheck || model.engine.state == .starting
    }

    private func conditions(_ model: AppModel) -> StrategyWatch.Conditions {
        let active = model.activeStrategy
        return .init(isEnabled: model.prefs.watchStrategy, switchesAutomatically: model.prefs.switchAutomatically,
                     isOn: model.engine.isOn, isOnline: isOnline, isBusy: isBusy,
                     isTransparent: model.prefs.transparentMode, network: network,
                     strategy: .init(id: model.prefs.strategyID, name: active.name, arguments: active.arguments))
    }

    /// Follows the engine, the settings, and the finder for as long as the app runs.
    private func observe() {
        guard isLive, let model else { return }
        withObservationTracking {
            _ = conditions(model)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        sync()
    }

    /// Tells the state machine what is true now.
    func sync() {
        guard let model else { return }
        perform(machine.update(conditions(model), at: now))
        learnFromFinder(model)
    }

    /// A finder scan that opened a site with the strategy in use also shows that it works.
    private func learnFromFinder(_ model: AppModel) {
        guard !model.finder.isRunning else { return }
        let strategy = machine.conditions.strategy
        let trials = model.finder.trials.filter { $0.arguments.joined(separator: " ") == strategy.flags }
        let sites = trials.flatMap(\.sites).filter(\.opens).map { $0.site.lowercased() }
        let known = Set(machine.proofs.filter { $0.strategies.contains(strategy.flags) }.map(\.host))
        let new = sites.filter { !known.contains($0) }
        guard !new.isEmpty else { return }
        for host in new { machine.addProof(host, strategy: strategy) }
        save()
    }

    /// The addresses to watch: the ones typed in Settings, or the ones the
    /// person checks. Only sites the bypass changes traffic for.
    func refreshSites() {
        guard let model else { return }
        let prefs = model.prefs
        let typed = SiteCheck.urls(from: prefs.watchSites).prefix(StrategyWatch.maxSites)
        let urls = typed.isEmpty ? SiteCheck.urls(from: prefs.testURL + "\n" + prefs.finderSites) : Array(typed)
        var include: Set<String> = []
        if prefs.scope == .listOnly {
            include = Set(model.mergedDomains(excluded: false))
            if prefs.autoHostlist, !prefs.transparentMode { include.formUnion(model.autoSites) }
        }
        let exclude = Set(model.mergedDomains(excluded: true))
        candidates = []
        addresses = [:]
        for url in urls {
            guard let host = url.host?.lowercased(),
                  StrategyWatch.covers(host, scope: prefs.scope, include: include, exclude: exclude) else { continue }
            candidates.append(host)
            addresses[host] = url
        }
        watched = machine.watchedSites(from: candidates)
    }

    /// The person's own site check finished.
    func siteChecked(_ url: URL, opened: Bool) {
        guard let host = url.host?.lowercased() else { return }
        sync()
        perform(machine.siteChecked(host, opened: opened, at: now))
    }

    // MARK: - What the person does

    func checkNow() {
        sync()
        refreshSites()
        perform(machine.checkNow(candidates: candidates, at: now))
    }

    func dismiss() { perform(machine.dismiss()) }

    func goBack() { perform(machine.goBack()) }

    func use(_ strategy: StrategyWatch.Strategy) {
        choose(strategy)
        sync()
    }

    private func choose(_ strategy: StrategyWatch.Strategy) {
        // It can have been deleted since.
        guard let model, model.savedStrategies.contains(where: { $0.id == strategy.id }) else { return }
        model.choose(strategy: strategy.id)
    }

    // MARK: - Carrying it out

    /// The timer fired. The self-test calls it with its own clock.
    func tick() {
        sync()
        refreshSites()
        perform(machine.tick(candidates: candidates, at: now))
    }

    private func perform(_ actions: [StrategyWatch.Action]) {
        for action in actions {
            switch action {
            case .check(let hosts):
                let port = model?.prefs.transparentMode == true ? nil : model?.prefs.port
                let urls = hosts.compactMap { addresses[$0] }
                step { probe in
                    let results = await probe.open(urls, port)
                    let opened = Set(zip(urls, results).filter(\.1).compactMap { $0.0.host?.lowercased() })
                    return { $0.machine.checked(opened: opened, at: $0.now) }
                }
            case .verify(let hosts):
                step { probe in
                    guard await probe.isOnline() else { return { $0.machine.verified(online: false, kinds: [:], at: $0.now) } }
                    var kinds: [String: BlockKind] = [:]
                    for host in hosts { kinds[host] = await probe.diagnose(host) }
                    return { $0.machine.verified(online: true, kinds: kinds, at: $0.now) }
                }
            case .scan(let hosts):
                let urls = hosts.compactMap { addresses[$0] }
                step { probe in
                    let trials = await probe.scan(urls)
                    return { $0.machine.scanned(trials, at: $0.now) }
                }
            case .cancel: cancel()
            case .notify(let notice): probe?.notify(notice)
            case .withdraw: probe?.withdraw()
            case .switchTo(let strategy): choose(strategy)
            }
        }
        save()
        schedule()
    }

    /// Runs one step beside the app, then gives its result to the state machine.
    private func step(_ work: @escaping (Probe) async -> (StrategyWatcher) -> [StrategyWatch.Action]) {
        cancel()
        guard let probe else { return }
        let current = run
        task = Task {
            let finish = await work(probe)
            guard !Task.isCancelled, run == current else { return }
            perform(finish(self))
        }
    }

    private func cancel() {
        run += 1
        task?.cancel()
        task = nil
    }

    private func save() {
        let sites = machine.watchedSites(from: candidates)
        if sites != watched { watched = sites }
        guard let defaults = model?.prefs.defaults, let data = try? JSONEncoder().encode(machine.proofs),
              data != defaults.data(forKey: Self.proofsKey) else { return }
        defaults.set(data, forKey: Self.proofsKey)
    }

    private func schedule() {
        timer?.invalidate()
        timer = nil
        guard isLive, let next = machine.nextWake else { return }
        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        // A long wait may run late, so macOS can join it with other work.
        timer.tolerance = min(StrategyWatch.Timing.tolerance, max(1, next.timeIntervalSinceNow / 6))
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // MARK: - The real network

    private func realProbe() -> Probe {
        Probe(open: { urls, port in
            await withTaskGroup(of: (Int, Bool).self) { group in
                for (i, url) in urls.enumerated() {
                    group.addTask { (i, await SiteCheck.fetch(url, socksPort: port, retry: true).isOK) }
                }
                var out = [Bool](repeating: false, count: urls.count)
                for await (i, ok) in group { out[i] = ok }
                return out
            }
        }, isOnline: {
            guard let url = URL(string: "https://\(BlockCheck.unblockedHost)") else { return false }
            return await SiteCheck.fetch(url, socksPort: nil).isOK
        }, diagnose: { [weak self] host in
            await BlockCheck.diagnose(host: host, opensDirectly: false, plainPort: PlainHTTP.port(of: self?.addresses[host]))
        }, scan: { [weak self] urls in
            await self?.scan(urls) ?? []
        }, notify: { notice in
            Notifier.post(title: notice.title, body: notice.message, id: Notifier.watchID)
        }, withdraw: {
            Notifier.withdraw(id: Notifier.watchID)
        })
    }

    private func scan(_ urls: [URL]) async -> [Trial] {
        guard let model else { return [] }
        scanner.start(urls: urls, strategies: model.savedStrategies)
        while scanner.isRunning, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(250)) }
        let trials = Task.isCancelled ? [] : scanner.trials
        scanner.reset()
        return trials
    }
}

extension AppModel {
    /// Find a Strategy set to a thorough scan of the sites that stopped opening.
    func openFinder(for sites: [String], depth: ScanDepth) {
        let known = Set(SiteCheck.urls(from: prefs.finderSites).compactMap { $0.host?.lowercased() })
        let missing = sites.filter { !known.contains($0) }
        // Keep the sites the person already saved there.
        if !missing.isEmpty { prefs.finderSites = (missing + [prefs.finderSites]).joined(separator: "\n") }
        finderDepth = depth
        openFinder()
    }
}
