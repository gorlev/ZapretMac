import Foundation

/// Takes site names, addresses, Wi-Fi names, file paths, and the names of the
/// person and the Mac out of the text of a problem report. The same name gets the
/// same placeholder in one report (site-1, ip-1, wifi-1), so what belongs together
/// can still be seen.
/// When a word could be a name, it goes: a report that says less is still useful.
///
/// Every find is first swapped for one private-use character (a "mark"), so no
/// later rule can match inside it. The marks become placeholders at the very end.
public struct ReportRedactor {
    private enum Kind: String {
        case site, ip, wifi
        /// A name the person gave to something in the app or on the Mac.
        case name
        case user, computer
    }

    /// What to look for and remove, whatever it looks like.
    public struct Known: Sendable {
        /// Anything the person typed or opened: names, addresses, whole URLs, or
        /// several with spaces between.
        public var sites: [String] = []
        public var wifi: [String] = []
        /// Names given to strategies, lists, networks, and network services.
        public var names: [String] = []
        /// The account name and the full name.
        public var users: [String] = []
        public var computers: [String] = []
        /// Every strategy, for the names in its flags.
        public var flags: [[String]] = []
        /// ZapretMac's own folders: their paths may hold spaces.
        public var folders: [String] = []
        public var home = ""

        public init() {}
    }

    private enum Mark: Hashable {
        /// Text that is safe to show.
        case keep(String)
        /// A name, as it was written.
        case hide(Kind, String)
    }

    private var marks: [Mark] = []
    private var indexOf: [Mark: Int] = [:]
    private var placeholders: [String: String] = [:]
    private var counts: [Kind: Int] = [:]
    /// The person's own names, the longest first.
    private let known: [(text: String, folded: String, kind: Kind)]

    private let folders: [String]
    private let home: String

    public init(_ names: Known = Known()) {
        var hosts = Set<String>()
        for entry in names.sites + names.flags.flatMap(Self.names(inFlags:)) {
            for piece in Self.clean(entry).split(whereSeparator: { $0.isWhitespace || ",;".contains($0) }).map(String.init) {
                hosts.insert(Self.host(of: piece).name)
            }
        }
        // "Ada Kaya" is also "Ada's MacBook": each part of a full name counts.
        let users = names.users.map(Self.clean)
        let parts = users.flatMap { $0.split(whereSeparator: \.isWhitespace).map(String.init) }.filter { $0.count > 1 }
        // A name in two groups keeps the first one's kind.
        var kinds: [String: Kind] = [:]
        func add(_ list: [String], _ kind: Kind) {
            for name in list where !name.isEmpty && kinds[name] == nil { kinds[name] = kind }
        }
        add(names.wifi.map(Self.clean), .wifi)
        add(names.computers.map(Self.clean), .computer)
        add(users + parts, .user)
        add(names.names.map(Self.clean).filter { !Self.commonNames.contains($0) }, .name)
        for host in hosts where !Self.local.contains(host) { add([host], Self.kind(of: host)) }
        known = kinds.map { (text: $0.key, folded: Self.fold($0.key), kind: $0.value) }
            .sorted { ($0.text.count, $0.text) > ($1.text.count, $1.text) }
        folders = names.folders.map(Self.clean).filter { $0.count > 1 }.sorted { $0.count > $1.count }
        home = Self.clean(names.home)
    }

    // MARK: - What a report uses

