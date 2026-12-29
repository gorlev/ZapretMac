import Foundation
import Testing
@testable import ZapretMacKit

struct UpdateInstallTests {
    private let key = Data(repeating: 7, count: 32).base64EncodedString()
    private let feed = "https://github.com/gorlev/ZapretMac/releases/latest/download/appcast.xml"

    private func method(_ signature: CopySignature = .adHoc, key: String?? = nil, feed: String?? = nil,
                        isTestRun: Bool = false, updaterFailed: Bool = false) -> UpdateInstall.Method {
        UpdateInstall.method(signature: signature, publicKey: key ?? self.key, feed: feed ?? self.feed,
                             isTestRun: isTestRun, updaterFailed: updaterFailed)
    }

    @Test func onlyTheDownloadUpdatesItself() {
        #expect(method(.adHoc) == .inApp)
        #expect(method(.certificate) == .releasePage(.signedWithCertificate))
        #expect(method(.unknown) == .releasePage(.unknownSignature))
    }

    @Test func aCertificateOrATeamIsNeverTheDownload() {
        #expect(CopySignature(isAdHoc: true, hasCertificate: false, teamID: nil) == .adHoc)
        #expect(CopySignature(isAdHoc: true, hasCertificate: false, teamID: "") == .adHoc)
        #expect(CopySignature(isAdHoc: false, hasCertificate: true, teamID: "TEAM123456") == .certificate)
        #expect(CopySignature(isAdHoc: true, hasCertificate: true, teamID: nil) == .certificate)
        #expect(CopySignature(isAdHoc: true, hasCertificate: false, teamID: "TEAM123456") == .certificate)
        #expect(CopySignature(isAdHoc: false, hasCertificate: false, teamID: nil) == .unknown)
    }

    @Test(arguments: [nil, "", "not base64!", "AAAA"] as [String?])
    func withoutARealKeyNothingInstalls(_ key: String?) {
        #expect(method(key: .some(key)) == .releasePage(.noPublicKey))
    }

    @Test(arguments: [nil, "", "http://github.com/appcast.xml", "file:///tmp/appcast.xml", "https://"] as [String?])
    func theFeedIsHTTPS(_ feed: String?) {
        #expect(method(feed: .some(feed)) == .releasePage(.noFeed))
    }

    @Test func testRunsAndAFailedUpdaterLinkToTheReleasePage() {
        #expect(method(isTestRun: true) == .releasePage(.testRun))
        #expect(method(updaterFailed: true) == .releasePage(.updaterFailed))
        // The certificate decides first: no other condition can turn that copy into a download.
        #expect(method(.certificate, updaterFailed: true) == .releasePage(.signedWithCertificate))
    }

    @Test func theBypassComesBackAsItWasOnlyRightAfterTheUpdate() {
        let saved = Date(timeIntervalSinceReferenceDate: 1000)
        #expect(UpdateResume(wasOn: true, savedAt: saved).bypass(at: saved + 5) == true)
        #expect(UpdateResume(wasOn: false, savedAt: saved).bypass(at: saved + 5) == false)
        #expect(UpdateResume(wasOn: true, savedAt: saved).bypass(at: saved + UpdateResume.limit + 1) == nil)
        #expect(UpdateResume(wasOn: true, savedAt: saved).bypass(at: saved - 60) == nil)
    }
}
