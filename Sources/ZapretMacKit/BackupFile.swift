import Foundation

/// Everything a backup holds, as one JSON file. Transparent mode and sharing
/// on the network are left out on purpose: they need approval or open this
/// Mac to others, so importing never changes them.
public struct Backup: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public static let appName = "ZapretMac"
    public static let maxBytes = 8 << 20
    static let maxSites = 200_000
    static let maxStrategies = 1_000
    static let maxSubscriptions = 500

    public var app = Backup.appName
    public var version = Backup.currentVersion
    public var settings: Preferences
    public var strategies: [Strategy]
    public var sites: [Site]
    public var subscriptions: [Subscription]

    public init(settings: Preferences, strategies: [Strategy], sites: [Site], subscriptions: [Subscription]) {
        self.settings = settings
        self.strategies = strategies
        self.sites = sites
        self.subscriptions = subscriptions
    }

    public struct Preferences: Codable, Equatable, Sendable {
        public var port: Int
        /// "preset:<id>" or "custom:<uuid>".
        public var strategy: String
        public var scope: String
        public var systemProxy: Bool
        public var startOnLaunch: Bool
        public var keepInMenuBar: Bool
        public var verboseLog: Bool
        public var autoHostlist: Bool
        public var checkForUpdates: Bool?
        public var testURL: String
        public var finderSites: String
        public var globalShortcut: GlobalShortcut?
        public var accent: String
        public var watchStrategy: Bool?
        public var switchAutomatically: Bool?
        public var watchSites: String?

        public init(port: Int, strategy: String, scope: String, systemProxy: Bool, startOnLaunch: Bool,
                    keepInMenuBar: Bool, verboseLog: Bool, autoHostlist: Bool, checkForUpdates: Bool?,
                    testURL: String, finderSites: String, globalShortcut: GlobalShortcut?, accent: String,
                    watchStrategy: Bool? = nil, switchAutomatically: Bool? = nil, watchSites: String? = nil) {
            self.port = port
            self.strategy = strategy
            self.scope = scope
            self.systemProxy = systemProxy
            self.startOnLaunch = startOnLaunch
            self.keepInMenuBar = keepInMenuBar
            self.verboseLog = verboseLog
            self.autoHostlist = autoHostlist
            self.checkForUpdates = checkForUpdates
            self.testURL = testURL
            self.finderSites = finderSites
            self.globalShortcut = globalShortcut
            self.accent = accent
            self.watchStrategy = watchStrategy
            self.switchAutomatically = switchAutomatically
            self.watchSites = watchSites
        }
    }

    public struct Strategy: Codable, Equatable, Sendable {
        public var id: UUID
        public var name: String
        public var commandLine: String

        public init(id: UUID, name: String, commandLine: String) {
            self.id = id
            self.name = name
            self.commandLine = commandLine
        }
    }

    public struct Site: Codable, Equatable, Sendable {
        public var domain: String
        public var excluded: Bool
        public var enabled: Bool

        public init(domain: String, excluded: Bool, enabled: Bool) {
            self.domain = domain
            self.excluded = excluded
            self.enabled = enabled
        }
    }

    public struct Subscription: Codable, Equatable, Sendable {
        public var url: String
        public var name: String
        public var kind: String
        public var excluded: Bool
        public var enabled: Bool

        public init(url: String, name: String, kind: String, excluded: Bool, enabled: Bool) {
            self.url = url
            self.name = name
            self.kind = kind
            self.excluded = excluded
            self.enabled = enabled
        }
    }

    public enum Failure: Error, Equatable {
        case notBackup
        case newerVersion
        /// A value the app does not accept; the text names it.
        case invalid(String)
    }

    // MARK: - Writing and reading

    public func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// Reads and checks a file. Nothing is returned unless every value is acceptable.
    public static func read(_ data: Data, accents: Set<String>) throws -> Backup {
        struct Header: Decodable { let app: String; let version: Int }
        guard data.count <= maxBytes, let header = try? JSONDecoder().decode(Header.self, from: data),
              header.app == appName, header.version >= 1 else { throw Failure.notBackup }
        guard header.version <= currentVersion else { throw Failure.newerVersion }
        let backup: Backup
        do {
            backup = try JSONDecoder().decode(Backup.self, from: data)
        } catch let error as DecodingError {
            throw Failure.invalid(Self.path(of: error))
        }
        return try backup.validated(accents: accents)
    }

    /// The same backup with sites in their normal form.
    public func validated(accents: Set<String>) throws -> Backup {
        var out = self
        func refuse(_ value: String) -> Failure { .invalid(String(value.prefix(80))) }

        let s = settings
        guard TPWSCommand.isValidPort(s.port) else { throw refuse("port \(s.port)") }
        guard Scope(rawValue: s.scope) != nil else { throw refuse(s.scope) }
        guard accents.contains(s.accent) else { throw refuse(s.accent) }
        guard s.globalShortcut?.isValid ?? true else { throw refuse("globalShortcut") }
        guard Self.isWebText(s.testURL) else { throw refuse(s.testURL) }
        guard Self.isWebText(s.finderSites) else { throw refuse(s.finderSites) }
        guard Self.isWebText(s.watchSites ?? "") else { throw refuse(s.watchSites ?? "") }

        guard strategies.count <= Self.maxStrategies else { throw refuse("strategies") }
        var ids = Set<UUID>()
        for strategy in strategies {
            guard ids.insert(strategy.id).inserted, Self.isAcceptable(strategy) else { throw refuse(strategy.name) }
        }
        guard resolves(s.strategy) else { throw refuse(s.strategy) }

        guard sites.count <= Self.maxSites else { throw refuse("sites") }
        out.sites = try sites.map { site in
            guard site.domain.count <= 253,
                  let domain = IPRanges.normalize(site.domain) ?? Domains.normalize(site.domain) else {
                throw refuse(site.domain)
            }
            return Site(domain: domain, excluded: site.excluded, enabled: site.enabled)
        }

        guard subscriptions.count <= Self.maxSubscriptions else { throw refuse("subscriptions") }
        for subscription in subscriptions {
            guard Self.isAcceptable(subscription) else { throw refuse(subscription.url) }
        }
        return out
    }

    /// What can be written from the app's data: leaves out strategies and
    /// lists an import would refuse, and says how many.
    public func exportable() -> (backup: Backup, leftOut: Int) {
        var out = self
        out.strategies = strategies.filter(Self.isAcceptable)
        out.subscriptions = subscriptions.filter(Self.isAcceptable)
        out.sites = sites.filter { IPRanges.normalize($0.domain) != nil || Domains.normalize($0.domain) != nil }
        if !out.resolves(out.settings.strategy) { out.settings.strategy = "preset:\(Preset.defaultID)" }
        if !Self.isWebText(out.settings.testURL) { out.settings.testURL = "https://discord.com" }
        if !Self.isWebText(out.settings.finderSites) { out.settings.finderSites = out.settings.testURL }
        if !Self.isWebText(out.settings.watchSites ?? "") { out.settings.watchSites = nil }
        let leftOut = strategies.count - out.strategies.count + subscriptions.count - out.subscriptions.count
            + sites.count - out.sites.count
        return (out, leftOut)
    }

    /// A strategy choice that points at a built-in preset or a strategy in this file.
    func resolves(_ selection: String) -> Bool {
        if selection.hasPrefix("preset:") { return Preset.with(id: String(selection.dropFirst(7))) != nil }
        return strategies.contains { "custom:\($0.id.uuidString)" == selection }
    }

    // MARK: - Rules

    /// Addresses typed for Check Site and Find a Strategy: web addresses or
    /// host names, never another scheme.
    static func isWebText(_ text: String) -> Bool {
        guard text.count <= 4_000, !text.unicodeScalars.contains(where: { $0.value < 32 && !"\n\r\t".unicodeScalars.contains($0) })
        else { return false }
        return Domains.pieces(text).allSatisfy { piece in
            guard let range = piece.range(of: "://") else { return true }
            return ["http", "https"].contains(piece[..<range.lowerBound].lowercased())
        }
    }

    static func isAcceptable(_ subscription: Subscription) -> Bool {
        guard subscription.url.count <= 2_000, subscription.name.count <= 200,
              ListKind(rawValue: subscription.kind) != nil,
              let url = SiteListSubscription.url(from: subscription.url) else { return false }
        return url.scheme?.lowercased() == "https" && url.absoluteString == subscription.url
    }

    static func isAcceptable(_ strategy: Strategy) -> Bool {
        guard strategy.name.count <= 200, strategy.commandLine.count <= 4_000,
              !strategy.commandLine.contains(where: \.isNewline) else { return false }
        return hasOnlyTrafficFlags(StrategyOptions(commandLine: strategy.commandLine).arguments)
    }

    /// tpws flags that only change or choose traffic. Flags that open ports,
    /// pick addresses or users, or read and write files are refused, so a
    /// shared file cannot do any of that.
    private static let valueFlags: Set<String> = [
        "hostspell", "hostpad", "split-http-req", "split-tls", "split-pos", "oob-data", "tlsrec", "tlsrec-pos",
        "tamper-start", "tamper-cutoff", "filter-l3", "filter-tcp", "filter-l7", "mss",
        "hostlist-domains", "hostlist-exclude-domains", "ipset-ip", "ipset-exclude-ip",
    ]
    private static let plainFlags: Set<String> = [
        "hostcase", "hostdot", "hostnospace", "domcase", "split-any-protocol", "disorder", "oob", "methodspace",
        "methodeol", "hosttab", "unixeol", "new", "skip", "comment", "fix-seg", "skip-nodelay", "nosplice",
    ]

    static func hasOnlyTrafficFlags(_ arguments: [String]) -> Bool {
        var takesNext = false
        for argument in arguments {
            if takesNext { takesNext = false; continue }
            guard argument.hasPrefix("--") else { return false }
            let parts = argument.dropFirst(2).split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let name = String(parts.first ?? "")
            if valueFlags.contains(name) {
                takesNext = parts.count == 1
            } else if !plainFlags.contains(name) {
                return false
            }
        }
        return !takesNext
    }

    private static func path(of error: DecodingError) -> String {
        let context: DecodingError.Context
        var last: String?
        switch error {
        case .keyNotFound(let key, let c): context = c; last = key.stringValue
        case .typeMismatch(_, let c), .valueNotFound(_, let c), .dataCorrupted(let c): context = c
        @unknown default: return "JSON"
        }
        var names = context.codingPath.map { $0.intValue.map(String.init) ?? $0.stringValue }
        if let last { names.append(last) }
        return names.joined(separator: ".")
    }
}