    /// A line of a log, or an error message.
    public mutating func line(_ raw: String) -> String {
        var text = Self.clean(raw)
        cutPacketBytes(&text)
        if text.hasPrefix("$ "), text.contains("--") { return "$ " + command(text) }
        hideFolders(&text)
        hideKnown(&text)
        hideLinks(&text)
        hideIPv6(&text)
        hideFiles(&text)
        hideHostFields(&text)
        hideDottedNames(&text)
        hideOtherPaths(&text)
        // Long codes: hashes, tokens, base64.
        replace(#"[A-Za-z0-9+_=-]{32,}"#, in: &text) { $0.keep($1[0].contains("[") ? $1[0] : "[removed]") }
        return finish(text)
    }

    /// A whole tpws command line, as the app writes it: an argument with a space
    /// in it has single quotes around it.
    public mutating func command(_ text: String) -> String {
        let text = Self.clean(text)
        guard let first = text.range(of: #"(?<=\s)'?--"#, options: .regularExpression) else { return "tpws" }
        var arguments: [String] = []
        var rest = text[first.lowerBound...]
        while !rest.isEmpty {
            let next = rest.dropFirst().range(of: #"\s+(?='?--)"#, options: .regularExpression)
            let piece = String(rest[..<(next?.lowerBound ?? rest.endIndex)]).trimmingCharacters(in: .whitespaces)
            if piece.count > 1, piece.hasPrefix("'"), piece.hasSuffix("'") {
                arguments.append(String(piece.dropFirst().dropLast()))
            } else {
                arguments += piece.split(separator: " ").map(String.init)
            }
            rest = next.map { rest[$0.upperBound...] } ?? ""
        }
        return "tpws " + flags(arguments)
    }

    /// tpws flags, one string per flag. Only flags tpws has are shown, and only
    /// values that are positions, numbers, or protocols.
    public mutating func flags(_ arguments: [String]) -> String {
        var out: [String] = []
        /// A flag that may take the next word as its value (`--split-pos 2`).
        var open: String?
        for argument in arguments.map(Self.clean) {
            guard argument.hasPrefix("--") else {
                out.append(value(argument, of: open ?? ""))
                open = nil
                continue
            }
            let parts = argument.dropFirst(2).split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            let name = parts[0]
            if argument == "--" || Self.helperFlags.contains(argument) {
                out.append(argument)
            } else if !Self.flagNames.contains(name) {
                out.append("--[unknown flag]")
            } else if parts.count == 2 {
                out.append("--\(name)=\(value(parts[1], of: name))")
            } else {
                out.append("--\(name)")
            }
            open = parts.count == 2 ? nil : name
        }
        return finish(out.joined(separator: " "))
    }

    /// The placeholder for one address the person typed.
    public mutating func site(_ address: String) -> String {
        finish(hide(Self.host(of: Self.clean(address)).name))
    }

    // MARK: - Rules, in the order they run

    /// tpws prints the first bytes of a packet, in hex and as text: "16 03 01 : ...".
    /// They can hold the site name, whole or cut in two.
    private mutating func cutPacketBytes(_ text: inout String) {
        replace(#"(^|[:\s])\s*(?:[0-9A-F]{2} )+(?:\.\.\. )?: .*$"#, in: &text) { $1[1] + " " + $0.keep("[packet bytes removed]") }
    }

    /// Paths that may hold spaces: ZapretMac's own folders, then anything in a
    /// home folder or on another disk, up to a quote, a colon, or the end.
    private mutating func hideFolders(_ text: inout String) {
        for folder in folders where text.contains(folder) {
            let word = NSRegularExpression.escapedPattern(for: folder)
            replace(word + #"(?![\p{L}\p{N}])[^\s'"“”‘’,;:)\]]*"#, in: &text) { $0.file($1[0]) }
        }
        let homes = [#"~"#, #"/Users"#, #"/Volumes"#] + (home.count > 1 ? [NSRegularExpression.escapedPattern(for: home)] : [])
        let end = #"(?=:\s|['"“”‘’)](?=[\s.,;:)]|$)|$)"#
        replace("(?:\(homes.joined(separator: "|")))/.*?\(end)", in: &text, ignoringCase: true) { $0.file($1[0]) }
    }

    private mutating func hideKnown(_ text: inout String) {
        let folded = Self.fold(text)
        for (name, plain, kind) in known where folded.contains(plain) {
            // Short names only as whole words, or "on" would match in "connection".
            let word = Self.anySpelling(of: name)
            let pattern = name.count >= 5 ? word : #"(?<![\p{L}\p{N}])"# + word + #"(?![\p{L}\p{N}])"#
            replace(pattern, in: &text, ignoringCase: true) { $0.mark(.hide(kind, $1[0])) }
        }
        // The rest of a longer word around a known name goes with it.
        replace("\(Self.label)*\(Self.markClass)\(Self.label)*", in: &text) { me, match in
            match[0].unicodeScalars.count == 1 ? match[0] : me.hide(match[0], as: me.owner(in: match[0]))
        }
        // And what follows it: a port, a path, a query.
        replace("(\(Self.markClass))\\.?(?::\\d+)?[/?#]\\S*", in: &text) { $1[1] }
    }

    private mutating func hideLinks(_ text: inout String) {
        replace(#"(\p{L}[\p{L}\p{N}+.-]*):/{2,}(\S+?)([)\]>'"’”,.;:]*(?=\s|$))"#, in: &text) { me, match in
            if match[1].lowercased() == "file" { return me.file(match[2]) + match[3] }
            let (name, port) = Self.host(of: match[2])
            let rest = match[2].contains(where: { "/?#".contains($0) }) ? "/…" : ""
            return me.keep(match[1].lowercased() + "://") + me.hide(name) + me.port(port) + me.keep(rest) + match[3]
        }
        replace(#"\S+@\S+\.\S+"#, in: &text) { me, _ in me.keep("[removed]") }
    }

    private mutating func hideFiles(_ text: inout String) {
        // A quote or bracket ends a path only when no more of the path follows it.
        let path = #"(?:[^\s'"“”‘’\])]|['"“”‘’\])](?=[^\s.,;:)]))"#
        replace("(?<![\\p{L}\\p{N}])@?[~.]*/\(path)+", in: &text) { $0.file($1[0]) }
    }

    /// Runs last: what still looks like a path, a query, or an id.
    private mutating func hideOtherPaths(_ text: inout String) {
        replace(#"[^\s'"/]+/[^\s'"/]+/[^\s'"]*"#, in: &text) { me, _ in me.keep("[path]") }
        replace(#"[^\s'"]+\?[^\s'"]*=[^\s'"]*"#, in: &text) { me, _ in me.keep("[removed]") }
        // A name without dots, with a port and a path.
        replace(#"([\p{L}\p{N}_-]*\p{L}[\p{L}\p{N}_-]*):\d+/\S*"#, in: &text) { $0.hide($1[1]) }
        replace(#"[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}"#, in: &text) { me, _ in me.keep("[id]") }
    }

    /// Where tpws prints a site name, whatever it looks like: a name
    /// on a home or office network has no dots.
    private mutating func hideHostFields(_ text: inout String) {
        for pattern in Self.hostFields {
            replace(pattern, in: &text) { me, match in
                match[1] + match[2].components(separatedBy: ", ").map { me.hide($0) }.joined(separator: ", ") + match[3]
            }
        }
    }

    private mutating func hideIPv6(_ text: inout String) {
        // IPv6: anything of hex digits with two colons, except a time.
        replace(#"\[?([0-9A-Fa-f.]*:[0-9A-Fa-f.]*:[0-9A-Fa-f.:]*)(?:%[\p{L}\p{N}_.-]+)?(?:/\d{1,3})?(?:\]?:(\d+)|\])?[\p{L}\p{N}]*"#, in: &text) { me, match in
            if Self.matches(match[1], #"([01]?\d|2[0-3]):[0-5]\d:[0-5]\d"#) { return match[0] }
            // "0:123: execution error", from a script.
            if Self.matches(match[1], #"\d+:\d+:"#) { return match[0] }
            if Self.constants.contains(match[1].lowercased()) { return me.keep(match[0]) }
            return me.hide(match[1]) + me.port(match[2])
        }
    }

    private mutating func hideDottedNames(_ text: inout String) {
        // IPv4 addresses and site names: words with dots inside.
        let name = "(?:\\*\\.)?\(Self.label)+(?:(?:[.。．｡]|%2[Ee])+\(Self.label)+)+"
        replace("(\(name))(\\.(?=[:/?#]))?(?::(\\d+))?([/?#]\\S*)?", in: &text) { me, match in
            let word = me.written(match[1])
            if Self.files.contains(word.lowercased()) { return me.keep(word) }
            if match[4].isEmpty, Self.constants.contains(word.lowercased()) { return me.keep(me.written(match[0])) }
            // A version or a duration: "1.3".
            if match[4].isEmpty, Self.matches(word, #"\d+\.\d+"#) { return match[0] }
            return me.hide(match[1]) + me.port(match[3])
        }
    }

    // MARK: - Pieces

    private mutating func value(_ value: String, of flag: String) -> String {
        if value.isEmpty { return "" }
        if Self.nameFlags.contains(flag) {
            let names = value.split(separator: ",").map(String.init)
            let more = names.count > 8 ? ",[\(names.count - 8) more]" : ""
            return names.prefix(8).map { hide($0) }.joined(separator: ",") + more
        }
        // --debug takes a level or a file.
        if flag == "debug", Self.matches(value, #"\d"#) { return value }
        if Self.fileFlags.contains(flag) { return file(value) }
        let isSafe = value.components(separatedBy: ",").allSatisfy { Self.matches($0, Self.safeValue) }
        return isSafe && flag != "comment" ? value : "[removed]"
    }

    /// Only the names of Zapret's own files stay.
    private mutating func file(_ path: String) -> String {
        let last = written(path).split(separator: "/").last.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "@.,;:)")) } ?? ""
        return keep(Self.files.contains(last) ? last : "[file]")
    }

    /// Only the usual ports say nothing about the site.
    private mutating func port(_ port: String) -> String {
        port.isEmpty ? "" : keep(["80", "443"].contains(port) ? ":" + port : ":port")
    }

    /// The person or the Mac, when one of their names is in the text.
    private func owner(in text: String) -> Kind? {
        for scalar in text.unicodeScalars where Self.isMark(scalar) {
            if case .hide(let kind, _) = marks[Int(scalar.value - Self.firstMark)], [.user, .computer].contains(kind) { return kind }
        }
        return nil
    }

    private mutating func hide(_ name: String, as kind: Kind? = nil) -> String {
        // Already done.
        if name.unicodeScalars.count == 1, let scalar = name.unicodeScalars.first, Self.isMark(scalar) { return name }
        let name = written(name)
        if name.isEmpty { return "" }
        if Self.constants.contains(name.lowercased()) { return keep(name) }
        return mark(.hide(kind ?? Self.kind(of: name), name))
    }

    private mutating func keep(_ text: String) -> String {
        text.isEmpty ? "" : mark(.keep(finish(text)))
    }

    private mutating func mark(_ mark: Mark) -> String {
        let index = indexOf[mark] ?? marks.count
        if index == marks.count {
            marks.append(mark)
            indexOf[mark] = index
        }
        // More than a report can hold: say nothing rather than run out of marks.
        guard let scalar = Unicode.Scalar(Self.firstMark + UInt32(index)), Self.isMark(scalar) else { return "" }
        return String(Character(scalar))
    }

    /// The text with every mark as it was written.
    private func written(_ text: String) -> String {
        expand(text) { mark in
            switch mark {
            case .keep(let text), .hide(_, let text): text
            }
        }
    }

    /// The text with every mark as the report shows it.
    private mutating func finish(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            guard Self.isMark(scalar) else {
                out.append(scalar)
                continue
            }
            switch marks[Int(scalar.value - Self.firstMark)] {
            case .keep(let text): out.append(contentsOf: text.unicodeScalars)
            case .hide(let kind, let name): out.append(contentsOf: placeholder(kind, name).unicodeScalars)
            }
        }
        return String(out)
    }

    private func expand(_ text: String, _ show: (Mark) -> String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if Self.isMark(scalar) {
                out.append(contentsOf: show(marks[Int(scalar.value - Self.firstMark)]).unicodeScalars)
            } else {
                out.append(scalar)
            }
        }
        return String(out)
    }

    private mutating func placeholder(_ kind: Kind, _ name: String) -> String {
        // One person, one Mac: every form of the name is the same.
        if [.user, .computer].contains(kind) { return "[\(kind.rawValue)]" }
        var key = name.lowercased()
        if [.site, .ip].contains(kind) {
            for dot in ["。", "．", "｡", "%2e"] { key = key.replacingOccurrences(of: dot, with: ".") }
            if let zone = key.firstIndex(of: "%") { key = String(key[..<zone]) }
            if key.hasPrefix("*.") { key.removeFirst(2) }
            key = key.trimmingCharacters(in: CharacterSet(charactersIn: ".[]"))
        }
        key = "\(kind.rawValue) \(key)"
        if let old = placeholders[key] { return old }
        counts[kind, default: 0] += 1
        let new = "\(kind.rawValue)-\(counts[kind, default: 0])"
        placeholders[key] = new
        return new
    }

    /// Replaces every match. `match[0]` is all of it; a group that is missing is "".
    private mutating func replace(_ pattern: String, in text: inout String, ignoringCase: Bool = false,
                                  _ make: (inout Self, [String]) -> String) {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: ignoringCase ? .caseInsensitive : []) else {
            // A rule that cannot run must not let anything through.
            text = "[removed]"
            return
        }
        let whole = text as NSString
        var out = ""
        var end = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: whole.length)) {
            let groups = (0..<match.numberOfRanges).map { i in
                match.range(at: i).location == NSNotFound ? "" : whole.substring(with: match.range(at: i))
            }
            out += whole.substring(with: NSRange(location: end, length: match.range.location - end)) + make(&self, groups)
            end = match.range.location + match.range.length
        }
        guard end > 0 else { return }
        text = out + whole.substring(from: end)
    }

    // MARK: - Reading words

    /// Lowercase and without accents. The dotless ı has no accent to lose, so it is named.
    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).replacingOccurrences(of: "ı", with: "i")
    }

    /// A pattern for a name with or without its accents: "Yılmaz" is also "YILMAZ" and "yilmaz".
    private static func anySpelling(of name: String) -> String {
        name.map { character in
            let plain = fold(String(character))
            let forms = Set([String(character), plain] + (spellings[plain] ?? []))
            return forms.count == 1 ? NSRegularExpression.escapedPattern(for: plain)
                : "(?:" + forms.sorted().map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|") + ")"
        }.joined()
    }

    /// Letters people often type without their accent, and the Turkish i, which
    /// changes case in its own way.
    private static let spellings: [String: [String]] = [
        "i": ["i", "ı", "I", "İ"], "s": ["ş"], "g": ["ğ"], "c": ["ç"], "o": ["ö"], "u": ["ü"],
    ]

    /// One line, in one Unicode form, without invisible characters and without marks.
    private static func clean(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.precomposedStringWithCanonicalMapping.unicodeScalars where !isMark(scalar) {
            switch scalar.properties.generalCategory {
            case .format: continue
            case .control, .lineSeparator, .paragraphSeparator: out.append(" ")
            default: out.append(scalar)
            }
        }
        return String(out).trimmingCharacters(in: .whitespaces)
    }

    /// The host and port in an address, with or without a scheme.
    private static func host(of address: String) -> (name: String, port: String) {
        var rest = Substring(address)
        if let scheme = rest.range(of: "://") { rest = rest[scheme.upperBound...] }
        // A range like 10.0.0.0/8 has its size after the slash.
        if let end = rest.firstIndex(where: { "/?#\\".contains($0) }) { rest = rest[..<end] }
        if let user = rest.lastIndex(of: "@") { rest = rest[rest.index(after: user)...] }
        if rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
            let after = rest[rest.index(after: close)...]
            return (String(rest[rest.index(after: rest.startIndex)..<close]), after.hasPrefix(":") ? String(after.dropFirst()) : "")
        }
        let parts = rest.split(separator: ":", omittingEmptySubsequences: false)
        return parts.count == 2 ? (String(parts[0]), String(parts[1])) : (String(rest), "")
    }

    private static func names(inFlags arguments: [String]) -> [String] {
        var out: [String] = []
        for (index, argument) in arguments.enumerated() where argument.hasPrefix("--") {
            let parts = argument.dropFirst(2).split(separator: "=", maxSplits: 1).map(String.init)
            guard let flag = parts.first, nameFlags.contains(flag) else { continue }
            if parts.count == 2 { out.append(parts[1]) } else if index + 1 < arguments.count { out.append(arguments[index + 1]) }
        }
        return out
    }

    private static func kind(of name: String) -> Kind {
        matches(name, #"\[?[0-9A-Fa-f.]*:[0-9A-Fa-f.]*:[0-9A-Fa-f.:]*(%.*)?\]?(/\d+)?|\d+(\.\d+){2,}(/\d+)?"#) ? .ip : .site
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: "^(?:\(pattern))$", options: .regularExpression) != nil
    }

    private static let firstMark: UInt32 = 0xF0000
    private static func isMark(_ scalar: Unicode.Scalar) -> Bool { (firstMark...0xFFFFD).contains(scalar.value) }
    private static let markClass = #"[\x{F0000}-\x{FFFFD}]"#
    /// A character of a site name's part, in any script; emoji names exist too.
    private static let label = #"[\p{L}\p{M}\p{N}\p{So}_\-\x{F0000}-\x{FFFFD}]"#

    // MARK: - What may stay

    /// The Mac itself; a person's own list never hides it.
    private static let local: Set<String> = ["127.0.0.1", "0.0.0.0", "::1", "::", "localhost"]
    /// The same on every Mac: itself, and the DNS providers the app offers.
    private static let constants: Set<String> = local.union(DNSProvider.allCases.flatMap {
        $0.serverAddresses + [$0.serverURL.host() ?? ""]
    })
    /// What macOS calls its network services.
    private static let commonNames: Set<String> = ["Wi-Fi", "Ethernet", "Thunderbolt Bridge"]
    /// The files ZapretMac itself makes.
    private static let files: Set<String> = [
        "hostlist.txt", "hostlist-exclude.txt", "ipset.txt", "ipset-exclude.txt", "hostlist-auto.txt", "tpws.pid", "tpws",
    ]
    /// What the helper adds in Transparent mode; the port is checked like any other.
    private static let helperFlags = Set(HelperInfo.fixedTPWSArguments(port: 0))

    /// Before the name, the name, after it.
    private static let hostFields = [
        #"(hostname=')([^']+)(')"#,
        #"((?<!_)hostname(?: cached)?(?: \(is_ip=\d+\))?: )(?!out of memory)(\S+)()"#,
        #"(for hostname )(\S+)()"#,
        #"((?:hostlist|ipset) check for )(?!profile \d)(\S+)( :)"#,
        #"(auto hostlist \(profile \d+\) : )(?!NOT adding |adding |rechecking |fail threshold )(\S+)( :)"#,
        #"((?:NOT adding|rechecking) )(\S+)()"#,
        #"(\badding )(\S+)( to (?!host name))"#,
        #"(mismatch : )(\S+)( != )"#,
        #"( != )(\S+)()"#,
        #"(socks_state !!! \()(.+)(\))"#,
        #"((?:bad ip or subnet|bad bind addr|interface name not found) : )(.+)()"#,
    ]

    /// Flags whose value is a list of names or addresses.
    private static let nameFlags: Set<String> = [
        "hostlist-domains", "hostlist-exclude-domains", "ipset-ip", "ipset-exclude-ip", "connect-bind-addr", "bind-addr",
    ]
    private static let fileFlags: Set<String> = [
        "hostlist", "hostlist-exclude", "hostlist-auto", "hostlist-auto-debug", "ipset", "ipset-exclude", "debug", "pidfile",
    ]
    private static let flagNames: Set<String> = nameFlags.union(fileFlags).union([
        "socks", "port", "debug-level", "new", "skip", "comment", "maxconn", "maxfiles", "max-orphan-time",
        "ipcache-lifetime", "ipcache-hostname", "hostcase", "hostspell", "hostdot", "hostnospace", "hostpad", "domcase",
        "split-http-req", "split-tls", "split-pos", "split-any-protocol", "disorder", "oob", "oob-data", "methodspace",
        "methodeol", "hosttab", "unixeol", "tlsrec", "tlsrec-pos", "local-rcvbuf", "local-sndbuf", "remote-rcvbuf",
        "remote-sndbuf", "no-resolve", "resolver-threads", "skip-nodelay", "tamper-start", "tamper-cutoff",
        "filter-l3", "filter-tcp", "filter-l7", "local-tcp-user-timeout", "remote-tcp-user-timeout",
        "hostlist-auto-fail-threshold", "hostlist-auto-fail-time", "hostlist-auto-retrans-threshold",
    ])
    /// One item of a value: "midsld", "sniext+1", "443", "80-90", "n2", "0x01", "tls".
    private static let safeValue = #"(?i)(?:host|endhost|sld|midsld|endsld|method|sniext)?(?:[+-]?\d{1,10})?|[ns]\d{1,9}|~?\d{0,5}-\d{0,5}|~\d{1,5}|0x[0-9a-f]{1,2}|http|tls|unknown|ipv4|ipv6|[!-~]"#
}
