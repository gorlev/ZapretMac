import Foundation

/// Decides when to check that the strategy still opens the watched sites,
/// when a failure is real, and when to tell the person. It does no networking
/// and reads no clock: the app sends it what happened and the time, carries
/// out the actions it returns, and calls `tick` at `nextWake`.
///
/// A check runs: open the sites → wait and open the failed ones again → rule
/// out no internet and a site that does not answer anyone → try the other
/// strategies → report once.
public struct StrategyWatch: Equatable, Sendable {
    public enum Timing {
        /// Between automatic checks.
        public static let interval: TimeInterval = 30 * 60
        /// How much later than planned an automatic check may run.
        public static let tolerance: TimeInterval = 5 * 60
        /// After turning on, changing the strategy, waking, or joining a network.
        public static let settle: TimeInterval = 60
        /// No automatic check starts sooner than this after another check.
        public static let minimumGap: TimeInterval = 5 * 60
        /// Before a failed site is opened again.
        public static let retry: TimeInterval = 20
        /// How long a check waits when a scan or a site check is running.
        public static let postpone: TimeInterval = 2 * 60
        /// How long the answer to a check the person asked for stays.
        public static let answer: TimeInterval = 20
    }

    /// At most this many sites are watched.
    public static let maxSites = 2

    public struct Strategy: Equatable, Sendable {
        public let id: String
        public let name: String
        public let flags: String

        public init(id: String, name: String, arguments: [String]) {
            self.id = id
            self.name = name
            flags = arguments.joined(separator: " ")
        }

        func isSame(as other: Strategy) -> Bool { id == other.id && flags == other.flags }
    }

    /// What the app is doing now.
    public struct Conditions: Equatable, Sendable {
        /// The "watch" setting. Off: only checks the person asks for.
        public var isEnabled: Bool
        public var switchesAutomatically: Bool
        /// The bypass is on.
        public var isOn: Bool
        public var isOnline: Bool
        /// A finder scan or a site check of the person's is running.
        public var isBusy: Bool
        public var isTransparent: Bool
        /// Any text that differs between networks.
        public var network: String
        public var strategy: Strategy

        public init(isEnabled: Bool = true, switchesAutomatically: Bool = false, isOn: Bool = false, isOnline: Bool = true,
                    isBusy: Bool = false, isTransparent: Bool = false, network: String = "", strategy: Strategy) {
            self.isEnabled = isEnabled
            self.switchesAutomatically = switchesAutomatically
            self.isOn = isOn
            self.isOnline = isOnline
            self.isBusy = isBusy
            self.isTransparent = isTransparent
            self.network = network
            self.strategy = strategy
        }

        var canCheck: Bool { isOn && isOnline }
    }

    /// The strategies a site has opened with. Kept between launches.
    public struct Proof: Codable, Equatable, Sendable {
        public let host: String
        public var strategies: [String]
    }

    /// What the person sees.
    public enum Notice: Equatable, Sendable {
        /// The sites stopped opening; another strategy opens them.
        case found(sites: [String], strategy: Strategy)
        /// The sites stopped opening and no saved strategy opens them.
        case nothingFound(sites: [String], kind: BlockKind)
        /// The sites stopped opening; Transparent mode allows no scan.
        case transparent(sites: [String])
        /// The strategy was switched automatically.
        case switched(sites: [String], from: Strategy, to: Strategy)
        // Answers to a check the person asked for.
        case working(sites: [String])
        case neverOpened(sites: [String])
        case nothingToWatch
        case noInternet
        case unreachable(sites: [String])

        /// Something is wrong now.
        public var isOutage: Bool {
            switch self {
            case .found, .nothingFound, .transparent: true
            default: false
            }
        }
    }

    public enum Phase: Equatable, Sendable {
        case idle
        case checking([String])
        /// Waiting to open the failed sites again.
        case waiting([String], until: Date)
        case confirming([String])
        case verifying([String])
        case scanning([String], kind: BlockKind)
    }

    public enum Action: Equatable, Sendable {
        /// Open these sites through the bypass, then call `checked`.
        case check([String])
        /// Open the control site and diagnose these sites, then call `verified`.
        case verify([String])
        /// Try every saved strategy on these sites, then call `scanned`.
        case scan([String])
        /// Stop whatever was asked for before.
        case cancel
        case notify(Notice)
        /// Take the notification back: it is no longer true.
        case withdraw
        case switchTo(Strategy)
    }

