import AppKit
import Observation
import Security
import Sparkle
import ZapretMacKit

/// Installs a newer version from inside the app, with Sparkle's own windows:
/// what is new and Install Update, the download, then Install and Relaunch.
/// Sparkle never looks for updates by itself here; `UpdateChecker` does, once
/// a day, and this starts only from a click.
///
/// Downloads are signed ad hoc, so what makes an update trustworthy is its
/// EdDSA signature, checked against SUPublicEDKey in Info.plist before the
/// archive is opened. The feed is signed as well.
@Observable
final class UpdateInstaller: NSObject {
    private static let resumeKey = "updates.resume"

    /// The updater did not start, or the last update failed. The notice then
    /// links to the release page until the next answered check.
    var hasFailed = false
    /// The person chose Skip This Version in the update window.
    @ObservationIgnored var onSkip: () -> Void = {}
    /// Whether the bypass is on, asked right before the app quits for the update.
    @ObservationIgnored var bypassIsOn: () -> Bool = { false }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let signature = CodeSignature.running
    @ObservationIgnored private var updater: SPUUpdater?
    @ObservationIgnored private var userDriver: SPUStandardUserDriver?

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    var method: UpdateInstall.Method {
        let info = Bundle.main.infoDictionary ?? [:]
        #if UPDATE_TEST
        let isTestRun = false
        // The feed of tools/update-test.sh is on this Mac.
        let feed = (info["SUFeedURL"] as? String)?.replacing("http://localhost", with: "https://localhost")
        #else
        let isTestRun = Store.isOverridden
        let feed = info["SUFeedURL"] as? String
        #endif
        return UpdateInstall.method(signature: signature, publicKey: info["SUPublicEDKey"] as? String, feed: feed,
                                    isTestRun: isTestRun, updaterFailed: hasFailed)
    }

    /// What the notice offers. Snapshots show the button of the download.
    var installsInApp: Bool { (Store.isOverridden ? shownMethod : nil) ?? method == .inApp }
    var shownMethod: UpdateInstall.Method?

    /// An update window is open. Starting again brings it to the front.
    var isActive: Bool { updater?.sessionInProgress == true }

    /// Opens the update window. False when this copy cannot update itself.
    func start() -> Bool {
        guard method == .inApp else { return false }
        if updater == nil {
            let driver = SPUStandardUserDriver(hostBundle: .main, delegate: nil)
            let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: self)
            // As for the daily check: nothing about this Mac or the person.
            updater.userAgentString = "ZapretMac"
            updater.httpHeaders = ["Accept-Language": "en"]
            do {
                try updater.start()
            } catch {
                NSLog("The updater did not start: %@", error.localizedDescription)
                hasFailed = true
                return false
            }
            userDriver = driver
            self.updater = updater
        }
        updater?.checkForUpdates()
        return true
    }

    // MARK: - The bypass after the relaunch

    func saveResume(now: Date = .now) {
        defaults.set(try? JSONEncoder().encode(UpdateResume(wasOn: bypassIsOn(), savedAt: now)), forKey: Self.resumeKey)
    }

    /// At launch: whether the bypass was on when an update closed the app, or
    /// nil after an ordinary quit. Answers once.
    func takeResume(now: Date = .now) -> Bool? {
        guard let data = defaults.data(forKey: Self.resumeKey) else { return nil }
        defaults.removeObject(forKey: Self.resumeKey)
        return (try? JSONDecoder().decode(UpdateResume.self, from: data))?.bypass(at: now)
    }
}

extension UpdateInstaller: SPUUpdaterDelegate {
    /// Only a click may start a check.
    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        guard updateCheck == .updates else { throw CocoaError(.userCancelled) }
    }

    func updater(_ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice, forUpdate updateItem: SUAppcastItem, state: SPUUserUpdateState) {
        if choice == .skip { onSkip() }
    }

    /// Right before macOS asks the app to quit. The ordinary quit then stops
    /// tpws and puts the system proxy back (AppDelegate.applicationWillTerminate).
    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        saveResume()
        // An open sheet refuses to quit, and the update would wait for it.
        for window in NSApp.windows { if let sheet = window.attachedSheet { window.endSheet(sheet) } }
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        guard let error = error as NSError? else { return }
        #if UPDATE_TEST
        UpdateTestHook.log("error \(error.code) \(error.localizedDescription) \(error.userInfo[NSUnderlyingErrorKey] ?? "")")
        #endif
        let cancelled = [Int(SUError.installationCanceledError.rawValue), Int(SUError.installationAuthorizeLaterError.rawValue)]
        guard error.domain == SUSparkleErrorDomain, !cancelled.contains(error.code) else { return }
        // Also when the feed knows no newer version than GitHub does.
        hasFailed = true
    }
}

/// Reads how the running app is signed, from the system and not from a file
/// that says so.
nonisolated enum CodeSignature {
    static let running: CopySignature = {
        guard let info = info(), info[kSecCodeInfoIdentifier as String] != nil else { return .unknown }
        let flags = (info[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        return CopySignature(isAdHoc: SecCodeSignatureFlags(rawValue: flags).contains(.adhoc),
                             hasCertificate: (info[kSecCodeInfoCertificates as String] as? [Any])?.isEmpty == false,
                             teamID: info[kSecCodeInfoTeamIdentifier as String] as? String)
    }()

    /// The code hash of the running app, which differs for every build.
    static let hash: String? = (info()?[kSecCodeInfoUnique as String] as? Data)?.map { String(format: "%02x", $0) }.joined()

    /// Nil when the app on disk is still the one that runs, with every part of it unchanged.
    static func problem() -> String? {
        guard let file = file(), let hash, let text = ClientRequirement.string(codeHash: hash) else { return "no signature" }
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess else { return "no requirement" }
        let flags = SecCSFlags(rawValue: kSecCSCheckNestedCode | kSecCSStrictValidate)
        let status = SecStaticCodeCheckValidity(file, flags, requirement)
        return status == errSecSuccess ? nil : (SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)")
    }

    private static func info() -> [String: Any]? {
        var info: CFDictionary?
        guard let file = file(),
              SecCodeCopySigningInformation(file, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return nil }
        return info as? [String: Any]
    }

    private static func file() -> SecStaticCode? {
        var code: SecCode?
        var file: SecStaticCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &file) == errSecSuccess else { return nil }
        return file
    }
}
