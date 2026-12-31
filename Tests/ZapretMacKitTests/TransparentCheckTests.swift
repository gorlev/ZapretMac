import Darwin
import Foundation
import Testing
@testable import ZapretMacKit

struct TransparentCheckTests {
    let now = Date(timeIntervalSince1970: 1_000_000)

    @Test func twoMissesInARowCount() {
        var check = TransparentCheck()
        #expect(check.isDue(at: now) && !check.isBypassed)
        check.record(.missed, at: now)
        #expect(!check.isBypassed && check.isDue(at: now))
        check.record(.missed, at: now)
        #expect(check.isBypassed && !check.isDue(at: now))
        #expect(check.isDue(at: now.addingTimeInterval(TransparentCheck.interval)))
        // No network says nothing new.
        check.record(.unknown, at: now)
        #expect(check.isBypassed)
        check.record(.reached, at: now)
        #expect(!check.isBypassed && !check.isDue(at: now))
        check.record(.missed, at: now)
        #expect(!check.isBypassed)
    }

    @Test func errorsAreTold() {
        #expect(TransparentCheck.outcome(error: 0) == .reached)
        #expect(TransparentCheck.outcome(error: ECONNREFUSED) == .missed)
        #expect(TransparentCheck.outcome(error: ENETUNREACH) == .unknown)
        #expect(TransparentCheck.outcome(error: EHOSTUNREACH) == .unknown)
    }

    /// A listener on this Mac stands for tpws behind the redirect.
    @Test func probeSeesAListenerAndAClosedPort() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                #expect(bind(fd, $0, size) == 0 && listen(fd, 5) == 0 && getsockname(fd, $0, &size) == 0)
            }
        }
        let port = UInt16(bigEndian: address.sin_port)
        #expect(TransparentCheck.probe(address: "127.0.0.1", port: port) == .reached)
        close(fd)
        #expect(TransparentCheck.probe(address: "127.0.0.1", port: port) == .missed)
    }
}
