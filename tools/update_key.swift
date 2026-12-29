// Prints the public key of a Sparkle private key file (an exported release
// key), or makes a throwaway key file for a test. Never touches the keychain.
// Usage: swift tools/update_key.swift public <file>
//        swift tools/update_key.swift create <new file>
import CryptoKit
import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 3 else { fputs("usage: update_key.swift public|create <file>\n", stderr); exit(2) }
let file = URL(filePath: arguments[2])
switch arguments[1] {
case "create":
    let key = Curve25519.Signing.PrivateKey()
    let made = FileManager.default.createFile(atPath: file.path, contents: Data(key.rawRepresentation.base64EncodedString().utf8),
                                              attributes: [.posixPermissions: 0o600])
    if !made { fputs("could not write \(file.path)\n", stderr); exit(1) }
    print(key.publicKey.rawRepresentation.base64EncodedString())
case "public":
    let text = (try? String(contentsOf: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let secret = Data(base64Encoded: text) ?? Data()
    // 32 bytes: the seed. 96 bytes: the older format, with the public key at the end.
    if secret.count == 32, let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: secret) {
        print(key.publicKey.rawRepresentation.base64EncodedString())
    } else if secret.count == 96 {
        print(secret.suffix(32).base64EncodedString())
    } else {
        fputs("not a Sparkle private key: \(file.path)\n", stderr); exit(1)
    }
default: exit(2)
}
