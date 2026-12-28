import Foundation
import Testing
@testable import ZapretMacKit

struct BackupTests {
    private static let id = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
    private let accents: Set<String> = ["system", "mint"]

    private func sample() -> Backup {
        Backup(
            settings: .init(port: 1088, strategy: "custom:\(Self.id.uuidString)", scope: "listOnly", systemProxy: true,
                            startOnLaunch: false, keepInMenuBar: true, verboseLog: false, autoHostlist: true,
                            checkForUpdates: false, testURL: "https://discord.com", finderSites: "discord.com\nhttp://example.com",
                            globalShortcut: GlobalShortcut(keyCode: 11, modifiers: [.control]), accent: "mint"),
            strategies: [.init(id: Self.id, name: "Mine", commandLine: "--split-pos=1,midsld --disorder --new --filter-tcp=80 --hostcase")],
            sites: [.init(domain: "discord.com", excluded: false, enabled: false),
                    .init(domain: "10.0.0.0/8", excluded: true, enabled: true)],
            subscriptions: [.init(url: "https://example.com/list.txt", name: "List", kind: "domains", excluded: false, enabled: true)])
    }

    private func refused(_ change: (inout Backup) -> Void) throws -> Bool {
        var backup = sample()
        change(&backup)
        let data = try backup.data()
        do { _ = try Backup.read(data, accents: accents); return false } catch Backup.Failure.invalid { return true }
    }

    @Test func aBackupReadsBackAsWritten() throws {
        #expect(try Backup.read(sample().data(), accents: accents) == sample())
        #expect(sample().exportable().leftOut == 0)
    }

    @Test func otherFilesAndNewerFormatsAreRefused() throws {
        for text in ["", "[]", "{}", "not json", #"{"app":"Other","version":1}"#] {
            #expect(throws: Backup.Failure.notBackup) { try Backup.read(Data(text.utf8), accents: accents) }
        }
        #expect(throws: Backup.Failure.newerVersion) {
            try Backup.read(Data(#"{"app":"ZapretMac","version":2,"other":true}"#.utf8), accents: accents)
        }
        #expect(throws: Backup.Failure.invalid("settings")) {
            try Backup.read(Data(#"{"app":"ZapretMac","version":1}"#.utf8), accents: accents)
        }
    }

    @Test func badValuesAreRefused() throws {
        #expect(try refused { $0.settings.port = 80 })
        #expect(try refused { $0.settings.scope = "some" })
        #expect(try refused { $0.settings.accent = "plaid" })
        #expect(try refused { $0.settings.strategy = "preset:none" })
        #expect(try refused { $0.strategies = [] })
        #expect(try refused { $0.strategies += $0.strategies })
        #expect(try refused { $0.settings.testURL = "file:///etc/passwd" })
        #expect(try refused { $0.settings.globalShortcut = GlobalShortcut(keyCode: 11, modifiers: [.shift]) })
        #expect(try refused { $0.sites[0].domain = "not a domain" })
        #expect(try refused { $0.subscriptions[0].url = "http://example.com/list.txt" })
        #expect(try refused { $0.subscriptions[0].url = "file:///tmp/list.txt" })
        #expect(try refused { $0.subscriptions[0].kind = "other" })
    }

    @Test(arguments: ["--bind-addr=0.0.0.0", "--port 80", "--debug=@/tmp/x", "--hostlist=/etc/hosts", "--daemon",
                      "--user=root", "--bind=0.0.0.0", "-port=1", "stray", "--split-pos", "--oob --pidfile=/tmp/x"])
    func strategiesMayOnlyChangeTraffic(_ flags: String) throws {
        #expect(try refused { $0.strategies[0].commandLine = flags })
    }

    @Test func everyPresetCanBeExported() {
        for preset in Preset.all {
            #expect(StrategyOptions.isExportable(preset.commandLine), "\(preset.id)")
        }
    }

    @Test func exportLeavesOutWhatImportWouldRefuse() throws {
        var backup = sample()
        backup.strategies[0].commandLine = "--bind-addr=0.0.0.0"
        backup.subscriptions.append(.init(url: "file:///tmp/a.txt", name: "", kind: "domains", excluded: false, enabled: true))
        backup.settings.testURL = "ftp://example.com"
        let (out, leftOut) = backup.exportable()
        #expect(leftOut == 2)
        #expect(out.settings.strategy == "preset:\(Preset.defaultID)")
        #expect(try Backup.read(out.data(), accents: accents) == out)
    }

    @Test func sitesAreCleanedOnTheWayIn() throws {
        var backup = sample()
        backup.sites = [.init(domain: "https://WWW.Example.com/x", excluded: false, enabled: true)]
        #expect(try Backup.read(backup.data(), accents: accents).sites.map(\.domain) == ["example.com"])
    }
}

private extension StrategyOptions {
    static func isExportable(_ commandLine: String) -> Bool {
        Backup.isAcceptable(Backup.Strategy(id: UUID(), name: "", commandLine: commandLine))
    }
}
