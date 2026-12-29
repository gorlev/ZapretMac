import Foundation

/// How the running copy of the app is signed.
public enum CopySignature: Equatable, Sendable {
    /// The download: signed with no certificate.
    case adHoc
    /// Built from source with the person's own certificate. Transparent
    /// mode's helper trusts only such a copy, so a download must not replace it.
    case certificate
    /// Not signed, or the signature could not be read.
    case unknown

    public init(isAdHoc: Bool, hasCertificate: Bool, teamID: String?) {
        self = if hasCertificate || teamID?.isEmpty == false { .certificate } else if isAdHoc { .adHoc } else { .unknown }
    }
}

/// Whether this copy installs updates from inside the app, or links to the
/// release page.
public enum UpdateInstall {
    public enum Method: Equatable, Sendable {
        case inApp
        case releasePage(Reason)
    }

    public enum Reason: Equatable, Sendable {
        case testRun
        case signedWithCertificate
        case unknownSignature
        /// No key to check an update with: Info.plist has none, or not a real one.
        case noPublicKey
        case noFeed
        /// The updater did not start, or an update failed since the last check.
        case updaterFailed
    }

    public static func method(signature: CopySignature, publicKey: String?, feed: String?,
                              isTestRun: Bool, updaterFailed: Bool = false) -> Method {
        if isTestRun { return .releasePage(.testRun) }
        switch signature {
        case .adHoc: break
        case .certificate: return .releasePage(.signedWithCertificate)
        case .unknown: return .releasePage(.unknownSignature)
        }
        guard isPublicKey(publicKey) else { return .releasePage(.noPublicKey) }
        guard let feed, let url = URL(string: feed), url.scheme == "https", url.host?.isEmpty == false else {
            return .releasePage(.noFeed)
        }
        return updaterFailed ? .releasePage(.updaterFailed) : .inApp
    }

    /// An EdDSA (ed25519) public key is 32 bytes, written in base64.
    public static func isPublicKey(_ text: String?) -> Bool {
        text.flatMap { Data(base64Encoded: $0) }?.count == 32
    }
}

/// The bypass comes back after an update the way it was. Saved right before
/// the app quits for the update, and used once by the next launch.
public struct UpdateResume: Codable, Equatable, Sendable {
    /// The new version opens within seconds. A later launch is an ordinary one.
    public static let limit: TimeInterval = 10 * 60

    public let wasOn: Bool
    public let savedAt: Date

    public init(wasOn: Bool, savedAt: Date) {
        self.wasOn = wasOn
        self.savedAt = savedAt
    }

    /// On or off after the relaunch, or nil when this is too old to count.
    public func bypass(at now: Date) -> Bool? {
        (0...Self.limit).contains(now.timeIntervalSince(savedAt)) ? wasOn : nil
    }
}
