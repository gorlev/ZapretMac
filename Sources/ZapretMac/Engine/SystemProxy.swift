import Foundation
import Observation
import ZapretMacKit

/// Points the Mac's proxy settings (System Settings > Network > Proxies) at
/// tpws: the SOCKS proxy for every site, or an automatic proxy
/// configuration (PAC) for only the listed ones. Puts back what was there
/// before. The previous settings are saved, so `ProxyGuard` can undo a crash
/// or forced quit, or else the next launch.
///
/// A person can also enter tpws's address in System Settings. Nothing answers
/// there once the bypass stops, and then no site opens at all, so that proxy
/// is paused with the bypass and comes back with it.
@Observable
final class SystemProxy {
    private(set) var isApplied = false
    private(set) var isBusy = false
    private(set) var lastError: String?
    /// The network services last changed. People can rename them, so a problem report takes them out.
    private(set) var serviceNames: [String] = []
    /// The mode in use while applied.
    private(set) var mode: ProxyMode?

    /// Runs `networksetup` with the arguments. The self-test passes a pretend one.
    typealias Networksetup = @Sendable ([String]) -> (status: Int32, output: String)

    private let defaults: UserDefaults
    private let networksetup: Networksetup
    /// Only the real one may ask for an administrator.
    private let canAskAdmin: Bool
    private let savedKey = "systemProxy.saved"
    private let pausedKey = "systemProxy.paused"

    /// With no `networksetup`, changes the Mac's own settings.
    init(defaults: UserDefaults, networksetup: Networksetup? = nil) {
        self.defaults = defaults
        self.networksetup = networksetup ?? { Self.run("/usr/sbin/networksetup", $0) }
        canAskAdmin = networksetup == nil
        isApplied = defaults.data(forKey: savedKey) != nil
    }