    public private(set) var conditions: Conditions
    public private(set) var phase: Phase = .idle
    /// The outage or the automatic switch the person was told about.
    public private(set) var problem: Notice?
    /// The answer to a check the person asked for; it goes away by itself.
    public private(set) var answer: Notice?
    public private(set) var proofs: [Proof]
    /// The person asked for the running check.
    public private(set) var isManual = false
    /// The sites that stopped opening, until they open again.
    public private(set) var outage: [String] = []
    /// The person knows about the outage on this network.
    public private(set) var isReported = false
    /// When the next automatic check may start.
    public private(set) var due: Date?
    private var lastCheck: Date?
    private var answerExpires: Date?
    /// Every site of the running check: a new strategy should open them all.
    private var checkedSites: [String] = []
    private var lastNetwork: String?

    public init(conditions: Conditions, proofs: [Proof] = [], now: Date) {
        self.conditions = conditions
        self.proofs = proofs
        if conditions.isOnline { lastNetwork = conditions.network }
        if watches { due = now.addingTimeInterval(Timing.settle) }
    }

    /// What to show: an answer covers the problem for a moment.
    public var notice: Notice? { answer ?? problem }

    /// When `tick` has something to do.
    public var nextWake: Date? {
        var dates = [answerExpires]
        switch phase {
        case .idle: dates.append(due)
        case .waiting(_, let until): dates.append(until)
        default: break
        }
        return dates.compactMap(\.self).min()
    }

    /// Automatic checks run now.
    private var watches: Bool { conditions.isEnabled && conditions.canCheck }

    private func earliest(_ date: Date) -> Date {
        max(date, lastCheck?.addingTimeInterval(Timing.minimumGap) ?? .distantPast)
    }

    // MARK: - Which sites

    /// The candidates that opened through the bypass before, at most `maxSites`.
    public func watchedSites(from candidates: [String]) -> [String] {
        Array(candidates.filter(hasOpened).prefix(Self.maxSites))
    }

    public func hasOpened(_ host: String) -> Bool { proofs.contains { $0.host == host } }

    private func hasOpened(_ host: String, with strategy: Strategy) -> Bool {
        proofs.first { $0.host == host }?.strategies.contains(strategy.flags) == true
    }

    /// A site opened with this strategy, in a check or a finder scan.
    public mutating func addProof(_ host: String, strategy: Strategy) {
        var proof = Proof(host: host, strategies: [])
        if let i = proofs.firstIndex(where: { $0.host == host }) { proof = proofs.remove(at: i) }
        proof.strategies.removeAll { $0 == strategy.flags }
        proof.strategies = Array((proof.strategies + [strategy.flags]).suffix(8))
        proofs = Array((proofs + [proof]).suffix(20))
    }

    // MARK: - What happened

    public mutating func update(_ new: Conditions, at now: Date) -> [Action] {
        let old = conditions
        let watched = watches
        conditions = new
        let sameNetwork = !new.isOnline || lastNetwork == nil || lastNetwork == new.network
        if new.isOnline { lastNetwork = new.network }

        let changed = !new.strategy.isSame(as: old.strategy) || new.isTransparent != old.isTransparent
        if !new.isOn || changed || (old.isEnabled && !new.isEnabled) {
            let actions = reset()
            due = watches ? earliest(now.addingTimeInterval(Timing.settle)) : nil
            return actions
        }
        var actions: [Action] = []
        if !new.isOnline || !sameNetwork || new.isBusy { actions = interrupt() }
        if !sameNetwork { isReported = false }
        if !watches {
            due = nil
        } else if !watched || !sameNetwork {
            due = earliest(now.addingTimeInterval(Timing.settle))
        } else if !actions.isEmpty {
            due = earliest(now.addingTimeInterval(Timing.postpone))
        }
        return actions
    }

    /// The Mac woke up: its network needs a moment.
    public mutating func woke(at now: Date) -> [Action] {
        let actions = interrupt()
        due = watches ? earliest(now.addingTimeInterval(Timing.settle)) : nil
        return actions
    }

