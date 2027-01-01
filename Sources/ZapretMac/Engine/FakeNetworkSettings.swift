import Foundation
import Synchronization

/// A pretend `networksetup` for the self-test, which must never change the
/// Mac's own network settings. Keeps the SOCKS proxy of two services.
nonisolated final class FakeNetworkSettings: Sendable {
    private struct Service { var server = "", port = 0, on = false }
    private struct State { var services: [String: Service] = ["Wi-Fi": Service(), "USB LAN": Service()]; var refuses = false; var changes: [String] = []; var password: Bool?; var prompts = 0 }
    private let state = Mutex(State())

    var refuses: Bool {
        get { state.withLock { $0.refuses } }
        set { state.withLock { $0.refuses = newValue } }
    }
    /// The answer to the password prompt: given, cancelled, or nil while it stays open.
    var password: Bool? {
        get { state.withLock { $0.password } }
        set { state.withLock { $0.password = newValue } }
    }
    /// How many times a password was asked for.
    var prompts: Int { state.withLock { $0.prompts } }

    func askAdmin(_ commands: [[String]]) -> (status: Int32, output: String) {
        state.withLock { $0.prompts += 1 }
        while password == nil { usleep(10_000) }
        guard password == true else { return (1, "User canceled. (-128)") }
        for command in commands {
            let result = run(command, isAdmin: true)
            if result.status != 0 { return result }
        }
        return (0, "")
    }

    func set(_ name: String, server: String, port: Int, on: Bool) {
        state.withLock { $0.services[name] = Service(server: server, port: port, on: on) }
    }
    func rename(_ name: String, to new: String) { state.withLock { $0.services[new] = $0.services.removeValue(forKey: name) } }
    func isOn(_ name: String) -> Bool { state.withLock { $0.services[name]?.on == true } }
    func server(_ name: String) -> String { state.withLock { $0.services[name]?.server ?? "" } }
    /// The latest commands that change something, for a failed check's detail.
    var changes: String { state.withLock { $0.changes.suffix(12).joined(separator: " | ") } }
    var summary: String {
        state.withLock { $0.services.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.server):\($0.value.port) \($0.value.on)" }.joined(separator: ", ") }
    }

    func run(_ arguments: [String], isAdmin: Bool = false) -> (status: Int32, output: String) {
        state.withLock { state in
            if arguments == ["-listallnetworkservices"] {
                return (0, "An asterisk (*) denotes that a network service is disabled.\n" + state.services.keys.sorted().joined(separator: "\n"))
            }
            guard arguments.count > 1, let service = state.services[arguments[1]] else { return (4, "** Error: The parameters were not valid.") }
            let name = arguments[1]
            if arguments[0].hasPrefix("-set") { state.changes.append(arguments.joined(separator: " ")) }
            if arguments[0].hasPrefix("-set"), state.refuses, !isAdmin { return (14, "** Error: Command requires admin privileges.") }
            switch arguments[0] {
            case "-getsocksfirewallproxy":
                return (0, "Enabled: \(service.on ? "Yes" : "No")\nServer: \(service.server)\nPort: \(service.port)\nAuthenticated Proxy Enabled: 0")
            case "-getautoproxyurl": return (0, "URL: (null)\nEnabled: No")
            // Like the real one, setting an address also turns the proxy on.
            case "-setsocksfirewallproxy": state.services[name] = Service(server: arguments[2], port: Int(arguments[3]) ?? 0, on: true)
            case "-setsocksfirewallproxystate": state.services[name]?.on = arguments[2] == "on"
            default: break
            }
            return (0, "")
        }
    }
}