    /// Previous SOCKS and auto-proxy settings per network service, saved before applying.
    private var saved: [String: ProxyState]? {
        get { defaults.data(forKey: savedKey).flatMap { try? JSONDecoder().decode([String: ProxyState].self, from: $0) } }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: savedKey)
            } else {
                defaults.removeObject(forKey: savedKey)
            }
        }
    }

    /// Services whose proxy the person set to tpws themselves, turned off while the bypass is off.
    private(set) var paused: [String] {
        get { defaults.stringArray(forKey: pausedKey) ?? [] }
        set { if newValue.isEmpty { defaults.removeObject(forKey: pausedKey) } else { defaults.set(newValue, forKey: pausedKey) } }
    }

    /// Reads the saved state again: the guard of a crashed app may have put the settings back.
    func reload() { isApplied = saved != nil }

    /// SOCKS mode with no `pacURL`, PAC mode with one. Applying while
    /// applied switches the mode and keeps the settings saved the first time.
    func apply(port: Int, pacURL: URL? = nil) async {
        isBusy = true
        defer { isBusy = false }
        lastError = nil
        let services = await services()
        serviceNames = services
        guard !services.isEmpty else {
            lastError = String(localized: "No active network service found.")
            return
        }
        if saved == nil {
            var previous: [String: ProxyState] = [:]
            for service in services {
                previous[service] = await state(of: service)
            }
            saved = previous
        }
        let newMode: ProxyMode = pacURL == nil ? .socks : .pac
        let commands = ProxyCommands.apply(services: services, mode: newMode, port: port, pacURL: pacURL?.absoluteString)
        if let error = await runAll(commands) {
            lastError = error
            if !isApplied {
                saved = nil
                mode = nil
            }
        } else {
            isApplied = true
            mode = newMode
            paused = []
        }
    }

    func restore() async {
        lastError = nil
        guard let previous = saved else { isApplied = false; return }
        serviceNames = Array(previous.keys)
        isBusy = true
        defer { isBusy = false }
        let run = networksetup
        let existing = await Task.detached { Self.existing(previous, run) }.value
        if let error = await runAll(ProxyCommands.restore(existing)) {
            lastError = error
        } else {
            saved = nil
            isApplied = false
            mode = nil
        }
    }

    /// At quit: blocks until the proxy is back, without an admin prompt. What
    /// macOS refuses stays saved for the next launch.
    func restoreNow() {
        guard let previous = saved else { return }
        var refused = false
        for command in ProxyCommands.restore(Self.existing(previous, networksetup)) where Self.failed(networksetup(command)) {
            refused = true
        }
        guard !refused else { return }
        saved = nil
        isApplied = false
        mode = nil
    }

    /// The bypass stopped: turns off every SOCKS proxy still set to tpws's port.
    func pauseManual(port: Int) async {
        let run = networksetup
        let services = await Task.detached { Self.pointing(to: port, run) }.value
        guard !services.isEmpty else { return }
        serviceNames = services
        isBusy = true
        defer { isBusy = false }
        if let error = await runAll(ProxyCommands.pause(services: services)) { lastError = error } else { paused = services }
    }

    /// `pauseManual` at quit: blocks, without an admin prompt.
    func pauseManualNow(port: Int) {
        let services = Self.pointing(to: port, networksetup)
            .filter { service in !ProxyCommands.pause(services: [service]).contains { Self.failed(networksetup($0)) } }
        if !services.isEmpty { paused = services }
    }

    /// The bypass runs again: turns the paused proxies back on, except those
    /// the person changed or removed in the meantime.
    func resumeManual(port: Int) async {
        let wanted = paused
        guard !wanted.isEmpty else { return }
        let existing = Set(await services())
        serviceNames = wanted
        var services: [String] = []
        for service in wanted where existing.contains(service) {
            let state = await state(of: service)
            if !state.enabled, state.server == "127.0.0.1", state.autoProxyEnabled != true { services.append(service) }
        }
        isBusy = true
        defer { isBusy = false }
        if let error = await runAll(ProxyCommands.resume(services: services, port: port)) { lastError = error } else { paused = [] }
    }

    // MARK: - networksetup

    private func services() async -> [String] {
        let run = networksetup
        return await Task.detached { ProxyState.services(fromList: run(["-listallnetworkservices"]).output) }.value
    }

    private func state(of service: String) async -> ProxyState {
        let run = networksetup
        return await Task.detached {
            var state = ProxyState(networksetupOutput: run(["-getsocksfirewallproxy", service]).output)
                ?? ProxyState(enabled: false, server: "", port: 0)
            state.readAutoProxy(run(["-getautoproxyurl", service]).output)
            return state
        }.value
    }

    /// The saved services macOS still has. A renamed or removed one fails every
    /// command, and would keep the others from being restored.
    nonisolated private static func existing(_ previous: [String: ProxyState], _ run: Networksetup) -> [String: ProxyState] {
        let names = Set(ProxyState.services(fromList: run(["-listallnetworkservices"]).output, includingOff: true))
        return names.isEmpty ? previous : previous.filter { names.contains($0.key) }
    }

    nonisolated private static func pointing(to port: Int, _ run: Networksetup) -> [String] {
        ProxyState.services(fromList: run(["-listallnetworkservices"]).output).filter {
            ProxyState(networksetupOutput: run(["-getsocksfirewallproxy", $0]).output)?.points(to: port) == true
        }
    }

    nonisolated private static func failed(_ result: (status: Int32, output: String)) -> Bool {
        result.status != 0 || result.output.localizedCaseInsensitiveContains("error")
            || result.output.localizedCaseInsensitiveContains("admin")
    }

    /// Runs each command as the user. If macOS refuses, runs them all once
    /// more with one administrator prompt. Returns an error message, or nil.
    private func runAll(_ commands: [[String]]) async -> String? {
        let networksetup = networksetup, canAskAdmin = canAskAdmin
        return await Task.detached {
            guard commands.contains(where: { Self.failed(networksetup($0)) }) else { return nil }
            guard canAskAdmin else { return "refused" }
            let script = commands.map { command in
                (["/usr/sbin/networksetup"] + command).map(Self.shellQuote).joined(separator: " ")
            }.joined(separator: " && ")
            let apple = "do shell script \"\(script.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges"
            let result = Self.run("/usr/bin/osascript", ["-e", apple])
            if result.status == 0 { return nil }
            return result.output.contains("-128") ? String(localized: "Cancelled.") : String(localized: "Could not change the proxy: \(result.output.trimmingCharacters(in: .whitespacesAndNewlines))")
        }.value
    }

    nonisolated private static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// For test runs: a Mac with no network services, so nothing is read or changed.
    nonisolated static let noNetworksetup: Networksetup = { _ in (0, "") }

    /// What a test run uses in place of `networksetup`: the program in
    /// NETWORKSETUP_PATH, or nothing. nil in the real app.
    static var testNetworksetup: Networksetup? {
        guard Store.isOverridden else { return nil }
        guard let path = testProgram else { return noNetworksetup }
        return { run(path, $0) }
    }

    static var testProgram: String? {
        guard let path = ProcessInfo.processInfo.environment["NETWORKSETUP_PATH"], !path.isEmpty else { return nil }
        return path
    }

    nonisolated private static func run(_ path: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (-1, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
