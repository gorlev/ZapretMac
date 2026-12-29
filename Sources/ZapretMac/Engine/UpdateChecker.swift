import AppKit
import Foundation
import Observation
import ZapretMacKit

/// Asks for the latest release. Tests put a fake in its place.
nonisolated protocol ReleaseFetching: Sendable {
    func latestRelease() async throws -> (status: Int, data: Data)
}

/// A plain GET with nothing about this Mac or the person: no cookies, a
/// fixed User-Agent, and a fixed language.
nonisolated struct GitHubReleaseFetcher: ReleaseFetching {
    func latestRelease() async throws -> (status: Int, data: Data) {
        var request = URLRequest(url: UpdateCheck.latestURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("ZapretMac", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.secureData(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }
}

/// Looks for a newer version. It only says so: nothing is downloaded or
/// installed until the person clicks (`UpdateInstaller`, or the release page).
@Observable
final class UpdateChecker {
    static let interval: TimeInterval = 24 * 60 * 60
    private static let notifiedKey = "updates.notifiedVersion"
    private static let skippedKey = "updates.skippedVersion"

    /// The newer version found by the last check that got an answer.
    var available: UpdateRelease?
    private(set) var isChecking = false
    let installer: UpdateInstaller
    /// Nil in test runs, so they never reach the network.
    @ObservationIgnored var fetcher: (any ReleaseFetching)?
    @ObservationIgnored var currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    @ObservationIgnored var post: (UpdateRelease) -> Void = { release in
        guard !Store.isOverridden else { return }
        Notifier.post(title: String(localized: "ZapretMac \(release.version) is available"),
                      body: String(localized: "Open ZapretMac to see what is new."),
                      id: Notifier.updateID)
    }
    /// When GitHub last answered. An unanswered try is repeated within the hour.
    @ObservationIgnored private(set) var lastAnswer: Date?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var isEnabled: () -> Bool = { false }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        installer = UpdateInstaller(defaults: defaults)
        fetcher = Store.isOverridden ? nil : GitHubReleaseFetcher()
        installer.onSkip = { [weak self] in self?.skipAvailable() }
    }

    /// `announce` posts the notification, once per version.
    @discardableResult
    func check(announce: Bool) async -> UpdateOutcome {
        guard let fetcher else { return .failed(.offline) }
        isChecking = true
        defer { isChecking = false }
        let outcome: UpdateOutcome
        do {
            let answer = try await fetcher.latestRelease()
            lastAnswer = .now
            outcome = UpdateCheck.outcome(status: answer.status, data: answer.data, current: currentVersion)
        } catch {
            return .failed(.offline)
        }
        // A new answer is a new try for the updater, too.
        installer.hasFailed = false
        switch outcome {
        case .available(let release):
            // A skipped version stays quiet; the person can still ask for it.
            if announce, defaults.string(forKey: Self.skippedKey) == release.version {
                available = nil
                return outcome
            }
            available = release
            if defaults.string(forKey: Self.notifiedKey) != release.version {
                defaults.set(release.version, forKey: Self.notifiedKey)
                if announce { post(release) }
            }
        case .upToDate, .failed(.noRelease):
            available = nil
        case .failed:
            break
        }
        return outcome
    }

    /// Skip This Version in the update window: no notice for it from now on.
    func skipAvailable() {
        guard let release = available else { return }
        defaults.set(release.version, forKey: Self.skippedKey)
        available = nil
    }

    func isDue(now: Date = .now) -> Bool {
        guard let lastAnswer else { return true }
        return now.timeIntervalSince(lastAnswer) >= Self.interval
    }

    /// Shortly after launch, then once a day; also looked at after the Mac wakes.
    func startSchedule(isEnabled: @escaping () -> Bool) {
        guard !Store.isOverridden, timer == nil else { return }
        self.isEnabled = isEnabled
        let timer = Timer(timeInterval: 60 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIfDue() }
        }
        timer.tolerance = 5 * 60
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            // The network comes back a little after the Mac wakes.
            MainActor.assumeIsolated { self?.checkIfDue(after: .seconds(45)) }
        }
        checkIfDue(after: .seconds(8))
    }

    /// The automatic check: only with the setting on, at most once a day.
    func checkIfDue(after delay: Duration = .zero) {
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, isEnabled(), isDue() else { return }
            await check(announce: true)
        }
    }
}