    /// `candidates` are the sites to watch, most important first.
    public mutating func tick(candidates: [String], at now: Date) -> [Action] {
        if let answerExpires, answerExpires <= now { clearAnswer() }
        switch phase {
        case .waiting(let sites, let until) where until <= now:
            phase = .confirming(sites)
            return [.check(sites)]
        case .idle:
            guard watches, let due, due <= now else { return [] }
            if conditions.isBusy {
                self.due = now.addingTimeInterval(Timing.postpone)
                return []
            }
            let sites = watchedSites(from: candidates)
            guard !sites.isEmpty else {
                self.due = now.addingTimeInterval(Timing.interval)
                return []
            }
            return begin(sites)
        default:
            return []
        }
    }

    /// The person asks for a check. It also opens a site that never opened
    /// before, which is how a newly typed one starts being watched.
    public mutating func checkNow(candidates: [String], at now: Date) -> [Action] {
        guard conditions.isOn, !conditions.isBusy else { return [] }
        isManual = true
        clearAnswer()
        guard phase == .idle else { return [] }
        guard conditions.isOnline else {
            finish(at: now, answer: .noInternet)
            return []
        }
        let known = candidates.filter(hasOpened)
        let sites = Array((known + candidates.filter { !known.contains($0) }).prefix(Self.maxSites))
        guard !sites.isEmpty else {
            finish(at: now, answer: .nothingToWatch)
            return []
        }
        return begin(sites)
    }

    private mutating func begin(_ sites: [String]) -> [Action] {
        checkedSites = sites
        phase = .checking(sites)
        return [.check(sites)]
    }

    /// Which of the sites asked for opened through the bypass.
    public mutating func checked(opened: Set<String>, at now: Date) -> [Action] {
        for host in checkedSites where opened.contains(host) { addProof(host, strategy: conditions.strategy) }
        switch phase {
        case .checking(let sites):
            var actions: [Action] = []
            // A site that is no longer watched cannot come back.
            if !outage.isEmpty, outage.allSatisfy({ opened.contains($0) || !sites.contains($0) }) { actions = recovered() }
            let failed = sites.filter { !opened.contains($0) }
            // Only a site this strategy opened before shows that it stopped working.
            let lost = failed.filter { hasOpened($0, with: conditions.strategy) }
            if lost.isEmpty {
                finish(at: now, answer: failed.isEmpty ? .working(sites: sites) : .neverOpened(sites: failed))
            } else if isReported, !isManual {
                finish(at: now)
            } else {
                phase = .waiting(lost, until: now.addingTimeInterval(Timing.retry))
            }
            return actions
        case .confirming(let sites):
            let failed = sites.filter { !opened.contains($0) }
            guard failed.isEmpty else {
                phase = .verifying(failed)
                return [.verify(failed)]
            }
            let actions = recovered()
            finish(at: now, answer: .working(sites: checkedSites))
            return actions
        default:
            return []
        }
    }

    /// `online`: a site no filter blocks opened. `kinds`: each failed site's
    /// diagnosis; an address that does not answer means the site is down or
    /// its address is blocked, and no strategy changes either.
    public mutating func verified(online: Bool, kinds: [String: BlockKind], at now: Date) -> [Action] {
        guard case .verifying(let sites) = phase else { return [] }
        guard online else {
            finish(at: now, answer: .noInternet)
            return []
        }
        let lost = sites.filter { kinds[$0] != .ip }
        guard !lost.isEmpty else {
            finish(at: now, answer: .unreachable(sites: sites))
            return []
        }
        if conditions.isTransparent { return report(.transparent(sites: lost), sites: lost, at: now) }
        phase = .scanning(lost, kind: lost.contains { kinds[$0] == .dns } ? .dns : .dpi)
        return [.scan(checkedSites)]
    }

