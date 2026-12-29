import Foundation

/// What a problem report says, as plain values, and the text made from them.
/// The text is always in English, because the developer reads it. Everything
/// that can hold a name goes through ReportRedactor; lists appear only as counts.
public struct ProblemReport: Sendable {
    public static let logLines = 30
    public static let errorLines = 20
    private static let lineLength = 300

    public struct Strategy: Sendable {
        /// A built-in strategy's id; nil for one the person made.
        public var builtIn: String?
        public var flags: [String]

        public init(builtIn: String? = nil, flags: [String]) {
            self.builtIn = builtIn
            self.flags = flags
        }
    }

    public enum Outcome: Sendable {
        case opened(status: Int, milliseconds: Int)
        /// What the app showed, in its own language.
        case failed(String)
    }

    public struct Check: Sendable {
        public var address: String
        /// nil: it was not opened that way.
        public var direct: Outcome?
        public var throughBypass: Outcome?
        /// dns, ip, dpi, or none.
        public var block: String?

        public init(address: String, direct: Outcome? = nil, throughBypass: Outcome? = nil, block: String? = nil) {
            self.address = address
            self.direct = direct
            self.throughBypass = throughBypass
            self.block = block
        }
    }

    public struct Scan: Sendable {
        /// "quick" or "thorough".
        public var depth: String
        /// "finished", "stopped", or "running".
        public var end: String
        public var sites: Int
        /// How many sites opened without the bypass.
        public var openDirectly: Int
        /// The kind of block of each site.
        public var blocks: [String]
        public var trials: [Trial]

        public init(depth: String, end: String, sites: Int, openDirectly: Int, blocks: [String], trials: [Trial]) {
            self.depth = depth
            self.end = end
            self.sites = sites
            self.openDirectly = openDirectly
            self.blocks = blocks
            self.trials = trials
        }
    }

    /// A label and its text.
    public struct Fact: Sendable {
        var label: String
        var text: String

        public init(_ label: String, _ text: String) {
            self.label = label
            self.text = text
        }
    }

    /// About the app and the Mac, made only of fixed words and numbers.
    public var system: [Fact] = []
    public var state = ""
    /// Messages from the app, macOS, or tpws: these can hold names.
    public var failures: [Fact] = []
    public var strategy = Strategy(flags: [])
    /// How tpws was last started, as the app writes it.
    public var commandLine = ""
    /// Made only of fixed words and numbers.
    public var settings: [Fact] = []
    public var check: Check?
    public var scan: Scan?
    /// The whole log; the report takes the end of it and the last errors.
    public var log: [LogLine] = []
    /// Never shown: what to look for and remove.
    public var known = ReportRedactor.Known()

    public init() {}

    public func text(timeZone: TimeZone = .current) -> String {
        var known = known
        known.sites += [check?.address].compactMap(\.self)
        known.flags.append(strategy.flags)
        var redactor = ReportRedactor(known)
        var out = ["ZapretMac problem report", ""]
        func add(_ facts: [Fact]) { out += facts.map { "\($0.label): \($0.text)" } }

        add(system)
        out.append("")
        add([Fact("Bypass", state)])
        for failure in failures { add([Fact(failure.label, Self.short(redactor.line(failure.text)))]) }
        add([Fact("Strategy", Self.describe(strategy, &redactor))])
        if !commandLine.isEmpty { add([Fact("Last started as", redactor.command(commandLine))]) }
        add(settings)

        out.append("")
        if let check { out += Self.lines(check, &redactor) } else { out.append("Last site check: none since the app opened") }
        if let scan { out += Self.lines(scan, &redactor) } else { out.append("Last strategy scan: none since the app opened") }

        var style = Date.VerbatimFormatStyle(format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)",
                                             timeZone: timeZone, calendar: Calendar(identifier: .gregorian))
        style.locale = Locale(identifier: "en_US_POSIX")
        out += Self.section("Log", log, last: Self.logLines, style, &redactor)
        out += Self.section("Errors in the log", log.filter { $0.kind == .error }, last: Self.errorLines, style, &redactor)
        return out.joined(separator: "\n")
    }

    // MARK: - Parts

    private static func describe(_ strategy: Strategy, _ redactor: inout ReportRedactor) -> String {
        let flags = redactor.flags(strategy.flags)
        return (strategy.builtIn.map { "built-in \($0)" } ?? "custom") + ", " + (flags.isEmpty ? "no flags" : short(flags))
    }

    private static func describe(_ outcome: Outcome, _ redactor: inout ReportRedactor) -> String {
        switch outcome {
        case .opened(let status, let ms): "opened in \(ms) ms (HTTP \(status))"
        case .failed(let reason): "did not open: " + short(redactor.line(reason))
        }
    }

    private static func lines(_ check: Check, _ redactor: inout ReportRedactor) -> [String] {
        var out = ["Last site check: " + redactor.site(check.address)]
        if let direct = check.direct { out.append("  Without the bypass: " + describe(direct, &redactor)) }
        if let bypass = check.throughBypass { out.append("  Through the bypass: " + describe(bypass, &redactor)) }
        if let block = check.block { out.append("  Kind of block: " + block) }
        return out
    }

    private static func lines(_ scan: Scan, _ redactor: inout ReportRedactor) -> [String] {
        var out = ["Last strategy scan: \(scan.depth), \(scan.end)", "  Sites: \(scan.sites), \(scan.openDirectly) opened without the bypass"]
        if !scan.blocks.isEmpty { out.append("  Kind of block: " + scan.blocks.joined(separator: ", ")) }
        var working: [(flags: [String], milliseconds: Int)] = []
        var reasons: [String: Int] = [:]
        for trial in Trial.ranked(scan.trials) {
            switch trial.status {
            case .works(let ms): working.append((trial.arguments, ms))
            case .fails(let reason): reasons[redactor.line(reason), default: 0] += 1
            case .waiting, .testing: break
            }
        }
        let tried = working.count + reasons.values.reduce(0, +)
        out.append("  Strategies: \(tried) of \(scan.trials.count) tried, \(working.count) worked")
        for trial in working.prefix(3) { out.append("  Worked in \(trial.milliseconds) ms: " + short(redactor.flags(trial.flags))) }
        for (reason, count) in reasons.sorted(by: { ($1.value, $0.key) < ($0.value, $1.key) }).prefix(3) {
            out.append("  Failed (\(count)x): " + short(reason))
        }
        return out
    }

    /// The last lines, with repeats folded into the first one.
    private static func section(_ title: String, _ lines: [LogLine], last: Int, _ time: Date.VerbatimFormatStyle,
                                _ redactor: inout ReportRedactor) -> [String] {
        var out: [(date: Date, text: String, count: Int)] = []
        for line in lines.suffix(last) {
            let text = short(redactor.line(line.text))
            if out.last?.text == text { out[out.count - 1].count += 1 } else { out.append((line.date, text, 1)) }
        }
        let shown = out.map { "[\($0.date.formatted(time))] \($0.text)" + ($0.count > 1 ? " (\($0.count)x)" : "") }
        return ["", "\(title) (last \(last) lines):"] + (shown.isEmpty ? ["empty"] : shown)
    }

    /// Cuts only text that is already redacted: half a name would not be found.
    private static func short(_ text: String) -> String {
        text.count > lineLength ? text.prefix(lineLength) + "…" : text
    }
}
