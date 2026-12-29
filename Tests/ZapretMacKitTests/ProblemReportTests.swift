import Foundation
import Testing
@testable import ZapretMacKit

private func expect(_ got: String, _ want: String, at place: SourceLocation = #_sourceLocation) {
    #expect(got == want, sourceLocation: place)
}

/// One line in a report of its own.
private func one(_ text: String, sites: [String] = [], wifi: [String] = [], flags: [[String]] = [],
                 _ more: (inout ReportRedactor.Known) -> Void = { _ in }) -> String {
    var known = ReportRedactor.Known()
    known.sites = sites
    known.wifi = wifi
    known.flags = flags
    more(&known)
    var redactor = ReportRedactor(known)
    return redactor.line(text)
}

private func flags(_ text: String) -> String {
    var redactor = ReportRedactor()
    return redactor.flags(text.split(separator: " ").map(String.init))
}

/// With no folders given, so the general rules have to find it.
private let group = "/private/var/folders/0F6A1B2C-1111-2222-3333-444455556666"
private let store = "/Users/adakaya/Library/Application Support/ZapretMac"

private func mac(_ known: inout ReportRedactor.Known) {
    known.users = ["adakaya", "Ada Kaya"]
    known.computers = ["Ada’s MacBook Pro", "Adas-MacBook-Pro", "Adas-MacBook-Pro.local"]
    known.folders = [store, "/Users/adakaya/My Apps/ZapretMac.app"]
    known.home = "/Users/adakaya"
    known.names = ["Work bypass", "Wi-Fi", "Acme VPN"]
}

@Test func siteNames() {
    expect(one("could not open example.com today"), "could not open site-1 today")
    expect(one("a.example.com b.example.com A.Example.COM"), "site-1 site-2 site-1")
    expect(one("example.com. and *.example.com, example.com:443 example.com:8443"), "site-1. and site-1, site-1:443 site-1:port")
    expect(one("пример.рф xn--e1afmkfd.xn--p1ai müller.de i❤.ws 例え。テスト"), "site-1 site-2 site-3 site-4 site-5")
    expect(one("mu\u{308}ller.de m\u{fc}ller.de exa\u{ad}mple.com example.com"), "site-1 site-1 site-2 site-2")
    expect(one("example%2Ecom example.com"), "site-1 site-1")
    expect(one("https://user:pw@www.example.com:8443/watch?v=secret#x."), "https://site-1:port/….")
    expect(one("(https://example.com/it's/secret), http://intranet/wiki"), "(https://site-1/…), http://site-2/…")
    expect(one("socks5://192.168.1.20:10808 https://[2001:db8::7]:443/a"), "socks5://ip-1:port https://ip-2:443/…")
    expect(one("example.com/private/page?id=7 example.com?q=a"), "site-1 site-1")
    expect(one("printer:8080/secret nas/photos/holiday x?token=abc"), "site-1 [path] [removed]")
    expect(one("mail me@example.com now"), "mail [removed] now")
    expect(one("discord.com'a bağlanılamadı"), "site-1'a bağlanılamadı")
    expect(one("my-school.k12.tr 4.3.2.1.in-addr.arpa ec2-1-2-3-4.aws.com v1.2.3.4"), "site-1 site-2 site-3 site-4")

}

@Test func addresses() {
    expect(one("from 192.168.1.20:52144 to 192.168.1.20:443"), "from ip-1:port to ip-1:443")
    expect(one("10.0.0.0/8 2001:db8::/32 fe80::1%en0 fe80::1 [fe80::1%en0]:80"), "ip-1 ip-2 ip-3 ip-3 ip-3:80")
    expect(one("::ffff:10.1.2.3 2001:DB8:0:0:0:0:0:1 a4:83:e7:01:02:03"), "ip-1 ip-2 ip-3")

}

@Test func readableLines() {
    for line in ["tpws stopped", "tpws quit with code 1.", "TLS record layer version : TLS 1.3",
             "Socket fd=7 (local) connected from 127.0.0.1:52344", "TLS ALPN ext : h2,http/1.1", "bind: Address already in use",
             "Loaded 12 ip/subnets from ipset.txt", "[::1]:443 1.1.1.1 cloudflare-dns.com dns.google",
             "desync profile search for tcp target=127.0.0.1:443",
             "at 12:34:56", "0:123: execution error", "socks failed to connect (1) errno=65",
             "auto hostlist (profile 1) : fail threshold reached.", "ipcache_put_hostname: out of memory",
             "hostname dup : out of memory", "WARNING ! segmentation failed. total fails : 3"] {
    expect(one(line), line)
}

}

