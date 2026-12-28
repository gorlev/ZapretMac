import AppKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
import ZapretMacKit

/// How an imported backup joins what is already there.
enum ImportMode {
    /// Settings and lists become the file's.
    case replace
    /// Settings stay; strategies, sites, and lists not here yet are added.
    case add
}

/// File > Export Backup… and Import Backup…, also in Settings > General.
extension AppModel {
    private var context: ModelContext { container.mainContext }
    private static var accentIDs: Set<String> { Set(Theme.all.map(\.id)) }

    /// The app's data as a backup, with how many items it cannot hold.
    func makeBackup() -> (backup: Backup, leftOut: Int) {
        Backup(
            settings: .init(port: prefs.port, strategy: generalStrategyID, scope: prefs.scope.rawValue,
                            systemProxy: prefs.useSystemProxy, startOnLaunch: prefs.startOnLaunch,
                            keepInMenuBar: prefs.keepInMenuBar, verboseLog: prefs.verboseLog,
                            autoHostlist: prefs.autoHostlist, checkForUpdates: prefs.checkForUpdates,
                            testURL: prefs.testURL, finderSites: prefs.finderSites,
                            globalShortcut: prefs.globalShortcut, accent: ThemeStore.shared.themeID,
                            watchStrategy: prefs.watchStrategy, switchAutomatically: prefs.switchAutomatically,
                            watchSites: prefs.watchSites),
            strategies: customStrategies().map { .init(id: $0.uuid, name: $0.name, commandLine: $0.commandLine) },
            sites: (domains(excluded: false) + domains(excluded: true))
                .map { .init(domain: $0.domain, excluded: $0.isExcluded, enabled: $0.isEnabled) },
            subscriptions: subscriptions().map {
                .init(url: $0.url, name: $0.name, kind: $0.listKind.rawValue, excluded: $0.isExcluded, enabled: $0.isEnabled)
            }
        ).exportable()
    }

    func readBackup(_ data: Data) throws -> Backup {
        try Backup.read(data, accents: Self.accentIDs)
    }

    /// Applies a backup that `readBackup` accepted.
    func apply(_ backup: Backup, mode: ImportMode) {
        let portBefore = prefs.port
        let proxyBefore = prefs.useSystemProxy
        let replacing = mode == .replace

        importStrategies(backup.strategies, replacing: replacing)
        importSites(backup.sites, replacing: replacing)
        let added = importSubscriptions(backup.subscriptions, replacing: replacing)
        try? context.save()
        context.undoManager?.setActionName(String(localized: "Import Backup"))

        if replacing { importSettings(backup.settings) }

        writeLists()
        // Test runs never touch the system proxy.
        if !Store.isOverridden, prefs.useSystemProxy != proxyBefore {
            systemProxyChanged()
            restartIfRunning()
        } else if !Store.isOverridden, prefs.port != portBefore {
            portChanged()
        } else {
            restartIfRunning()
        }
        // The file holds the lists' addresses, not their contents.
        if !Store.isOverridden {
            for subscription in added { Task { await updateSubscription(subscription) } }
        }
    }

    private func importStrategies(_ incoming: [Backup.Strategy], replacing: Bool) {
        var existing = Dictionary(customStrategies().map { ($0.uuid, $0) }, uniquingKeysWith: { first, _ in first })
        for (index, item) in incoming.enumerated() {
            if let strategy = existing.removeValue(forKey: item.id) {
                guard replacing else { continue }
                strategy.name = item.name
                strategy.commandLine = item.commandLine
            } else {
                let strategy = CustomStrategy(name: item.name, commandLine: item.commandLine)
                strategy.uuid = item.id
                strategy.createdAt = .now.addingTimeInterval(Double(index) / 1000)
                context.insert(strategy)
            }
        }
        if replacing { existing.values.forEach(context.delete) }
    }

    private func importSites(_ incoming: [Backup.Site], replacing: Bool) {
        struct Key: Hashable { let domain: String; let excluded: Bool }
        var existing: [Key: DomainEntry] = [:]
        for entry in domains(excluded: false) + domains(excluded: true) {
            existing[Key(domain: entry.domain, excluded: entry.isExcluded)] = entry
        }
        var seen = Set<Key>()
        for site in incoming {
            let key = Key(domain: site.domain, excluded: site.excluded)
            guard seen.insert(key).inserted else { continue }
            if let entry = existing.removeValue(forKey: key) {
                if replacing { entry.isEnabled = site.enabled }
            } else {
                let entry = DomainEntry(domain: site.domain, isExcluded: site.excluded)
                entry.isEnabled = site.enabled
                context.insert(entry)
            }
        }
        if replacing { existing.values.forEach(context.delete) }
    }

