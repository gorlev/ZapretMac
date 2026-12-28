import Foundation

/// The public resolvers offered for encrypted DNS. URLs and addresses are the
/// ones each provider documents for its standard service.
public enum DNSProvider: String, CaseIterable, Identifiable, Sendable {
    case cloudflare, google, quad9

    public var id: String { rawValue }

    /// A brand name, the same in every language.
    public var name: String {
        switch self {
        case .cloudflare: "Cloudflare"
        case .google: "Google"
        case .quad9: "Quad9"
        }
    }

    /// The DNS-over-HTTPS address (RFC 8484).
    public var serverURL: URL {
        switch self {
        // developers.cloudflare.com/1.1.1.1/encryption/dns-over-https/make-api-requests
        case .cloudflare: URL(string: "https://cloudflare-dns.com/dns-query")!
        // developers.google.com/speed/public-dns/docs/doh
        case .google: URL(string: "https://dns.google/dns-query")!
        // quad9.net/service/service-addresses-and-features
        case .quad9: URL(string: "https://dns.quad9.net/dns-query")!
        }
    }

    /// Where to reach the server without looking its name up first.
    public var serverAddresses: [String] {
        switch self {
        // developers.cloudflare.com/1.1.1.1/ip-addresses
        case .cloudflare: ["1.1.1.1", "1.0.0.1", "2606:4700:4700::1111", "2606:4700:4700::1001"]
        // developers.google.com/speed/public-dns/docs/using
        case .google: ["8.8.8.8", "8.8.4.4", "2001:4860:4860::8888", "2001:4860:4860::8844"]
        // quad9.net/service/service-addresses-and-features (malware blocking, DNSSEC)
        case .quad9: ["9.9.9.9", "149.112.112.112", "2620:fe::fe", "2620:fe::9"]
        }
    }

    /// The profile's UUID. It differs per provider and never changes.
    var profileUUID: String {
        switch self {
        case .cloudflare: "9E0C3B52-6F0B-4C55-9D0E-2B7A51C4F101"
        case .google: "9E0C3B52-6F0B-4C55-9D0E-2B7A51C4F102"
        case .quad9: "9E0C3B52-6F0B-4C55-9D0E-2B7A51C4F103"
        }
    }
}

/// The configuration profile that turns encrypted DNS on for the whole Mac.
/// Keys: Apple's Device Management docs, TopLevel and DNSSettings.
public enum DNSProfile {
    /// One identifier for every provider, so a new choice replaces the old profile.
    public static let identifier = "com.gorlev.zapretmac.encrypted-dns"
    public static let payloadType = "com.apple.dnsSettings.managed"
    /// The payload keeps its identifier and UUID: macOS then updates it in place.
    static let payloadIdentifier = identifier + ".settings"
    static let payloadUUID = "9E0C3B52-6F0B-4C55-9D0E-2B7A51C4F100"

    public static let fileName = "ZapretMac Encrypted DNS.mobileconfig"

    /// The .mobileconfig file. It is unsigned, and the person can remove it.
    public static func data(for provider: DNSProvider) throws -> Data {
        let name = String(localized: "Encrypted DNS (\(provider.name))", bundle: .main)
        let about = String(localized: "Sends this Mac's DNS lookups to \(provider.name) over HTTPS. Made by ZapretMac. Remove this profile to go back to your network's DNS.", bundle: .main)
        let payload: [String: Any] = [
            "PayloadType": payloadType,
            "PayloadVersion": 1,
            "PayloadIdentifier": payloadIdentifier,
            "PayloadUUID": payloadUUID,
            "PayloadDisplayName": name,
            "DNSSettings": [
                "DNSProtocol": "HTTPS",
                "ServerURL": provider.serverURL.absoluteString,
                "ServerAddresses": provider.serverAddresses,
            ] as [String: Any],
        ]
        let profile: [String: Any] = [
            "PayloadType": "Configuration",
            "PayloadVersion": 1,
            "PayloadIdentifier": identifier,
            "PayloadUUID": provider.profileUUID,
            "PayloadDisplayName": name,
            "PayloadDescription": about,
            "PayloadOrganization": "ZapretMac",
            "PayloadScope": "System",
            "PayloadContent": [payload],
        ]
        return try PropertyListSerialization.data(fromPropertyList: profile, format: .xml, options: 0)
    }
}

/// How the system looked a name up, as macOS reports it for a connection.
public struct DNSLookup: Equatable, Sendable {
    public enum Transport: Sendable { case unknown, udp, tcp, tls, https }

    public var transport: Transport
    /// The answer came from the cache, so it can be older than a DNS change.
    public var isCached: Bool

    public init(transport: Transport, isCached: Bool) {
        self.transport = transport
        self.isCached = isCached
    }
}

public enum EncryptedDNSStatus: Equatable, Sendable {
    case encrypted, notEncrypted
    /// No lookup said how it was made: show nothing.
    case unknown

    /// The first fresh lookup decides, then the first cached one.
    public init(lookups: [DNSLookup]) {
        let known = lookups.filter { $0.transport != .unknown }
        switch (known.first { !$0.isCached } ?? known.first)?.transport {
        case .https, .tls: self = .encrypted
        case .udp, .tcp: self = .notEncrypted
        case .unknown, nil: self = .unknown
        }
    }
}