/// tpws's own lines (Vendor/zapret/tpws), with names that have no dots.
@Test func tpwsLines() {
    for (line, want) in [
    ("desync profile search for tcp target=93.184.216.34:443 l7proto=tls hostname='nas'",
     "desync profile search for tcp target=ip-1:443 l7proto=tls hostname='site-1'"),
    ("request hostname: nas", "request hostname: site-1"),
    ("hostname cached (is_ip=0): nas", "hostname cached (is_ip=0): site-1"),
    ("got cached hostname (is_ip=1): 10.0.0.9", "got cached hostname (is_ip=1): ip-1"),
    ("incoming RST detected for hostname nas", "incoming RST detected for hostname site-1"),
    ("hostlist check for nas : [\(group)/hostlist.txt] include positive", "hostlist check for site-1 : [hostlist.txt] include positive"),
    ("* hostlist check for profile 1", "* hostlist check for profile 1"),
    ("negative : strict_mismatch : nas != router", "negative : strict_mismatch : site-1 != site-2"),
    ("auto hostlist (profile 1) : nas : fail counter 1/3", "auto hostlist (profile 1) : site-1 : fail counter 1/3"),
    ("auto hostlist (profile 1) : fail threshold reached. adding nas to auto hostlist",
     "auto hostlist (profile 1) : fail threshold reached. adding site-1 to auto hostlist"),
    ("auto hostlist (profile 1) : adding nas to \(group)/hostlist-auto.txt", "auto hostlist (profile 1) : adding site-1 to hostlist-auto.txt"),
    ("auto hostlist (profile 1) : NOT adding nas", "auto hostlist (profile 1) : NOT adding site-1"),
    ("auto hostlist (profile 1) : rechecking nas to avoid duplicates", "auto hostlist (profile 1) : rechecking site-1 to avoid duplicates"),
    ("resolve_complete: conn in wrong socks_state !!! (nas)", "resolve_complete: conn in wrong socks_state !!! (site-1)"),
    ("bad ip or subnet : nas", "bad ip or subnet : site-1"),
    ("Adding dot to host name at pos 12", "Adding dot to host name at pos 12"),
    ("cannot access hostlist file '\(group)/lists/0F6A1B2C-1111-2222-3333-444455556666.txt'. in-memory content remains unchanged.",
     "cannot access hostlist file '[file]'. in-memory content remains unchanged."),
    ("could not open \(group)/hostlist.txt", "could not open hostlist.txt"),
    ("Sending multisplit part 1 0-1 (len 1) : 16 : .", "Sending multisplit part 1 0-1 (len 1) : [packet bytes removed]"),
    ("Sending multisplit part 2 1-90 (len 89) with OOB : 6E 61 73 2E ... : nas.fail error ...",
     "Sending multisplit part 2 1-90 (len 89) with OOB : [packet bytes removed]"),
    ("+2nd TLS record: 16 03 01 00 04 : ..nas", "+2nd TLS record: [packet bytes removed]"),
    ] { expect(one(line), want) }

}

/// The person's own names, without any pattern to find them by.
@Test func knownNames() {
    expect(one("Joined Ev Ağı 5.G and home", wifi: ["Ev Ağı 5.G", "Home"]), "Joined wifi-1 and wifi-2")
    expect(one("connection on net", wifi: ["on"]), "connection wifi-1 net")
    expect(one("open Intranet, intranets my-intranet cdn.intranet/a", sites: ["http://intranet/secret?x=1"]), "open site-1, site-2 site-3 site-4")
    expect(one("cdn.discord.com discord.com:443 https://cdn.discord.com/a/b", sites: ["discord.com"]), "site-1 site-2:443 https://site-1")
    expect(one("deny for wiki", flags: [["--hostlist-domains=wiki,nas"]]), "deny for site-1")
    expect(one("deny for wiki", flags: [["--hostlist-domains", "wiki"]]), "deny for site-1")
    expect(one("127.0.0.1:80 10.1.1.1", sites: ["127.0.0.1", "10.1.1.1/32"]), "127.0.0.1:80 ip-1")
    expect(one("site-1 is typed", sites: ["site"]), "site-1 is typed")

    // Marks in the text itself are not taken for ours.
    expect(one("a\u{F0000}b example.com"), "ab site-1")

}

