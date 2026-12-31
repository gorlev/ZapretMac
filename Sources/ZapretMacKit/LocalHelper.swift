import Foundation

// The root helper of a downloaded copy. A download is signed ad hoc, so it has
// no team, and macOS does not register its helper with SMAppService. Instead
// the helper is copied to a folder only root can change, after one
// administrator prompt, and trusts exactly the app copy that installed it:
// the code hash of that copy is in the helper's LaunchDaemon plist.

public enum LocalHelper {
    /// Not the name of the SMAppService helper, so both can be on one Mac.
    public static let label = "com.gorlev.zapretmac.localhelper"
    public static let folder = "/Library/PrivilegedHelperTools/com.gorlev.zapretmac.localhelper"
    public static let plistPath = "/Library/LaunchDaemons/com.gorlev.zapretmac.localhelper.plist"
    public static let helperPath = folder + "/ZapretMacHelper"
    public static let tpwsPath = folder + "/tpws"
    /// The helper's argument before the code hash of the app it trusts.
    public static let clientFlag = "--client"

    /// What is installed, compared with the running app.
    public enum Installed: Equatable, Sendable {
        case none
        /// Installed by this very copy.
        case current
        /// Installed by another copy, usually the version before an update.
        case otherCopy
    }

    public static func installed(plist: Data?, filesExist: Bool, appHash: String?) -> Installed {
        guard let plist else { return .none }
        guard filesExist, let appHash, clientHash(inPlist: plist) == appHash else { return .otherCopy }
        return .current
    }

    /// A code hash as the system prints it: 40 lowercase hex digits.
    public static func isCodeHash(_ text: String) -> Bool { isHex(text, count: 40) }

    static func isHex(_ text: String, count: Int) -> Bool {
        text.utf8.count == count && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    public static func plist(clientHash: String) -> Data? {
        guard isCodeHash(clientHash) else { return nil }
        let content: [String: Any] = [
            "Label": label,
            "ProgramArguments": [helperPath, clientFlag, clientHash],
            "MachServices": [label: true],
            "KeepAlive": ["Crashed": true],
            "AssociatedBundleIdentifiers": [HelperInfo.appBundleID],
        ]
        return try? PropertyListSerialization.data(fromPropertyList: content, format: .xml, options: 0)
    }

    public static func clientHash(inPlist data: Data) -> String? {
        guard let content = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let arguments = content["ProgramArguments"] as? [String], arguments.count == 3,
              arguments[0] == helperPath, arguments[1] == clientFlag, isCodeHash(arguments[2]) else { return nil }
        return arguments[2]
    }

    /// A file to install, with the SHA-256 it had when the app's signature was checked.
    public struct Source: Equatable, Sendable {
        public var path: String
        public var sha256: String

        public init(path: String, sha256: String) {
            self.path = path
            self.sha256 = sha256
        }
    }

    /// The shell script root runs to install or replace the helper. The app
    /// bundle can be changed by the person's own programs, so the files are
    /// copied out of their reach first and compared there.
    public static func installScript(helper: Source, tpws: Source, clientHash: String) -> String? {
        guard isHex(helper.sha256, count: 64), isHex(tpws.sha256, count: 64),
              let plist = plist(clientHash: clientHash) else { return nil }
        return """
        set -eu
        umask 022
        dir=\(folder)
        new="$dir.new"
        daemon=\(plistPath)
        trap '/bin/rm -rf "$new"' EXIT
        same() { [ "$(/usr/bin/env -i /usr/bin/shasum -a 256 < "$1" | /usr/bin/cut -c 1-64)" = "$2" ] || { echo "$1 is not the file ZapretMac checked" >&2; exit 1; }; }
        /bin/mkdir -p /Library/PrivilegedHelperTools
        /bin/rm -rf "$new"
        /bin/mkdir -m 755 "$new"
        /bin/cp -X \(quote(helper.path)) "$new/ZapretMacHelper"
        /bin/cp -X \(quote(tpws.path)) "$new/tpws"
        same "$new/ZapretMacHelper" \(helper.sha256)
        same "$new/tpws" \(tpws.sha256)
        echo \(plist.base64EncodedString()) | /usr/bin/base64 -D > "$new/daemon.plist"
        # A download is quarantined, and cp keeps that: macOS could refuse to start the copy.
        /usr/bin/xattr -c "$new/ZapretMacHelper" "$new/tpws"
        /usr/sbin/chown -R root:wheel "$new"
        /bin/chmod 755 "$new/ZapretMacHelper" "$new/tpws"
        /bin/chmod 644 "$new/daemon.plist"
        \(stop)
        /bin/rm -rf "$dir"
        /bin/mv "$new" "$dir"
        /bin/mv -f "$dir/daemon.plist" "$daemon"
        /bin/launchctl enable system/\(label)
        /bin/launchctl bootstrap system "$daemon"
        """
    }

    public static let removeScript = """
    set -eu
    \(stop)
    /bin/rm -f \(plistPath)
    /bin/rm -rf \(folder) \(folder).new
    """

    /// Stops a running helper and waits for it, then takes its pf rules away:
    /// rules without tpws would stop the web.
    private static let stop = """
    /bin/launchctl bootout system/\(label) 2>/dev/null || true
    n=0
    while /bin/launchctl print system/\(label) >/dev/null 2>&1 && [ $n -lt 50 ]; do /bin/sleep 0.2; n=$((n + 1)); done
    /sbin/pfctl -a \(HelperInfo.anchor) -F all >/dev/null 2>&1 || true
    """

    static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The AppleScript that runs a script as root after one administrator prompt.
    public static func appleScript(running script: String, prompt: String) -> String {
        "do shell script \(literal(script)) with prompt \(literal(prompt)) with administrator privileges"
    }

    static func literal(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}

extension ClientRequirement {
    /// Exactly one copy of the app, by its code hash.
    public static func string(codeHash: String, bundleID: String = HelperInfo.appBundleID) -> String? {
        guard LocalHelper.isCodeHash(codeHash),
              !bundleID.isEmpty, bundleID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }) else {
            return nil
        }
        return "identifier \"\(bundleID)\" and cdhash H\"\(codeHash)\""
    }
}
