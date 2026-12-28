import AppKit
import SwiftUI
import ZapretMacKit

extension AppModel {
    /// Check for Updates… in the app menu: always answers, also when nothing is new.
    func checkForUpdates() {
        Task {
            let outcome = await updates.check(announce: false)
            // Outside the task, so the alert does not hold up the app's other work.
            RunLoop.main.perform { MainActor.assumeIsolated { self.report(outcome) } }
        }
    }

    func openRelease(_ release: UpdateRelease) {
        guard UpdateCheck.isAllowed(release.url) else { return }
        NSWorkspace.shared.open(release.url)
    }

    private func report(_ outcome: UpdateOutcome) {
        let alert = NSAlert()
        switch outcome {
        case .available(let release):
            alert.messageText = String(localized: "ZapretMac \(release.version) is available")
            alert.informativeText = String(localized: "You have version \(updates.currentVersion). The release page opens in your browser; nothing is downloaded or installed for you.")
            alert.addButton(withTitle: String(localized: "View Release"))
            alert.addButton(withTitle: String(localized: "Not Now")).keyEquivalent = "\u{1b}"
        case .upToDate:
            alert.messageText = String(localized: "ZapretMac is up to date")
            alert.informativeText = String(localized: "Version \(updates.currentVersion) is the newest version.")
        case .failed(let failure):
            alert.messageText = String(localized: "Could not check for updates")
            alert.informativeText = Self.message(for: failure)
        }
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn, case .available(let release) = outcome { openRelease(release) }
    }

    static func message(for failure: UpdateFailure) -> String {
        switch failure {
        case .offline: String(localized: "GitHub could not be reached. Check your internet connection and try again.")
        case .noRelease: String(localized: "No release has been published yet.")
        case .rateLimited: String(localized: "GitHub is limiting requests from your network. Try again later.")
        case .server(let code): String(localized: "The server answered with error \(code).")
        case .unreadable: String(localized: "The answer from GitHub could not be read.")
        }
    }
}

/// The quiet line that says a newer version exists, in the menu bar panel and
/// on Overview. Shows nothing otherwise.
struct UpdateLink: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let release = model.updates.available {
            Button {
                model.openRelease(release)
            } label: {
                Label("Version \(release.version) is available", systemImage: "arrow.down.circle")
                    .font(.callout)
            }
            .buttonStyle(.borderless)
            .tint(Palette.accentText)
            .help(String(localized: "Open the release page in your browser"))
        }
    }
}