@Test func strategyFlags() {
    let plain = "--filter-tcp=80,443 --tlsrec=sniext+1 --split-pos=1,midsld,endhost-1,-5 --disorder=tls --hostspell=hoSt --oob-data=0x01 --tamper-start=n2 --new --hostpad=1024 --filter-l7=http"
    expect(flags(plain), plain)
    expect(flags("--split-pos 2 --hostlist-domains nas"), "--split-pos 2 --hostlist-domains site-1")
    expect(flags("--hostlist-domains=example.com,nas,10.0.0.1 --ipset-ip=1.2.3.0/24"), "--hostlist-domains=site-1,site-2,ip-1 --ipset-ip=ip-2")
    expect(flags("--comment=my bank --split-pos=nas --nas.example=1 --nas word"), "--comment=[removed] [removed] --split-pos=[removed] --[unknown flag] --[unknown flag] [removed]")
    expect(flags("--bind-addr=127.0.0.1 --bind-addr=192.168.1.20 --pidfile=\(group)/tpws.pid --hostlist=\(group)/lists/a.txt"),
       "--bind-addr=127.0.0.1 --bind-addr=ip-1 --pidfile=tpws.pid --hostlist=[file]")
    #expect(flags("--hostlist-domains=" + (0..<50).map { "s\($0).com" }.joined(separator: ",")).hasSuffix("site-8,[42 more]"))
}

@Test func macNamesAndPaths() {
    for (line, want) in [
        ("cannot access hostlist file '\(store)/hostlist.txt'. in-memory content remains unchanged.",
         "cannot access hostlist file 'hostlist.txt'. in-memory content remains unchanged."),
        ("could not open \(store)/hostlist-exclude.txt: No such file", "could not open hostlist-exclude.txt: No such file"),
        ("could not open \(store)/subscriptions/0F6A1B2C-1111-2222-3333-444455556666.txt", "could not open [file]"),
        ("could not open /Users/other/My Secret Folder/list one.txt: Permission denied", "could not open [file]: Permission denied"),
        ("“/Volumes/Secret Disk/a b.txt” is missing", "“[file]” is missing"),
        ("open ~/Secret Folder/x", "open [file]"),
        ("file:///Users/adakaya/x.txt failed", "[file]"),
        ("user adakaya, Ada Kaya, KAYA, adakaya2", "user [user], [user], [user], [user]"),
        ("Ada’s MacBook Pro and adas-macbook-pro.local", "[computer] and [computer]"),
        ("Acme VPN is not a recognized network service, Wi-Fi is", "name-1 is not a recognized network service, Wi-Fi is"),
        ("work bypass failed", "name-1 failed"),
        ("listening on 192.168.1.20:1088 and [fe80::1%lo0]:1088", "listening on ip-1:port and ip-2:port"),
        ("$ '/Users/adakaya/My Apps/ZapretMac.app/Contents/Helpers/tpws' --socks --bind-addr=127.0.0.1 --bind-addr=192.168.1.20 --port=1088 --debug=1 '--pidfile=\(store)/tpws.pid' '--hostlist=\(store)/hostlist.txt' --hostlist-domains=nas,a.com --split-pos=1,midsld",
         "$ tpws --socks --bind-addr=127.0.0.1 --bind-addr=ip-1 --port=1088 --debug=1 --pidfile=tpws.pid --hostlist=hostlist.txt --hostlist-domains=site-1,site-2 --split-pos=1,midsld"),
    ] { expect(one(line, mac), want) }

    var redactor = ReportRedactor()
    let transparent = TPWSCommand(port: 1088, strategy: ["--split-pos=2"], scope: .allSites, mode: .transparent)
    expect(redactor.command(transparent.commandLine(binary: "/a b/tpws")),
           "tpws --user=root --port=1088 --bind-addr=127.0.0.1 --bind-iface6=lo0 --bind-linklocal=force --debug=1 --split-pos=2")
    expect(redactor.command("tpws"), "tpws")
}

