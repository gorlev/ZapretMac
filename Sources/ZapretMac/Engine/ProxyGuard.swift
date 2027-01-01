import Foundation
import ZapretMacKit

/// Puts the Mac's proxy settings back when the app is force-quit or crashes.
/// The app cannot do that itself then, and every app would keep sending its
/// traffic to a port where nothing answers.
///
/// While the bypass runs, a second copy of this program waits on a pipe from
/// the app. The pipe closes when the app ends, however it ends. An app that
/// quits normally says so first, and then the guard has nothing to do.
final class ProxyGuard {
    private static let flag = "--proxy-guard"
    private static let allDone = Data("done".utf8)

    private var process: Process?
    private var pipe: Pipe?

    /// Starts the guard unless it runs already. `suite` names the test settings, nil the real ones.
    func start(port: Int, suite: String? = nil) {
        if process?.isRunning == true { return }
        guard let program = Bundle.main.executableURL else { return }
        let pipe = Pipe()
        let fd = pipe.fileHandleForWriting.fileDescriptor
        // No other child may hold the pipe open, and a guard that is gone must not end the app.
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        _ = fcntl(fd, F_SETNOSIGPIPE, 1)
        let process = Process()
        process.executableURL = program
        process.arguments = [Self.flag, String(port)] + (suite.map { [$0] } ?? [])
        process.standardInput = pipe
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return }
        self.process = process
        self.pipe = pipe
    }

    /// The proxy settings are back: the guard ends without changing anything.
    func stop() {
        try? pipe?.fileHandleForWriting.write(contentsOf: Self.allDone)
        letGo()
    }

    /// Closes the pipe with no word, as the end of the app does.
    func letGo() {
        try? pipe?.fileHandleForWriting.close()
        pipe = nil
        process = nil
    }

    // MARK: - In the guard's own process

    static var requested: Bool { CommandLine.arguments.dropFirst().first == flag }

    static func run() {
        // Ending every process named ZapretMac must not end the guard before its work.
        for signal in [SIGTERM, SIGINT, SIGHUP] { Darwin.signal(signal, SIG_IGN) }
        let arguments = CommandLine.arguments
        guard arguments.count > 2, let startPort = Int(arguments[2]) else { return }
        let suite = arguments.count > 3 ? arguments[3] : nil
        guard FileHandle.standardInput.readDataToEndOfFile() != allDone else { return }
        guard let defaults = suite == nil ? .standard : UserDefaults(suiteName: suite) else { return }
        let lock = open(lockPath, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        flock(lock, LOCK_EX)
        let proxy = SystemProxy(defaults: defaults, networksetup: SystemProxy.testNetworksetup)
        let port = defaults.integer(forKey: "port")
        proxy.restoreNow()
        proxy.pauseManualNow(port: port > 0 ? port : startPort)
        defaults.synchronize()
    }

    // MARK: - The next launch

    private static var lockPath: String {
        NSTemporaryDirectory() + "com.gorlev.zapretmac.proxy-guard" + Prefs.slotSuffix + ".lock"
    }

    /// Waits, a few seconds at most, while the guard of a crashed app still
    /// works, so the two never change the settings at the same time.
    static func waitForEarlier() async {
        let lock = open(lockPath, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0 else { return }
        defer { close(lock) }
        for _ in 0..<50 where flock(lock, LOCK_EX | LOCK_NB) != 0 { try? await Task.sleep(for: .milliseconds(100)) }
    }
}
