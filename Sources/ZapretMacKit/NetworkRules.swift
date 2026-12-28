import Foundation

/// What a saved network does with the bypass.
public enum NetworkBypass: String, Codable, Sendable, CaseIterable {
    case leave, on, off
}

/// A network the person saved, and what to use on it.
public struct SavedNetwork: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    /// The Wi-Fi name it is recognized by.
    public var ssid: String
    /// "preset:<id>" or "custom:<uuid>"; nil leaves the strategy alone.
    public var strategy: String?
    public var bypass: NetworkBypass

    public init(id: UUID = UUID(), name: String, ssid: String, strategy: String? = nil, bypass: NetworkBypass = .leave) {
        self.id = id
        self.name = name
        self.ssid = ssid
        self.strategy = strategy
        self.bypass = bypass
    }

    var isOn: Bool? {
        switch bypass {
        case .leave: nil
        case .on: true
        case .off: false
        }
    }
}

/// The two things a network can set.
public struct BypassSetting: Equatable, Sendable {
    public var strategy: String
    public var isOn: Bool

    public init(strategy: String, isOn: Bool) {
        self.strategy = strategy
        self.isOn = isOn
    }
}

/// Decides what to apply when this Mac joins a network, and what to put back
/// when it leaves. Pure: the app reports, and carries out the answer.
///
/// - Joining a saved network applies what it sets. What it leaves alone is the
///   general setting.
/// - The general value of each thing a network sets is kept, and comes back on
///   the first network that does not set it.
/// - Nothing happens while the Mac stays on a network, so a manual change lasts
///   until it joins another one. It changes neither the saved network nor the
///   general value. A change to something the network leaves alone is an
///   ordinary, general change.
/// - Being offline is not another network.
/// - Opening the app counts as joining.
public struct NetworkSwitcher: Equatable, Sendable {
    /// The network the Mac is on, or was on before it went offline.
    public enum Place: Equatable, Sendable {
        /// On Wi-Fi with this name.
        case known(String)
        /// Everything else: Ethernet, or a Wi-Fi name the app cannot read.
        /// These are not told apart.
        case unknown
    }

    /// nil until the first network after launch.
    public private(set) var place: Place?
    /// The general strategy while a network's own is in use. Saved by the app,
    /// so quitting on a saved network does not lose it.
    public private(set) var generalStrategy: String?
    /// The general on/off state while a network sets it. Not saved: at launch
    /// it is "turn the bypass on when ZapretMac opens".
    public private(set) var generalIsOn: Bool?

    public init(generalStrategy: String? = nil) {
        self.generalStrategy = generalStrategy
    }

    /// The saved network the Mac is on.
    public func current(in saved: [SavedNetwork]) -> SavedNetwork? {
        guard case .known(let ssid) = place else { return nil }
        return saved.first { $0.ssid == ssid }
    }

    /// The Mac is on `next` now. Returns what should be in force; equal to
    /// `now` when there is nothing to do.
    public mutating func joined(_ next: Place, saved: [SavedNetwork], now: BypassSetting) -> BypassSetting {
        if place == next { return now }
        place = next
        let network = current(in: saved)
        return BypassSetting(strategy: Self.settle(network?.strategy, general: &generalStrategy, now: now.strategy),
                             isOn: Self.settle(network?.isOn, general: &generalIsOn, now: now.isOn))
    }

    /// The app opened. `turnsOn`: "turn the bypass on when ZapretMac opens".
    /// `place` is nil while the network is not known yet: the general on/off
    /// state applies until `joined` says more.
    public mutating func launched(on place: Place?, saved: [SavedNetwork], strategy: String, turnsOn: Bool) -> BypassSetting {
        self.place = nil
        generalIsOn = nil
        let now = BypassSetting(strategy: strategy, isOn: turnsOn)
        guard let place else { return now }
        return joined(place, saved: saved, now: now)
    }

    /// The saved networks were edited. Only what changed for the network the
    /// Mac is on applies, so a new name does not undo a manual change.
    public mutating func edited(from old: [SavedNetwork], to new: [SavedNetwork], now: BypassSetting) -> BypassSetting {
        let before = current(in: old), after = current(in: new)
        var next = now
        if before?.strategy != after?.strategy {
            next.strategy = Self.settle(after?.strategy, general: &generalStrategy, now: now.strategy)
        }
        if before?.isOn != after?.isOn {
            next.isOn = Self.settle(after?.isOn, general: &generalIsOn, now: now.isOn)
        }
        return next
    }

    /// The general strategy was replaced as a whole (an imported backup).
    /// Returns the strategy to use now.
    public mutating func setGeneral(strategy: String, now: String) -> String {
        guard generalStrategy != nil else { return strategy }
        generalStrategy = strategy
        return now
    }

    /// `wanted` with the general value kept aside, or the general value back.
    private static func settle<T>(_ wanted: T?, general: inout T?, now: T) -> T {
        let base = general ?? now
        general = wanted == nil ? nil : base
        return wanted ?? base
    }
}

/// Whether the app may read the Wi-Fi name. macOS counts it as location.
public enum WiFiNameAccess: Equatable, Sendable {
    case notAsked, allowed, denied
    /// Location Services is off for the whole Mac.
    case servicesOff
}

/// One look at the network that carries this Mac's traffic.
public enum NetworkReading: Equatable, Sendable {
    /// What the traffic goes through, below any VPN.
    public enum Carrier: Equatable, Sendable {
        case none, wifi
        /// Ethernet, or a phone or adapter on a cable.
        case wired
    }

    case offline
    case wired
    case wifi(String)
    /// On Wi-Fi, and macOS gives no name: it is still connecting, or the app
    /// has no access.
    case unnamedWiFi

    /// The Wi-Fi name counts only when Wi-Fi carries the traffic, so a Mac with
    /// Ethernet and Wi-Fi on is on Ethernet.
    public init(carrier: Carrier, name: String?) {
        self = switch carrier {
        case .none: .offline
        case .wired: .wired
        case .wifi: if let name, !name.isEmpty { .wifi(name) } else { .unnamedWiFi }
        }
    }

    /// Seconds to wait before each look after a change: the first lets the
    /// network settle, the rest give a new Wi-Fi time to show its name.
    public static let waits: [Double] = [1.5, 2, 4]

    /// nil: nothing to act on. Offline is no other network, and a missing name
    /// counts only at the last look.
    public func place(isLast: Bool) -> NetworkSwitcher.Place? {
        switch self {
        case .offline: nil
        case .wired: .unknown
        case .wifi(let name): .known(name)
        case .unnamedWiFi: isLast ? .unknown : nil
        }
    }
}
