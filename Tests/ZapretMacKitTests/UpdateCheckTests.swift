import Foundation
import Testing
@testable import ZapretMacKit

struct UpdateCheckTests {
    private func answer(_ tag: String, extra: String = "") -> Data {
        Data(#"{"tag_name":"\#(tag)","html_url":"https://example.com/evil"\#(extra)}"#.utf8)
    }

    @Test func versionsCompareByNumber() throws {
        #expect(try #require(AppVersion("1.9.0")) < #require(AppVersion("v1.10")))
        #expect(AppVersion("1.0") == AppVersion("v1.0.0"))
        #expect(try #require(AppVersion("2")) > #require(AppVersion("1.99.99")))
    }

    @Test(arguments: ["", "v", "1.", "1..2", "1.2-beta", "1.2.3.4.5", "../1", "1/2", "latest"])
    func odditiesAreNotVersions(_ text: String) {
        #expect(AppVersion(text) == nil)
    }

    @Test func aNewerReleaseIsOfferedOnItsOwnPage() {
        let outcome = UpdateCheck.outcome(status: 200, data: answer("v1.1.0"), current: "1.0.0")
        let url = URL(string: "https://github.com/gorlev/ZapretMac/releases/tag/v1.1.0")!
        #expect(outcome == .available(UpdateRelease(version: "1.1.0", url: url)))
        #expect(UpdateCheck.isAllowed(url))
    }

    @Test func sameOlderAndPrereleaseAreUpToDate() {
        #expect(UpdateCheck.outcome(status: 200, data: answer("v1.0.0"), current: "1.0.0") == .upToDate)
        #expect(UpdateCheck.outcome(status: 200, data: answer("v0.9"), current: "1.0.0") == .upToDate)
        #expect(UpdateCheck.outcome(status: 200, data: answer("v2.0", extra: #","prerelease":true"#), current: "1.0") == .upToDate)
    }

    @Test func failuresAreTold() {
        #expect(UpdateCheck.outcome(status: 404, data: Data(), current: "1.0") == .failed(.noRelease))
        #expect(UpdateCheck.outcome(status: 403, data: Data(), current: "1.0") == .failed(.rateLimited))
        #expect(UpdateCheck.outcome(status: 429, data: Data(), current: "1.0") == .failed(.rateLimited))
        #expect(UpdateCheck.outcome(status: 500, data: Data(), current: "1.0") == .failed(.server(500)))
        #expect(UpdateCheck.outcome(status: 200, data: Data("<html>".utf8), current: "1.0") == .failed(.unreadable))
        #expect(UpdateCheck.outcome(status: 200, data: answer("v1.1/../../x"), current: "1.0") == .failed(.unreadable))
    }

    @Test(arguments: ["http://github.com/gorlev/ZapretMac/releases", "https://github.com/other/ZapretMac/x",
                      "https://github.com.evil.test/gorlev/ZapretMac/x", "https://a@github.com/gorlev/ZapretMac/x",
                      "https://github.com/gorlev/ZapretMac/../../other", "file:///gorlev/ZapretMac/x"])
    func otherAddressesAreNotOpened(_ text: String) throws {
        #expect(!UpdateCheck.isAllowed(try #require(URL(string: text))))
    }
}
