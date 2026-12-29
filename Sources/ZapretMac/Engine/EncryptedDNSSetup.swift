import AppKit
import Network
import Synchronization
import ZapretMacKit

/// Hands the encrypted DNS profile to macOS and finds out whether this Mac's
/// lookups are encrypted. Only the person installs, approves, or removes it.
enum EncryptedDNSSetup {
    /// System Settings > General > Device Management.
    static let deviceManagementURL = URL(string: "x-apple.systempreferences:com.apple.Profiles-Settings.extension")!

    /// Writes the profile next to the app's other files.
    static func writeProfile(for provider: DNSProvider) throws -> URL {
        let url = Store.directory.appending(path: DNSProfile.fileName)
        try DNSProfile.data(for: provider).write(to: url, options: .atomic)
        return url
    }

    /// Opens the profile, so macOS lists it as downloaded, then Device
    /// Management, where the person reviews it. Test runs only write the file.
    static func openProfile(for provider: DNSProvider) async throws {
        let url = try writeProfile(for: provider)
        guard !Store.isOverridden else { return }
        _ = try await NSWorkspace.shared.open(url, configuration: NSWorkspace.OpenConfiguration())
        openDeviceManagement()
    }

    static func openDeviceManagement() {
        guard !Store.isOverridden else { return }
        NSWorkspace.shared.open(deviceManagementURL)
    }

    // MARK: - Status

    /// What Settings last found; nil until it looked. For a problem report.
    static var lastStatus: EncryptedDNSStatus?

    /// Sites no filter blocks. Several, since a cached answer may not say how it was made.
    nonisolated static let probeHosts = ["iana.org", "example.com", "example.net"]

    /// Whether the system resolver encrypts its lookups now.
    @concurrent nonisolated static func status() async -> EncryptedDNSStatus {
        var lookups: [DNSLookup] = []
        for host in probeHosts where !Task.isCancelled {
            guard let lookup = await lookup(host) else { continue }
            lookups.append(lookup)
            if lookup.transport != .unknown && !lookup.isCached { break }
        }
        return EncryptedDNSStatus(lookups: lookups)
    }

    /// Whether the provider answers on this network, asked the way the profile
    /// would: at its own addresses. Affects this one connection only.
    @concurrent nonisolated static func answers(_ provider: DNSProvider) async -> Bool {
        guard let lookup = await lookup(probeHosts[0], through: provider) else { return false }
        return EncryptedDNSStatus(lookups: [lookup]) == .encrypted
    }

    /// Connects to `host`, sends nothing, and returns how macOS says it looked
    /// the name up. nil when there is no connection.
    nonisolated static func lookup(_ host: String, through provider: DNSProvider? = nil, timeout: TimeInterval = 5) async -> DNSLookup? {
        let parameters = NWParameters.tcp
        parameters.preferNoProxies = true
        // A new context each time: a repeated lookup in the shared one comes
        // from the app's own cache, which does not say how it was made.
        let context = NWParameters.PrivacyContext(description: "Encrypted DNS check")
        if let provider {
            let addresses = provider.serverAddresses.map { NWEndpoint.hostPort(host: NWEndpoint.Host($0), port: 443) }
            context.requireEncryptedNameResolution(true, fallbackResolver: .https(provider.serverURL, serverAddresses: addresses))
        }
        parameters.setPrivacyContext(context)
        let queue = DispatchQueue(label: "EncryptedDNSSetup.lookup")
        let connection = NWConnection(host: NWEndpoint.Host(host), port: 443, using: parameters)
        let done = Mutex(false)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<DNSLookup?, Never>) in
                @Sendable func end(_ lookup: DNSLookup?) {
                    guard done.withLock({ old in defer { old = true }; return !old }) else { return }
                    connection.cancel()
                    continuation.resume(returning: lookup)
                }
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        connection.requestEstablishmentReport(queue: queue) { report in
                            end(report?.resolutions.first.map(DNSLookup.init))
                        }
                    case .failed, .cancelled: end(nil)
                    default: break
                    }
                }
                connection.start(queue: queue)
                queue.asyncAfter(deadline: .now() + timeout) { end(nil) }
            }
        } onCancel: {
            connection.cancel()
        }
    }
}

private extension DNSLookup {
    nonisolated init(_ resolution: NWConnection.EstablishmentReport.Resolution) {
        let transport: Transport = switch resolution.dnsProtocol {
        case .udp: .udp
        case .tcp: .tcp
        case .tls: .tls
        case .https: .https
        default: .unknown
        }
        self.init(transport: transport, isCached: resolution.source != .query)
    }
}