    /// Returns the lists that are new, to download.
    private func importSubscriptions(_ incoming: [Backup.Subscription], replacing: Bool) -> [ListSubscription] {
        func key(_ url: String, _ excluded: Bool, _ kind: String) -> String { "\(excluded) \(kind) \(url)" }
        var existing: [String: ListSubscription] = [:]
        for subscription in subscriptions() {
            existing[key(subscription.url, subscription.isExcluded, subscription.listKind.rawValue)] = subscription
        }
        var seen = Set<String>()
        var added: [ListSubscription] = []
        for (index, item) in incoming.enumerated() {
            let id = key(item.url, item.excluded, item.kind)
            guard seen.insert(id).inserted else { continue }
            if let subscription = existing.removeValue(forKey: id) {
                guard replacing else { continue }
                subscription.name = item.name
                subscription.isEnabled = item.enabled
            } else {
                let subscription = ListSubscription(url: item.url, name: item.name, isExcluded: item.excluded,
                                                    kind: ListKind(rawValue: item.kind) ?? .domains)
                subscription.isEnabled = item.enabled
                subscription.createdAt = .now.addingTimeInterval(Double(index) / 1000)
                context.insert(subscription)
                added.append(subscription)
            }
        }
        if replacing {
            // Lists from a file or a plain http address are never in a backup, so they stay.
            for subscription in existing.values where URL(string: subscription.url)?.scheme?.lowercased() == "https" {
                context.delete(subscription)
            }
        }
        return added
    }

    private func importSettings(_ settings: Backup.Preferences) {
        prefs.port = settings.port
        setGeneralStrategy(settings.strategy)
        prefs.scope = Scope(rawValue: settings.scope) ?? prefs.scope
        prefs.useSystemProxy = settings.systemProxy
        prefs.startOnLaunch = settings.startOnLaunch
        prefs.keepInMenuBar = settings.keepInMenuBar
        prefs.verboseLog = settings.verboseLog
        prefs.autoHostlist = settings.autoHostlist
        prefs.checkForUpdates = settings.checkForUpdates ?? prefs.checkForUpdates
        prefs.watchStrategy = settings.watchStrategy ?? prefs.watchStrategy
        prefs.switchAutomatically = settings.switchAutomatically ?? prefs.switchAutomatically
        prefs.watchSites = settings.watchSites ?? prefs.watchSites
        prefs.testURL = settings.testURL
        prefs.finderSites = settings.finderSites
        ThemeStore.shared.themeID = settings.accent
        // Test runs never register a shortcut with macOS.
        if Store.isOverridden {
            prefs.globalShortcut = settings.globalShortcut
        } else {
            setGlobalShortcut(settings.globalShortcut)
        }
    }

    // MARK: - Panels and alerts

    func exportBackup() {
        let panel = NSSavePanel()
        panel.title = String(localized: "Export Backup")
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = String(localized: "ZapretMac Backup") + ".json"
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let (backup, leftOut) = makeBackup()
        do {
            try backup.data().write(to: url, options: .atomic)
        } catch {
            showAlert(String(localized: "Could not save the backup"), error.localizedDescription)
            return
        }
        if leftOut > 0 {
            showAlert(String(localized: "Backup saved without \(leftOut) items"),
                      String(localized: "A backup holds only https subscriptions and strategies that change traffic. The others stay on this Mac."))
        }
    }

    func importBackup() {
        guard !hasSheet else { return }
        let panel = NSOpenPanel()
        panel.title = String(localized: "Import Backup")
        panel.allowedContentTypes = [.json]
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let backup: Backup
        do {
            // Stop at the size limit instead of reading a huge file whole.
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            backup = try readBackup(try handle.read(upToCount: Backup.maxBytes + 1) ?? Data())
        } catch {
            showAlert(String(localized: "Could not import the backup"), Self.message(forBackup: error))
            return
        }
        switch importQuestion(for: backup).runModal() {
        case .alertFirstButtonReturn: apply(backup, mode: .add)
        case .alertSecondButtonReturn: apply(backup, mode: .replace)
        default: break
        }
    }

    /// Add, replace, or cancel. Add comes first: it removes nothing.
    func importQuestion(for backup: Backup) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = String(localized: "Import this backup?")
        let contents = [
            String(localized: "\(backup.sites.count) sites"),
            String(localized: "\(backup.strategies.count) strategies"),
            String(localized: "\(backup.subscriptions.count) subscriptions"),
        ].formatted(.list(type: .and))
        alert.informativeText = [
            String(localized: "The file has \(contents)."),
            String(localized: "Add keeps your settings and adds what you do not have yet. Replace Everything swaps your settings, strategies, sites, and subscriptions for the ones in the file."),
            String(localized: "Transparent mode and sharing on this network stay as they are."),
        ].joined(separator: "\n\n")
        alert.addButton(withTitle: String(localized: "Add"))
        alert.addButton(withTitle: String(localized: "Replace Everything")).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel")).keyEquivalent = "\u{1b}"
        return alert
    }

    static func message(forBackup error: Error) -> String {
        switch error {
        case Backup.Failure.notBackup:
            String(localized: "This file is not a ZapretMac backup. Nothing changed.")
        case Backup.Failure.newerVersion:
            String(localized: "This backup comes from a newer version of ZapretMac. Update ZapretMac first. Nothing changed.")
        case Backup.Failure.invalid(let value):
            String(localized: "The backup has a value ZapretMac does not accept: \(value). Nothing changed.")
        default:
            error.localizedDescription
        }
    }

    private func showAlert(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        NSApp.activate()
        alert.runModal()
    }
}
