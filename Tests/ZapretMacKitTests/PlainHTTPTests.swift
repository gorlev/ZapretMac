import Foundation
import Testing
@testable import ZapretMacKit

struct PlainHTTPTests {
    private func url(_ s: String) -> URL { URL(string: s)! }

    @Test(arguments: [
        "https://example.com/list.txt", "file:///tmp/list.txt", "http://localhost:8080/a", "http://LOCALHOST",
        "http://printer/list", "http://nas.local/list", "http://127.0.0.1:81", "http://10.0.0.2",
        "http://172.16.0.1", "http://172.31.255.1", "http://192.168.1.2/l.txt", "http://169.254.1.1",
        "http://[::1]:80", "http://[fe80::1]", "http://[fd00::2]", "http://[::ffff:192.168.1.1]",
    ])
    func allowed(_ address: String) {
        #expect(PlainHTTP.isAllowed(url(address)))
    }

    @Test(arguments: [
        "http://example.com", "HTTP://Example.com/x", "http://example.com.", "http://a.localhost", "http://router.lan",
        "http://8.8.8.8", "http://172.32.0.1", "http://100.64.0.1", "http://192.0.2.1", "http://0.0.0.0",
        "http://127.1", "http://134744072", "http://0x08080808", "http://[2001:db8::1]", "http://[::ffff:8.8.8.8]",
        "http://[::]",
    ])
    func refused(_ address: String) {
        #expect(!PlainHTTP.isAllowed(url(address)))
    }

    @Test func sameSiteRedirectsAreFine() {
        let asked = url("http://www.example.com/a")
        for answer in ["http://example.com/b", "https://www.example.com/", "https://m.example.com/", "http://EXAMPLE.com"] {
            #expect(PlainHTTP.foreignHost(asked: asked, answered: url(answer)) == nil, "\(answer)")
        }
        #expect(PlainHTTP.foreignHost(asked: url("http://m.example.com"), answered: url("https://example.com")) == nil)
    }

    @Test func anotherSiteIsForeign() {
        let asked = url("http://example.com")
        #expect(PlainHTTP.foreignHost(asked: asked, answered: url("http://block.provider.net/p")) == "block.provider.net")
        #expect(PlainHTTP.foreignHost(asked: asked, answered: url("http://notexample.com")) == "notexample.com")
        #expect(PlainHTTP.foreignHost(asked: asked, answered: url("http://195.175.254.2")) == "195.175.254.2")
    }

    @Test func httpsAddressesAreNotJudged() {
        #expect(PlainHTTP.foreignHost(asked: url("https://example.com"), answered: url("https://other.net")) == nil)
    }

    @Test func portOfPlainAddresses() {
        #expect(PlainHTTP.port(of: url("http://example.com")) == 80)
        #expect(PlainHTTP.port(of: url("http://example.com:8080")) == 8080)
        #expect(PlainHTTP.port(of: url("https://example.com")) == nil)
        #expect(PlainHTTP.port(of: nil) == nil)
    }
}
