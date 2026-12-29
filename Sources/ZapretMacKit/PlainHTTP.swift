import Foundation
import Synchronization

/// Rules for http:// addresses. The app's Info.plist lets any of them load,
/// so the site check can open them. Everything else that downloads goes
/// through `URLSession.secureData`, which keeps them out.
public enum PlainHTTP {
    /// A download that would have gone over plain HTTP.
    public struct Refused: LocalizedError, Equatable {
        public init() {}
        public var errorDescription: String? {
            String(localized: "This address uses or redirects to plain http://, which is not secure. Use an https:// address.", bundle: .main)
        }
    }

    /// Whether a download may use this address: anything but http://, and
    /// http:// only on this Mac or the local network, as macOS itself allows.
    public static func isAllowed(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "http" else { return true }
        return url.host.map { isLocal($0.lowercased()) } ?? false
    }

    /// The port of an http:// address; nil for any other address.
    public static func port(of url: URL?) -> Int? {
        guard let url, url.scheme?.lowercased() == "http" else { return nil }
        return url.port ?? 80
    }

    /// The other site an http:// address led to, or nil. Anyone on the way can
    /// answer plain HTTP, and providers use that to send people to a block page.
    public static func foreignHost(asked: URL, answered: URL?) -> String? {
        guard asked.scheme?.lowercased() == "http",
              let from = asked.host?.lowercased(), let to = answered?.host?.lowercased() else { return nil }
        func bare(_ host: String) -> String { host.hasPrefix("www.") ? String(host.dropFirst(4)) : host }
        let (a, b) = (bare(from), bare(to))
        return a == b || a.hasSuffix("." + b) || b.hasSuffix("." + a) ? nil : to
    }

    /// localhost, a name without a dot, a .local name, or a private,
    /// loopback, or link-local IP address.
    private static func isLocal(_ host: String) -> Bool {
        if host.contains(":") {
            var address = in6_addr()
            guard inet_pton(AF_INET6, String(host.prefix { $0 != "%" }), &address) == 1 else { return false }
            let b = withUnsafeBytes(of: address) { Array($0) }
            if b[0..<10].allSatisfy({ $0 == 0 }), b[10] == 0xff, b[11] == 0xff { return isPrivate(Array(b[12...])) }
            let loopback = b[0..<15].allSatisfy { $0 == 0 } && b[15] == 1
            return loopback || (b[0] == 0xfe && b[1] & 0xc0 == 0x80) || b[0] & 0xfe == 0xfc
        }
        if host.hasSuffix(".local") || host.hasSuffix(".local.") { return true }
        // A number is another way to write an IPv4 address, not a name.
        if !host.contains(".") { return !host.isEmpty && !host.allSatisfy(\.isNumber) && !host.hasPrefix("0x") }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        let bytes = parts.compactMap { UInt8($0) }
        return parts.count == 4 && bytes.count == 4 && isPrivate(bytes)
    }

    private static func isPrivate(_ b: [UInt8]) -> Bool {
        b[0] == 10 || b[0] == 127 || (b[0] == 169 && b[1] == 254)
            || (b[0] == 172 && (16...31).contains(b[1])) || (b[0] == 192 && b[1] == 168)
    }
}

extension URLSession {
    /// `data(for:)` that never loads plain HTTP from the internet: neither the
    /// address itself nor one it redirects to.
    public func secureData(for request: URLRequest) async throws -> (Data, URLResponse) {
        guard let url = request.url, PlainHTTP.isAllowed(url) else { throw PlainHTTP.Refused() }
        let redirects = RedirectGuard()
        let answer = try await data(for: request, delegate: redirects)
        if redirects.refused.withLock({ $0 }) { throw PlainHTTP.Refused() }
        return answer
    }
}

private final class RedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {
    let refused = Mutex(false)

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard let url = request.url, PlainHTTP.isAllowed(url) else {
            refused.withLock { $0 = true }
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}
