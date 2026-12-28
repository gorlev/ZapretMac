import AppKit
import CoreLocation
import CoreWLAN
import Network
import ZapretMacKit

/// Where the current network's name comes from. Test runs use FakeWiFiName.
protocol WiFiNameSource: AnyObject {
    /// The person answered, or changed the setting in System Settings.
    var onAccessChange: (() -> Void)? { get set }
    /// Never shows the question.
    func access() async -> WiFiNameAccess
    /// Shows macOS's question. Only for a click that asks for it.
    func request()
    func look() async -> NetworkReading
    /// Calls back when the network changes and after sleep, until `stop`.
    func start(onChange: @escaping @MainActor @Sendable () -> Void)
    func stop()
}

/// The real one: the Wi-Fi name from CoreWLAN, which macOS gives only to apps
/// with Location access. The app never starts location updates.
final class SystemWiFiName: NSObject, WiFiNameSource, CLLocationManagerDelegate {
    var onAccessChange: (() -> Void)?
    private var manager: CLLocationManager?
    private var monitor: NWPathMonitor?
    private var wake: (any NSObjectProtocol)?

    /// Made on first use, so a person who saves no network never gets one.
    private var location: CLLocationManager {
        if let manager { return manager }
        let new = CLLocationManager()
        new.delegate = self
        manager = new
        return new
    }

    func access() async -> WiFiNameAccess {
        // Can block, so not on the main thread.
        let servicesOn = await Task.detached { CLLocationManager.locationServicesEnabled() }.value
        guard servicesOn else { return .servicesOff }
        return switch location.authorizationStatus {
        case .notDetermined: .notAsked
        case .authorizedAlways: .allowed
        default: .denied
        }
    }

    func request() { location.requestWhenInUseAuthorization() }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in self.onAccessChange?() }
    }

    /// Without VPN tunnels: the network under them is the one that counts.
    private static func physicalMonitor() -> NWPathMonitor {
        NWPathMonitor(prohibitedInterfaceTypes: [.other, .loopback])
    }

    func look() async -> NetworkReading {
        var path: NWPath?
        for await first in Self.physicalMonitor() { path = first; break }
        // The first interface is the one macOS prefers for traffic.
        guard let path, path.status == .satisfied, let first = path.availableInterfaces.first else {
            return NetworkReading(carrier: .none, name: nil)
        }
        guard first.type == .wifi else { return NetworkReading(carrier: .wired, name: nil) }
        let allowed = await access() == .allowed
        let name = allowed ? CWWiFiClient.shared().interface(withName: first.name)?.ssid() : nil
        return NetworkReading(carrier: .wifi, name: name)
    }

    func start(onChange: @escaping @MainActor @Sendable () -> Void) {
        guard monitor == nil else { return }
        let monitor = Self.physicalMonitor()
        monitor.pathUpdateHandler = { _ in Task { @MainActor in onChange() } }
        monitor.start(queue: .main)
        self.monitor = monitor
        wake = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { onChange() }
        }
    }

    func stop() {
        monitor?.cancel()
        monitor = nil
        if let wake { NSWorkspace.shared.notificationCenter.removeObserver(wake) }
        wake = nil
    }
}

/// A made-up network and permission for test runs and snapshots. It counts
/// what the app does with them.
final class FakeWiFiName: WiFiNameSource {
    var onAccessChange: (() -> Void)?
    var answer = WiFiNameAccess.notAsked
    var carrier = NetworkReading.Carrier.wifi
    var name: String? = "Home"
    private(set) var requests = 0
    private(set) var looks = 0
    private(set) var isWatching = false

    func access() async -> WiFiNameAccess { answer }
    func request() { requests += 1 }

    /// The person answers macOS's question, or changes it in System Settings.
    func set(_ access: WiFiNameAccess) {
        answer = access
        onAccessChange?()
    }

    func look() async -> NetworkReading {
        looks += 1
        return NetworkReading(carrier: carrier, name: answer == .allowed ? name : nil)
    }

    func start(onChange: @escaping @MainActor @Sendable () -> Void) { isWatching = true }
    func stop() { isWatching = false }
}
