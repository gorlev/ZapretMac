import Darwin
import Foundation

/// Finds out whether Transparent mode really gets this Mac's web traffic.
/// Antivirus and VPN apps can take connections over and open them again as
/// root, which the pf rules leave alone (tpws runs as root, and its own traffic must
/// not loop). The rules are loaded then, but nothing reaches tpws.
public struct TransparentCheck: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable {
        /// The connection was redirected to tpws.
        case reached
        case missed
        /// No network, or an error that says nothing about the rules.
        case unknown
    }

    /// One miss can be a rule still loading; two in a row count.
    public static let missesNeeded = 2
    /// Once the answer is known. Another app can start or stop at any time.
    public static let interval: TimeInterval = 60

    private var misses = 0
    private var next: Date?

    public init() {}

    /// Web traffic does not get to tpws.
    public var isBypassed: Bool { misses >= Self.missesNeeded }

    public func isDue(at now: Date) -> Bool { next.map { now >= $0 } ?? true }

    public mutating func record(_ outcome: Outcome, at now: Date) {
        switch outcome {
        case .reached: misses = 0
        case .missed: misses = min(misses + 1, Self.missesNeeded)
        case .unknown: break
        }
        // After a first miss, ask again at once.
        next = outcome == .missed && !isBypassed ? nil : now.addingTimeInterval(Self.interval)
    }

    /// An address kept for documentation (RFC 5737): no server has it, so
    /// only the redirect to tpws on this Mac can answer.
    public static let address = "192.0.2.1"

    /// Connects to `address`, and sends nothing. Blocks for at most `limit` seconds.
    public static func probe(address: String = address, port: UInt16 = 443, limit: TimeInterval = 3) -> Outcome {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return .unknown }
        defer { close(fd) }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        var target = sockaddr_in()
        target.sin_family = sa_family_t(AF_INET)
        target.sin_port = port.bigEndian
        target.sin_addr.s_addr = inet_addr(address)
        let result = withUnsafePointer(to: &target) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        if result == 0 { return .reached }
        guard errno == EINPROGRESS else { return outcome(error: errno) }
        var waiting = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        let ready = poll(&waiting, 1, Int32(limit * 1000))
        if ready == 0 { return .missed }
        guard ready > 0 else { return .unknown }
        var error: Int32 = 0
        var size = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &size) == 0 else { return .unknown }
        return outcome(error: error)
    }

    static func outcome(error: Int32) -> Outcome {
        switch error {
        case 0: .reached
        case ETIMEDOUT, ECONNREFUSED, ECONNRESET: .missed
        default: .unknown
        }
    }
}
