import AppKit
import SwiftUI
import ZapretMacKit

extension AppModel {
    /// Check for Updates… in the app menu: always answers, also when nothing is new.
    func checkForUpdates() {
        // An update window is open already: bring it forward.
        if updates.installer.isActive, updates.installer.start() { return }
        Task {
            let outcome = await updates.check(announce: false)
            // Outside the task, so the alert does not hold up the app's other work.
            RunLoop.main.perform { MainActor.assumeIsolated { self.report(outcome) } }
        }
    }

    /// The notice's button. The download updates itself, after a click on
    /// Install Update in the window this opens; other copies get the release page.
    func getUpdate(_ release: UpdateRelease) {
        if !updates.installer.start() { openRelease(release) }
    }

    func openRelease(_ release: UpdateRelease) {
        guard UpdateCheck.isAllowed(release.url) else { return }
        NSWorkspace.shared.open(release.url)
    }

    private func report(_ outcome: UpdateOutcome) {
        // The update window says what is new and asks, so no alert comes before it.
        if case .available = outcome, updates.installer.start() { return }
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
            if model.updates.installer.installsInApp {
                // One line, or two where the language needs more room.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.sm) { install(release) }
                    VStack(spacing: Space.xs) { install(release) }
                }
            } else {
                Button {
                    model.openRelease(release)
                } label: {
                    notice(release)
                }
                .buttonStyle(.borderless)
                .tint(Palette.accentText)
                .help(String(localized: "Open the release page in your browser"))
            }
        }
    }

    private func notice(_ release: UpdateRelease) -> some View {
        Label("Version \(release.version) is available", systemImage: "arrow.down.circle")
            .font(.callout)
    }

    @ViewBuilder
    private func install(_ release: UpdateRelease) -> some View {
        notice(release)
            .foregroundStyle(Palette.accentText)
        Button("Update Now…") { model.getUpdate(release) }
            .controlSize(.small)
            .tint(Palette.accentText)
            .help(String(localized: "See what is new, then install it. ZapretMac reopens by itself."))
    }
}
