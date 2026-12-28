import Foundation
import Testing
@testable import ZapretMacKit

@Suite("Block QUIC in Transparent mode")
struct BlockQUICTests {
    func lines(_ blockQUIC: Bool) -> [String] {
        PFRules.anchorText(port: 1088, blockQUIC: blockQUIC).split(separator: "\n").map(String.init)
    }

    @Test func blocksIPv4AndIPv6AfterTheTCPRules() {
        #expect(lines(true) == lines(false) + [
            "block return out on !lo0 inet proto udp from any to any port 443 user { >root }",
            "block return out on !lo0 inet6 proto udp from any to any port 443 user { >root }",
        ])
        #expect(PFRules.anchorText(port: 1088, blockQUIC: true).hasSuffix("\n"))
    }

    @Test func offLeavesUDPAlone() {
        #expect(!PFRules.anchorText(port: 1088).contains("udp"))
        #expect(!lines(false).contains { $0.hasPrefix("block") })
    }

    @Test func neverTouchesLoopbackOrRootOrTCP() {
        for line in lines(true) where line.hasPrefix("block") {
            #expect(line.contains(" on !lo0 "))
            #expect(line.contains("user { >root }"))
            #expect(!line.contains("tcp"))
        }
    }

    /// pfctl refuses the whole text when a translation rule follows a filter rule.
    @Test(arguments: [true, false]) func translationRulesComeFirst(blockQUIC: Bool) throws {
        let all = lines(blockQUIC)
        let lastRedirect = try #require(all.lastIndex { $0.hasPrefix("rdr") })
        let firstFilter = try #require(all.firstIndex { !$0.hasPrefix("rdr") })
        #expect(lastRedirect < firstFilter)
    }

    @Test func onlyNewHelpersCanBlock() {
        #expect(!HelperInfo.canBlockQUIC(version: 1))
        #expect(HelperInfo.canBlockQUIC(version: HelperInfo.protocolVersion))
    }

    /// Both starts must keep their selectors, or an app and a helper from
    /// different versions would not understand each other.
    @Test func bothStartsKeepTheirSelectors() {
        let old = #selector(ZapretHelperProtocol.startTransparent(port:arguments:reply:))
        let new = #selector(ZapretHelperProtocol.startTransparent(port:arguments:blockQUIC:reply:))
        #expect(NSStringFromSelector(old) == "startTransparentWithPort:arguments:reply:")
        #expect(NSStringFromSelector(new) == "startTransparentWithPort:arguments:blockQUIC:reply:")
    }
}