/// Secrets in every place that can hold one.
@Test func wholeReport() {
    var report = ProblemReport()
    report.system = [.init("App", "1.1.0 (2)")]
    report.state = "failed"
    report.failures = [.init("Last failure", "secret-failure.org sunucusuna \(store)/x.txt ile bağlanılamadı"),
                       .init("System proxy error", "Secret VPN is not a recognized network service.")]
    report.strategy = .init(flags: ["--split-pos=1,midsld", "--hostlist-domains=secret-flag.com,secretlabel", "--comment=secretnote"])
    report.commandLine = "'/Users/secretuser/My Apps/tpws' --socks '--hostlist=/Users/secretuser/Library/Application Support/ZapretMac/hostlist.txt' --hostlist-domains=secretlabel --split-pos=1,midsld"
    report.settings = [.init("My list", "4 of 5 on")]
    report.check = .init(address: "https://secretbox:8443/secretpath?q=secretquery", direct: .failed("Timed out"),
                         throughBypass: .failed("secretbox: secret-block.net"), block: "dpi")
    func trial(_ flag: String, _ result: SiteAttempt.Result) -> Trial {
        var trial = Trial(id: flag, name: "Secret strategy", arguments: [flag])
        trial.finish(with: [SiteAttempt(site: "secretscan", result: result)])
        return trial
    }
    report.scan = .init(depth: "quick", end: "finished", sites: 1, openDirectly: 0, blocks: ["dpi"], trials: [
        trial("--oob", .fails("Timed out")), trial("--tlsrec=midsld", .opens(milliseconds: 240)),
        trial("--disorder", .fails("secretscan: Timed out")), trial("--hostcase", .fails("Timed out")),
    ])
    report.known.sites = ["secret-list.com", "10.77.0.0/16", "secretscan"]
    report.known.wifi = ["Secret Café 5G"]
    report.known.names = ["Secret strategy", "Secret VPN"]
    report.known.users = ["secretuser", "Secret Person"]
    report.known.computers = ["Secret’s Mac"]
    let lines = (0..<30).map { "old line \($0)" } + [
        "$ " + report.commandLine,
        "Joined SECRET CAFE\u{301} 5G.",
        "auto hostlist (profile 1) : secretlabel : fail counter 2/3",
        "auto hostlist (profile 1) : www.secret-list.com : fail counter 1/3",
        "Sending multisplit part 1 0-40 (len 40) : 73 65 63 72 65 74 : secretbytes.fail",
        "connect (connect_remote): error: Host is down 10.77.3.4 2a01:77::secret",
        "Secret Person’s Mac, Secret’s Mac",
        "socks failed to connect (1) errno=65", "socks failed to connect (1) errno=65",
        "tpws stopped",
    ]
    report.log = lines.enumerated().map { LogLine(id: $0.offset, date: Date(timeIntervalSince1970: Double($0.offset)), text: $0.element) }
    let text = report.text(timeZone: .gmt)
    for secret in ["secret", "10.77", "2a01", "café", "cafe", "/users", "8443", "73 65"] {
        #expect(!text.lowercased().contains(secret), "\(secret) is in the report:\n\(text)")
    }
    for kept in ["--split-pos=1,midsld", "hostlist.txt", "Failed (2x): Timed out", "[00:00:37] socks failed to connect (1) errno=65 (2x)",
                 "tpws stopped", "Worked in 240 ms: --tlsrec=midsld", "4 of 4 tried, 1 worked", "Without the bypass: did not open: Timed out"] {
        #expect(text.contains(kept), "\(kept) is missing:\n\(text)")
    }
    #expect(!text.contains("old line 9\n") && text.contains("old line 10\n"))
}

@Test func longListsStayFast() {
    var report = ProblemReport()
    report.known.sites = (0..<5000).map { "site\($0).example\($0).org" }
    report.log = (0..<60).map { LogLine(id: $0, text: "fail: hostname='site\($0).example\($0).org'") }
    let start = Date.now
    #expect(!report.text().contains("example"))
    #expect(Date.now.timeIntervalSince(start) < 5)
}

/// The Turkish i changes case in its own way, and people leave accents out.
@Test func namesInEverySpelling() {
    func person(_ text: String) -> String {
        one(text) {
            $0.users = ["Ayşe Yılmaz"]
            $0.names = ["Benim İş Stratejim"]
        }
    }
    for name in ["Ayşe Yılmaz", "AYŞE YILMAZ", "ayse yilmaz", "Ayse YILMAZ"] {
        expect(person("\(name) opened"), "[user] opened")
    }
    expect(person("benim iş stratejim failed"), "name-1 failed")
    expect(person("BENİM İŞ STRATEJİM failed"), "name-1 failed")
}