    /// Every saved strategy was tried on every checked site.
    public mutating func scanned(_ trials: [Trial], at now: Date) -> [Action] {
        guard case .scanning(let lost, let kind) = phase else { return [] }
        func opens(_ trial: Trial, _ sites: [String]) -> Bool {
            sites.allSatisfy { site in trial.sites.contains { $0.site.lowercased() == site && $0.opens } }
        }
        func strategy(_ trial: Trial) -> Strategy { Strategy(id: trial.id, name: trial.name, arguments: trial.arguments) }
        // The strategy works after all: nothing to report, and no new scan
        // until the site has opened again.
        if trials.contains(where: { strategy($0).flags == conditions.strategy.flags && opens($0, lost) }) {
            let actions = recovered()
            outage = lost
            isReported = true
            finish(at: now, answer: .working(sites: lost))
            return actions
        }
        let ranked = Trial.ranked(trials).filter { opens($0, lost) }
        let best = ranked.first { opens($0, checkedSites) }
        guard let choice = best ?? ranked.first else {
            return report(.nothingFound(sites: lost, kind: kind), sites: lost, at: now)
        }
        let next = strategy(choice)
        for host in checkedSites where opens(choice, [host]) { addProof(host, strategy: next) }
        // Never switch by itself to one that breaks another watched site.
        guard conditions.switchesAutomatically, best != nil else {
            return report(.found(sites: lost, strategy: next), sites: lost, at: now)
        }
        let switched = Notice.switched(sites: lost, from: conditions.strategy, to: next)
        conditions.strategy = next
        outage = []
        isReported = false
        problem = switched
        finish(at: now)
        return [.switchTo(next), .notify(switched)]
    }

    /// The person's own site check finished.
    public mutating func siteChecked(_ host: String, opened: Bool, at now: Date) -> [Action] {
        lastCheck = now
        if let due { self.due = earliest(due) }
        guard opened else { return [] }
        addProof(host, strategy: conditions.strategy)
        guard outage.contains(host) else { return [] }
        guard outage != [host] else { return recovered() }
        outage.removeAll { $0 == host }
        return []
    }

    /// Hides the notice. The outage stays reported, so it does not come back.
    public mutating func dismiss() -> [Action] {
        guard answer == nil else { clearAnswer(); return [] }
        problem = nil
        return [.withdraw]
    }

    /// Back to the strategy used before an automatic switch. Its outage counts
    /// as reported, or the next check would switch again.
    public mutating func goBack() -> [Action] {
        guard case .switched(let sites, let from, _) = problem else { return [] }
        conditions.strategy = from
        outage = sites
        isReported = true
        problem = nil
        clearAnswer()
        return [.withdraw, .switchTo(from)]
    }

    // MARK: - Steps

    private mutating func report(_ new: Notice, sites: [String], at now: Date) -> [Action] {
        let isNew = !isReported
        outage = sites
        isReported = true
        problem = new
        finish(at: now)
        return isNew ? [.notify(new)] : []
    }

    /// The reported outage is over.
    private mutating func recovered() -> [Action] {
        let hadOutage = !outage.isEmpty
        outage = []
        isReported = false
        if problem?.isOutage == true { problem = nil }
        return hadOutage ? [.withdraw] : []
    }

    /// Ends the running check. `answer` shows only when the person asked for it.
    private mutating func finish(at now: Date, answer: Notice? = nil) {
        if isManual, let answer {
            self.answer = answer
            answerExpires = now.addingTimeInterval(Timing.answer)
        }
        phase = .idle
        isManual = false
        lastCheck = now
        due = watches ? now.addingTimeInterval(Timing.interval) : nil
    }

    /// Stops the running check without a result.
    private mutating func interrupt() -> [Action] {
        isManual = false
        guard phase != .idle else { return [] }
        phase = .idle
        return [.cancel]
    }

    /// The bypass, the strategy, or the mode changed: nothing known holds.
    private mutating func reset() -> [Action] {
        var actions = interrupt()
        if problem != nil { actions.append(.withdraw) }
        outage = []
        isReported = false
        problem = nil
        clearAnswer()
        return actions
    }

    private mutating func clearAnswer() {
        answer = nil
        answerExpires = nil
    }
}

extension StrategyWatch {
    /// Whether the bypass changes a site's traffic at all: with "My list" only
    /// listed sites and their subdomains, and never an excluded one.
    public static func covers(_ host: String, scope: Scope, include: Set<String>, exclude: Set<String>) -> Bool {
        var name = Substring(host.lowercased())
        var listed = scope == .allSites
        while true {
            if exclude.contains(String(name)) { return false }
            if include.contains(String(name)) { listed = true }
            guard let dot = name.firstIndex(of: ".") else { return listed }
            name = name[name.index(after: dot)...]
        }
    }
}
