import Foundation

/// A release version such as "1.2.0". A leading "v" is allowed; anything
/// else that is not dot-separated numbers is refused.
public struct AppVersion: Comparable, Sendable {
    private let parts: [Int]

    public init?(_ text: String) {
        var s = Substring(text)
        if s.hasPrefix("v") { s = s.dropFirst() }
        let pieces = s.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(pieces.count),
              pieces.allSatisfy({ (1...6).contains($0.count) && $0.allSatisfy { $0.isASCII && $0.isNumber } })
        else { return nil }
        var numbers = pieces.compactMap { Int($0) }
        // "1.2" and "1.2.0" are the same version.
        while numbers.last == 0 { numbers.removeLast() }
        parts = numbers
    }

    public static func < (a: AppVersion, b: AppVersion) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }
}

/// A newer version and the page that offers it.
public struct UpdateRelease: Equatable, Sendable {
    /// Without the "v" of the tag.
    public let version: String
    public let url: URL

    public init(version: String, url: URL) {
        self.version = version
        self.url = url
    }
}

public enum UpdateFailure: Equatable, Sendable {
    /// The request got no answer.
    case offline
    /// No release is published (404).
    case noRelease
    case rateLimited
    case server(Int)
    case unreadable
}

public enum UpdateOutcome: Equatable, Sendable {
    case available(UpdateRelease)
    case upToDate
    case failed(UpdateFailure)
}

public enum UpdateCheck {
    public static let latestURL = URL(string: "https://api.github.com/repos/gorlev/ZapretMac/releases/latest")!

    /// The release page for a tag, built here so no address from the answer is opened.
    public static func pageURL(tag: String) -> URL? {
        guard AppVersion(tag) != nil else { return nil }
        return URL(string: "https://github.com/gorlev/ZapretMac/releases/tag/\(tag)")
    }

    /// Only https pages of this project are opened.
    public static func isAllowed(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == "github.com" && url.port == nil
            && url.user == nil && url.password == nil
            && url.path.hasPrefix("/gorlev/ZapretMac/") && !url.pathComponents.contains("..")
    }

    /// Reads GitHub's answer to "the latest release".
    public static func outcome(status: Int, data: Data, current: String) -> UpdateOutcome {
        switch status {
        case 200: break
        case 404: return .failed(.noRelease)
        case 403, 429: return .failed(.rateLimited)
        default: return .failed(.server(status))
        }
        struct Answer: Decodable {
            let tag_name: String
            let draft: Bool?
            let prerelease: Bool?
        }
        guard data.count <= 1 << 20, let answer = try? JSONDecoder().decode(Answer.self, from: data),
              let latest = AppVersion(answer.tag_name), let url = pageURL(tag: answer.tag_name),
              let installed = AppVersion(current) else { return .failed(.unreadable) }
        guard answer.draft != true, answer.prerelease != true, installed < latest else { return .upToDate }
        let tag = answer.tag_name
        return .available(UpdateRelease(version: tag.hasPrefix("v") ? String(tag.dropFirst()) : tag, url: url))
    }
}
