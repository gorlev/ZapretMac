import Foundation
import Observation
import SystemConfiguration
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
    /// Shown as it is. The app replaces it when it can say what to do.
    var lastError: String?
    /// The network services last changed. People can rename them, so a problem report takes them out.
    private(set) var serviceNames: [String] = []
    /// The mode in use while applied.
    private(set) var mode: ProxyMode?

    /// Runs `networksetup` with the arguments. The self-test passes a pretend one.
    typealias Networksetup = @Sendable ([String]) -> (status: Int32, output: String)

    /// Runs the commands once more after one administrator password.
    typealias AskAdmin = @Sendable ([[String]]) -> (status: Int32, output: String)

    private let defaults: UserDefaults
    private let networksetup: Networksetup
    private let askAdmin: AskAdmin
    private let isReal: Bool
    private let savedKey = "systemProxy.saved"
    private let pausedKey = "systemProxy.paused"

    /// With no `networksetup`, changes the Mac's own settings.
    /// Only then may macOS ask for a password; test runs bring their own answer.
    init(defaults: UserDefaults, networksetup: Networksetup? = nil, askAdmin: AskAdmin? = nil) {
        self.defaults = defaults
        self.networksetup = networksetup ?? { Self.run("/usr/sbin/networksetup", $0) }
        isReal = networksetup == nil
        self.askAdmin = askAdmin ?? (networksetup == nil ? Self.askAdministrator : Self.neverAsks)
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
    /// macOS refuses stays saved for the next launch. False when it was refused.
    @discardableResult
    func restoreNow() -> Bool {
        guard let previous = saved else { return true }
        var refused = false
        for command in ProxyCommands.restore(Self.existing(previous, networksetup)) where Self.failed(networksetup(command)) {
            refused = true
        }
        guard !refused else { return false }
        saved = nil
        isApplied = false
        mode = nil
        return true
    }

    /// Whether a service sends apps to tpws's port, whoever set it. Quick
    /// enough to ask on a click.
    func points(to port: Int) -> Bool {
        isReal ? Self.settingsPoint(to: port) : !Self.pointing(to: port, networksetup).isEmpty
    }

    /// The bypass stops: turns off every SOCKS proxy still set to tpws's port.
    /// False when macOS refused.
    func pauseManual(port: Int) async -> Bool {
        let run = networksetup
        let services = await Task.detached { Self.pointing(to: port, run) }.value
        guard !services.isEmpty else { return true }
        serviceNames = services
        isBusy = true
        defer { isBusy = false }
        if let error = await runAll(ProxyCommands.pause(services: services)) { lastError = error; return false }
        paused = services
        return true
    }

    /// `pauseManual` at quit: blocks, without an admin prompt.
    @discardableResult
    func pauseManualNow(port: Int) -> Bool {
        let pointing = Self.pointing(to: port, networksetup)
        let services = pointing
            .filter { service in !ProxyCommands.pause(services: [service]).contains { Self.failed(networksetup($0)) } }
        if !services.isEmpty { paused = services }
        return services.count == pointing.count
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

    /// The same question to the saved network settings, without starting a program.
    nonisolated private static func settingsPoint(to port: Int) -> Bool {
        guard let preferences = SCPreferencesCreate(nil, "ZapretMac" as CFString, nil),
              let set = SCNetworkSetCopyCurrent(preferences),
              let services = SCNetworkSetCopyServices(set) as? [SCNetworkService] else { return false }
        return services.contains { service in
            guard let proxies = SCNetworkServiceCopyProtocol(service, kSCNetworkProtocolTypeProxies),
                  let settings = SCNetworkProtocolGetConfiguration(proxies) as? [String: Any] else { return false }
            return ProxyState(enabled: settings[kSCPropNetProxiesSOCKSEnable as String] as? Int == 1,
                              server: settings[kSCPropNetProxiesSOCKSProxy as String] as? String ?? "",
                              port: settings[kSCPropNetProxiesSOCKSPort as String] as? Int ?? 0).points(to: port)
        }
    }

    nonisolated private static func failed(_ result: (status: Int32, output: String)) -> Bool {
        result.status != 0 || result.output.localizedCaseInsensitiveContains("error")
            || result.output.localizedCaseInsensitiveContains("admin")
    }

    /// Runs each command as the user. If macOS refuses, runs them all once
    /// more with one administrator prompt. Returns an error message, or nil.
    private func runAll(_ commands: [[String]]) async -> String? {
        let networksetup = networksetup, askAdmin = askAdmin
        return await Task.detached {
            guard commands.contains(where: { Self.failed(networksetup($0)) }) else { return nil }
            let result = askAdmin(commands)
            if result.status == 0 { return nil }
            return result.output.contains("-128") ? Self.cancelled : String(localized: "Could not change the proxy: \(result.output.trimmingCharacters(in: .whitespacesAndNewlines))")
        }.value
    }

    /// What `lastError` says after Cancel in the password prompt.
    nonisolated static var cancelled: String { String(localized: "Cancelled.") }

    nonisolated private static let neverAsks: AskAdmin = { _ in (1, "refused") }

    nonisolated private static let askAdministrator: AskAdmin = { commands in
        let script = commands.map { command in
            (["/usr/sbin/networksetup"] + command).map(shellQuote).joined(separator: " ")
        }.joined(separator: " && ")
        let apple = "do shell script \"\(script.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges"
        return run("/usr/bin/osascript", ["-e", apple])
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

    /// That program also answers for the person: with a password or Cancel.
    static var testAskAdmin: AskAdmin? {
        guard Store.isOverridden, let path = testProgram else { return nil }
        return { commands in
            guard run(path, ["-ask-password"]).status == 0 else { return (1, "User canceled. (-128)") }
            let failure = commands.lazy.map { run(path, ["-with-password"] + $0) }.first { failed($0) }
            return failure ?? (0, "")
        }
    }

    /// And it is told, or asked, what a real run would show or open.
    static func testAnswer(_ arguments: [String]) -> String? {
        guard Store.isOverridden, let path = testProgram else { return nil }
        return run(path, arguments).output.trimmingCharacters(in: .whitespacesAndNewlines)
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
