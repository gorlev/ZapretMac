import Foundation
import Security
import ZapretMacKit
import os

/// Accepts XPC connections only from the ZapretMac app signed by the helper's
/// own team or, in a downloaded copy, only from the copy that installed it.
final class ListenerDelegate: NSObject, NSXPCListenerDelegate {
    private let requirement: String?

    init(requirement: String?) { self.requirement = requirement }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard let requirement else {
            log.error("refused a connection: the helper has no app to trust")
            return false
        }
        // The system checks every message against this requirement and
        // invalidates the connection when the client does not meet it.
        connection.setCodeSigningRequirement(requirement)
        let uid = connection.effectiveUserIdentifier
        let service = HelperService(connectionID: ObjectIdentifier(connection), home: Self.home(of: uid), uid: uid)
        connection.exportedInterface = NSXPCInterface(with: ZapretHelperProtocol.self)
        connection.exportedObject = service
        let id = ObjectIdentifier(connection)
        connection.invalidationHandler = {
            // S-082: the app quit or crashed while Transparent mode was on.
            Transparent.shared.ownerGone(id)
        }
        connection.interruptionHandler = {
            Transparent.shared.ownerGone(id)
        }
        connection.resume()
        log.info("accepted a connection from uid \(connection.effectiveUserIdentifier)")
        return true
    }

    private static func home(of uid: uid_t) -> String {
        guard let entry = getpwuid(uid), let dir = entry.pointee.pw_dir else { return "/var/empty" }
        return String(cString: dir)
    }
}

/// One per connection; the shared state lives in `Transparent`.
final class HelperService: NSObject, ZapretHelperProtocol, Sendable {
    let connectionID: ObjectIdentifier
    let home: String
    let uid: uid_t

    init(connectionID: ObjectIdentifier, home: String, uid: uid_t) {
        self.connectionID = connectionID
        self.home = home
        self.uid = uid
    }

    func version(reply: @escaping @Sendable (Int) -> Void) {
        reply(HelperInfo.protocolVersion)
    }

    func status(reply: @escaping @Sendable (Bool, Int, Bool, Int32) -> Void) {
        let status = Transparent.shared.status()
        reply(status.running, status.port, status.pfTokenPresent, status.tpwsPID)
    }

    func startTransparent(port: Int, arguments: [String], reply: @escaping @Sendable (String?) -> Void) {
        startTransparent(port: port, arguments: arguments, blockQUIC: false, reply: reply)
    }

    func startTransparent(port: Int, arguments: [String], blockQUIC: Bool, reply: @escaping @Sendable (String?) -> Void) {
        reply(Transparent.shared.start(port: port, arguments: arguments, blockQUIC: blockQUIC, home: home, uid: uid, owner: connectionID))
    }

    func stopTransparent(reply: @escaping @Sendable (String?) -> Void) {
        reply(Transparent.shared.cleanUp(reason: "stop"))
    }

    func cleanUp(reply: @escaping @Sendable (String?) -> Void) {
        reply(Transparent.shared.cleanUp(reason: "clean up"))
    }
}

enum Signing {
    /// The team identifier the running helper is signed with, nil when ad hoc.
    static func teamID() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return nil }
        return dict[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// True when the file is signed by `team` and meets `identifier`.
    static func isSigned(_ url: URL, identifier: String, team: String) -> Bool {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &staticCode) == errSecSuccess, let staticCode else { return false }
        let text = "identifier \"\(identifier)\" and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess, let requirement else { return false }
        return SecStaticCodeCheckValidity(staticCode, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), requirement) == errSecSuccess
    }
}

enum Paths {
    private static var executable: URL {
        (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
    }

    /// True for the helper of a downloaded copy, installed by LocalHelper's script.
    static var isLocal: Bool { executable.path == LocalHelper.helperPath }

    static var serviceName: String { isLocal ? LocalHelper.label : HelperInfo.machServiceName }

    /// tpws in the same app bundle: Contents/MacOS/ZapretMacHelper -> Contents/Helpers/tpws,
    /// or next to the installed helper. Never a path the client sends.
    static var tpws: URL {
        if isLocal { return URL(fileURLWithPath: LocalHelper.tpwsPath) }
        return executable.deletingLastPathComponent().deletingLastPathComponent().appending(path: "Helpers/tpws")
    }

    /// Why tpws must not run as root, or nil. In an app bundle its signature
    /// counts; the installed one was checked by root and only root can change it.
    static func tpwsProblem() -> String? {
        if isLocal {
            return onlyRootCanChange(LocalHelper.tpwsPath) && onlyRootCanChange(LocalHelper.folder)
                ? nil : "tpws is missing, or others than root can change it"
        }
        guard let team = Signing.teamID(), Signing.isSigned(tpws, identifier: "tpws", team: team) else {
            return "tpws is missing or not signed by ZapretMac's team"
        }
        return nil
    }

    private static func onlyRootCanChange(_ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT != S_IFLNK else { return false }
        return info.st_uid == 0 && info.st_mode & (S_IWGRP | S_IWOTH) == 0
    }

    static let autoList = HelperInfo.autoListPath(service: serviceName)

    /// A new, empty file for the automatic list. A link left at the path is
    /// removed, never followed.
    static func makeAutoList() -> Bool {
        unlink(autoList)
        let fd = open(autoList, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return false }
        close(fd)
        return true
    }

    /// Lets the person who runs the app, and nobody else, read the file. Only
    /// once tpws listens: with --user=root it makes root the owner as it starts.
    static func shareAutoList(with uid: uid_t) -> Bool { lchown(autoList, uid, 0) == 0 }

    /// Survives a helper crash, not a reboot (pf forgets its tokens on reboot too).
    static let state = URL(fileURLWithPath: "/var/run/\(serviceName).state")
}
