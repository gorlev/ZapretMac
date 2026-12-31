import CryptoKit
import Foundation
import Testing
@testable import ZapretMacKit

struct LocalHelperTests {
    let hash = String(repeating: "0a", count: 20)

    @Test func requirementNamesOneCopy() {
        #expect(ClientRequirement.string(codeHash: hash) == "identifier \"com.gorlev.zapretmac\" and cdhash H\"\(hash)\"")
        for bad in ["", "0a", hash.uppercased(), hash + "00", String(hash.dropLast()) + "\"", String(hash.dropLast()) + "é"] {
            #expect(ClientRequirement.string(codeHash: bad) == nil, "\(bad)")
            #expect(LocalHelper.plist(clientHash: bad) == nil, "\(bad)")
        }
    }

    @Test func installedStateFollowsTheAppsHash() throws {
        let plist = try #require(LocalHelper.plist(clientHash: hash))
        #expect(LocalHelper.clientHash(inPlist: plist) == hash)
        #expect(LocalHelper.installed(plist: nil, filesExist: false, appHash: hash) == .none)
        #expect(LocalHelper.installed(plist: plist, filesExist: true, appHash: hash) == .current)
        #expect(LocalHelper.installed(plist: plist, filesExist: true, appHash: String(repeating: "1", count: 40)) == .otherCopy)
        #expect(LocalHelper.installed(plist: plist, filesExist: false, appHash: hash) == .otherCopy)
        #expect(LocalHelper.installed(plist: plist, filesExist: true, appHash: nil) == .otherCopy)
        #expect(LocalHelper.installed(plist: Data("x".utf8), filesExist: true, appHash: hash) == .otherCopy)
    }

    @Test func quotesForShellAndAppleScript() {
        #expect(LocalHelper.quote("/A b/it's") == "'/A b/it'\\''s'")
        #expect(LocalHelper.appleScript(running: "echo \"a\\b\"", prompt: "p")
                == "do shell script \"echo \\\"a\\\\b\\\"\" with prompt \"p\" with administrator privileges")
    }

    /// Runs the real scripts with /Library moved to a temp folder, and with
    /// nothing that needs root or changes the system.
    @Test func scriptsInstallReplaceRefuseAndRemove() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: "ZapretMac it's \(UUID().uuidString)")
        let library = files.temporaryDirectory.appending(path: "zm-\(UUID().uuidString)").path
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        try files.createDirectory(atPath: library + "/LaunchDaemons", withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root); try? files.removeItem(atPath: library) }

        func source(_ name: String, _ text: String) throws -> LocalHelper.Source {
            let url = root.appending(path: name)
            try Data(text.utf8).write(to: url)
            return .init(path: url.path, sha256: SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined())
        }
        func run(_ script: String) throws -> Int32 {
            var safe = script.replacingOccurrences(of: "/Library/", with: library + "/")
                .replacingOccurrences(of: "/usr/sbin/chown", with: "/usr/bin/true")
                .replacingOccurrences(of: "/sbin/pfctl", with: "/usr/bin/true")
            // `print` must fail, as it does once the helper is gone.
            safe = safe.replacingOccurrences(of: "/bin/launchctl print", with: "/usr/bin/false")
                .replacingOccurrences(of: "/bin/launchctl", with: "/usr/bin/true")
            try #require(!safe.contains("launchctl") && !safe.contains("pfctl"))
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", safe]
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        }
        let folder = LocalHelper.folder.replacingOccurrences(of: "/Library", with: library)
        let daemon = LocalHelper.plistPath.replacingOccurrences(of: "/Library", with: library)
        func text(_ name: String) -> String? { try? String(contentsOfFile: folder + "/" + name, encoding: .utf8) }

        let helper = try source("helper", "one"), tpws = try source("tpws", "two")
        // As a browser marks a download.
        let mark = Data("01c3;0;Safari;x".utf8)
        #expect(mark.withUnsafeBytes { setxattr(tpws.path, "com.apple.quarantine", $0.baseAddress, $0.count, 0, 0) } == 0)
        #expect(try run(#require(LocalHelper.installScript(helper: helper, tpws: tpws, clientHash: hash))) == 0)
        #expect(getxattr(folder + "/tpws", "com.apple.quarantine", nil, 0, 0, 0) == -1)
        #expect(text("ZapretMacHelper") == "one" && text("tpws") == "two")
        #expect(files.isExecutableFile(atPath: folder + "/tpws"))
        #expect(try LocalHelper.clientHash(inPlist: Data(contentsOf: URL(fileURLWithPath: daemon))) != nil
                || String(contentsOfFile: daemon, encoding: .utf8).contains(hash))

        // A file changed after the check: refused, and the installed one stays.
        try Data("evil".utf8).write(to: URL(fileURLWithPath: tpws.path))
        #expect(try run(#require(LocalHelper.installScript(helper: helper, tpws: tpws, clientHash: hash))) != 0)
        #expect(text("tpws") == "two")
        #expect(!files.fileExists(atPath: folder + ".new"))

        let newer = try source("tpws", "three")
        #expect(try run(#require(LocalHelper.installScript(helper: helper, tpws: newer, clientHash: hash))) == 0)
        #expect(text("tpws") == "three")

        #expect(try run(LocalHelper.removeScript) == 0)
        #expect(!files.fileExists(atPath: folder) && !files.fileExists(atPath: daemon))
        #expect(LocalHelper.installScript(helper: .init(path: "/x", sha256: "no"), tpws: tpws, clientHash: hash) == nil)
    }
}
