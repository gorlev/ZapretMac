import Foundation
import Network
import Testing
@testable import ZapretMacKit

struct EncryptedDNSTests {
    private func parse(_ provider: DNSProvider) throws -> [String: Any] {
        let data = try DNSProfile.data(for: provider)
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    private func payload(_ profile: [String: Any]) throws -> [String: Any] {
        let content = try #require(profile["PayloadContent"] as? [[String: Any]])
        #expect(content.count == 1)
        return try #require(content.first)
    }

    @Test(arguments: DNSProvider.allCases)
    func profileHasTheRequiredKeys(provider: DNSProvider) throws {
        let profile = try parse(provider)
        #expect(profile["PayloadType"] as? String == "Configuration")
        #expect(profile["PayloadVersion"] as? Int == 1)
        #expect(profile["PayloadIdentifier"] as? String == DNSProfile.identifier)
        #expect(UUID(uuidString: profile["PayloadUUID"] as? String ?? "") != nil)
        #expect((profile["PayloadDisplayName"] as? String)?.contains(provider.name) == true)

        let dns = try payload(profile)
        #expect(dns["PayloadType"] as? String == "com.apple.dnsSettings.managed")
        #expect(dns["PayloadVersion"] as? Int == 1)
        #expect(UUID(uuidString: dns["PayloadUUID"] as? String ?? "") != nil)
        #expect(dns["PayloadUUID"] as? String != profile["PayloadUUID"] as? String)
        #expect(dns["PayloadIdentifier"] as? String != profile["PayloadIdentifier"] as? String)

        let settings = try #require(dns["DNSSettings"] as? [String: Any])
        #expect(settings["DNSProtocol"] as? String == "HTTPS")
        #expect(settings["ServerURL"] as? String == provider.serverURL.absoluteString)
        #expect(settings["ServerAddresses"] as? [String] == provider.serverAddresses)
        // ServerName is for DNS over TLS only.
        #expect(settings["ServerName"] == nil)
    }

    @Test(arguments: DNSProvider.allCases)
    func thePersonCanAlwaysRemoveIt(provider: DNSProvider) throws {
        let profile = try parse(provider)
        #expect(profile["PayloadRemovalDisallowed"] == nil)
        #expect(try payload(profile)["ProhibitDisablement"] == nil)
    }

    @Test func anotherProviderReplacesTheProfile() throws {
        let profiles = try DNSProvider.allCases.map(parse)
        #expect(Set(profiles.compactMap { $0["PayloadIdentifier"] as? String }).count == 1)
        #expect(Set(profiles.compactMap { $0["PayloadUUID"] as? String }).count == DNSProvider.allCases.count)
        #expect(Set(try profiles.compactMap { try payload($0)["PayloadUUID"] as? String }).count == 1)
        #expect(Set(try profiles.compactMap { try payload($0)["PayloadIdentifier"] as? String }).count == 1)
    }

    @Test(arguments: DNSProvider.allCases)
    func theSameProviderGivesTheSameProfile(provider: DNSProvider) throws {
        #expect(try parse(provider) as NSDictionary == parse(provider) as NSDictionary)
    }

    @Test(arguments: DNSProvider.allCases)
    func addressesAreValid(provider: DNSProvider) {
        #expect(provider.serverURL.scheme == "https")
        #expect(provider.serverAddresses.filter { IPv4Address($0) != nil }.count == 2)
        #expect(provider.serverAddresses.filter { IPv6Address($0) != nil }.count == 2)
    }

    @Test func statusComesFromKnownLookups() {
        #expect(EncryptedDNSStatus(lookups: []) == .unknown)
        #expect(EncryptedDNSStatus(lookups: [.init(transport: .unknown, isCached: true)]) == .unknown)
        #expect(EncryptedDNSStatus(lookups: [.init(transport: .https, isCached: false)]) == .encrypted)
        #expect(EncryptedDNSStatus(lookups: [.init(transport: .tls, isCached: true)]) == .encrypted)
        #expect(EncryptedDNSStatus(lookups: [.init(transport: .udp, isCached: true)]) == .notEncrypted)
        #expect(EncryptedDNSStatus(lookups: [.init(transport: .tcp, isCached: false)]) == .notEncrypted)
    }

    @Test func aFreshLookupBeatsACachedOne() {
        #expect(EncryptedDNSStatus(lookups: [.init(transport: .udp, isCached: true),
                                             .init(transport: .unknown, isCached: false),
                                             .init(transport: .https, isCached: false)]) == .encrypted)
    }
}
