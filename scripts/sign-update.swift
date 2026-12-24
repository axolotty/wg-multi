// Signs a release zip for the in-app updater.
//
// Usage: WGM_SIGNING_KEY=<base64> swift scripts/sign-update.swift ZIP
//
// WGM_SIGNING_KEY is the Ed25519 private key, base64 of the raw 32 bytes
// (CryptoKit Curve25519.Signing). Writes ZIP.sig: the base64 signature of
// the ZIP bytes followed by a newline. Prints the matching public key so the
// caller can check it against Sources/WGMulti/UpdateKey.swift. The private
// key is never printed.
//
// Exit codes: 0 ok, 1 failure, 2 usage.
import CryptoKit
import Foundation

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("sign-update: \(message)\n".utf8))
    exit(code)
}

let args = CommandLine.arguments
guard args.count == 2, !args[1].isEmpty else {
    fail("usage: WGM_SIGNING_KEY=<base64> swift sign-update.swift ZIP", code: 2)
}
let zipPath = args[1]

guard let encoded = ProcessInfo.processInfo.environment["WGM_SIGNING_KEY"],
      !encoded.isEmpty
else { fail("WGM_SIGNING_KEY is not set") }
guard let raw = Data(base64Encoded: encoded.trimmingCharacters(in: .whitespacesAndNewlines)) else {
    fail("WGM_SIGNING_KEY is not valid base64")
}
guard raw.count == 32 else {
    fail("WGM_SIGNING_KEY must decode to 32 bytes, got \(raw.count)")
}
guard let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else {
    fail("WGM_SIGNING_KEY is not a valid Ed25519 private key")
}

var isDir: ObjCBool = false
guard FileManager.default.fileExists(atPath: zipPath, isDirectory: &isDir), !isDir.boolValue,
      let zip = FileManager.default.contents(atPath: zipPath)
else { fail("cannot read \(zipPath)") }

let signature: Data
do {
    signature = try key.signature(for: zip)
} catch {
    fail("signing failed: \(error)")
}
guard key.publicKey.isValidSignature(signature, for: zip) else {
    fail("the new signature does not verify")
}

let sigPath = zipPath + ".sig"
do {
    try Data((signature.base64EncodedString() + "\n").utf8)
        .write(to: URL(fileURLWithPath: sigPath), options: .atomic)
} catch {
    fail("cannot write \(sigPath): \(error)")
}
print("signed \(zipPath) -> \(sigPath)")
print("public key: \(key.publicKey.rawRepresentation.base64EncodedString())")
