import CryptoKit
import Foundation
import ZapretMacKit

/// Installs and removes the root helper of a downloaded copy, with one
/// administrator prompt each. The scripts are in `LocalHelper`.
nonisolated enum LocalHelperInstaller {
    static func state() -> HelperClient.State {
        let files = FileManager.default
        let installed = LocalHelper.installed(
            plist: try? Data(contentsOf: URL(fileURLWithPath: LocalHelper.plistPath)),
            filesExist: files.fileExists(atPath: LocalHelper.helperPath) && files.fileExists(atPath: LocalHelper.tpwsPath),
            appHash: CodeSignature.hash)
        return switch installed {
        case .none: .notInstalled
        case .current: .ready
        case .otherCopy: .outdated
        }
    }

    /// Both return an error message, nil on success.
    static func install() -> String? {
        guard let script = installScript() else {
            return String(localized: "This copy of ZapretMac was changed or is damaged. Download it again.")
        }
        return run(script, prompt: String(localized: "ZapretMac wants to install the helper for Transparent mode."))
    }

    static func remove() -> String? {
        run(LocalHelper.removeScript, prompt: String(localized: "ZapretMac wants to remove the helper for Transparent mode."))
    }

    /// Nil when the app on disk is not the one that runs. The hashes are taken
    /// before the signature check; root compares them again with its own copies.
    static func installScript() -> String? {
        let contents = Bundle.main.bundleURL.appending(path: "Contents")
        guard let hash = CodeSignature.hash,
              let helper = source(contents.appending(path: "MacOS/ZapretMacHelper")),
              let tpws = source(contents.appending(path: "Helpers/tpws")),
              CodeSignature.problem() == nil else { return nil }
        return LocalHelper.installScript(helper: helper, tpws: tpws, clientHash: hash)
    }

    private static func source(_ url: URL) -> LocalHelper.Source? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return .init(path: url.path, sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
    }

    private static func run(_ script: String, prompt: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", LocalHelper.appleScript(running: script, prompt: prompt)]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return error.localizedDescription }
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        if process.terminationStatus == 0 { return nil }
        return output.contains("-128") ? String(localized: "Cancelled.")
            : String(localized: "Could not change the helper: \(output.trimmingCharacters(in: .whitespacesAndNewlines))")
    }
}
