import CryptoKit
import Foundation
import Testing
@testable import WGCore

// MARK: SemVer

@Test func semVerParsesWithAndWithoutPrefix() {
    #expect(SemVer("v1.2.3") == SemVer(major: 1, minor: 2, patch: 3))
    #expect(SemVer("1.2.3") == SemVer(major: 1, minor: 2, patch: 3))
    #expect(SemVer("0.10.0")?.description == "0.10.0")
}

@Test(arguments: ["", "v", "1", "1.2", "1.2.3.4", "1.2.3-beta", "1.2.3+b1", "v1.2.3-rc.1",
                  "+1.2.3", "-1.2.3", "1.+2.3", "1.-2.3", "1.2.a", "a.b.c", "V1.2.3", "vv1.2.3",
                  " 1.2.3", "1.2.3 ", "1..3", "01.2.3", "1.2.03", "1.2.٣", "99999999999999999999.0.0"])
func semVerRejects(_ s: String) {
    #expect(SemVer(s) == nil)
}

@Test func semVerOrdersNumerically() {
    let v = { (s: String) in SemVer(s)! }
    #expect(v("1.2.3") < v("1.2.4"))
    #expect(v("1.2.9") < v("1.10.0"))
    #expect(v("1.99.99") < v("2.0.0"))
    #expect(!(v("1.2.3") < v("1.2.3")))
}

@Test func updateOfferedOnlyWhenNewer() {
    let current = SemVer("0.2.0")!
    #expect(UpdatePolicy.isOffered(latest: SemVer("0.2.1")!, current: current))
    #expect(UpdatePolicy.isOffered(latest: SemVer("1.0.0")!, current: current))
    #expect(!UpdatePolicy.isOffered(latest: SemVer("0.2.0")!, current: current))
    #expect(!UpdatePolicy.isOffered(latest: SemVer("0.1.9")!, current: current))
}

// MARK: ReleaseInfo

private let dl = "https://github.com/axolotty/wg-multi/releases/download"

private func releaseJSON(tag: String = "v0.2.0", draft: Bool = false, prerelease: Bool = false,
                         assets: [(String, String)]? = nil) -> Data {
    let list = assets ?? [
        ("WG-Multi-0.2.0.zip", "\(dl)/v0.2.0/WG-Multi-0.2.0.zip"),
        ("WG-Multi-0.2.0.zip.sig", "\(dl)/v0.2.0/WG-Multi-0.2.0.zip.sig"),
    ]
    let obj: [String: Any] = [
        "tag_name": tag, "draft": draft, "prerelease": prerelease,
        "assets": list.map { ["name": $0.0, "browser_download_url": $0.1] },
    ]
    return try! JSONSerialization.data(withJSONObject: obj)
}

@Test func releaseParsesRealGitHubResponse() throws {
    let r = try ReleaseInfo.parse(json: Data(ReleaseFixture.latest.utf8))
    #expect(r.version == SemVer("7.0.1"))
    #expect(r.zipURL.absoluteString == "\(dl)/v7.0.1/WG-Multi-7.0.1.zip")
    #expect(r.sigURL.absoluteString == "\(dl)/v7.0.1/WG-Multi-7.0.1.zip.sig")
}

@Test func releaseParsesMinimal() throws {
    let r = try ReleaseInfo.parse(json: releaseJSON())
    #expect(r.version == SemVer("0.2.0"))
    #expect(r.zipURL.lastPathComponent == "WG-Multi-0.2.0.zip")
    #expect(r.sigURL.lastPathComponent == "WG-Multi-0.2.0.zip.sig")
}

@Test func releaseRejectsDraftAndPrerelease() {
    #expect(throws: UpdateError.notPublished) { try ReleaseInfo.parse(json: releaseJSON(draft: true)) }
    #expect(throws: UpdateError.notPublished) { try ReleaseInfo.parse(json: releaseJSON(prerelease: true)) }
}

@Test func releaseRejectsBadJSONAndTag() {
    #expect(throws: UpdateError.invalidResponse) { try ReleaseInfo.parse(json: Data("nope".utf8)) }
    #expect(throws: UpdateError.invalidResponse) { try ReleaseInfo.parse(json: Data("{}".utf8)) }
    #expect(throws: UpdateError.invalidVersion) { try ReleaseInfo.parse(json: releaseJSON(tag: "v0.2.0-rc1")) }
    #expect(throws: UpdateError.invalidVersion) { try ReleaseInfo.parse(json: releaseJSON(tag: "latest")) }
}

@Test func releaseRejectsWrongAssetNames() {
    // Version in the asset names differs from the tag.
    let mismatched = releaseJSON(tag: "v0.2.1")
    #expect(throws: UpdateError.missingAsset) { try ReleaseInfo.parse(json: mismatched) }
    let renamed = releaseJSON(assets: [
        ("WG-Multi-0.2.0-arm64.zip", "\(dl)/v0.2.0/WG-Multi-0.2.0-arm64.zip"),
        ("WG-Multi-0.2.0.zip.sig", "\(dl)/v0.2.0/WG-Multi-0.2.0.zip.sig"),
    ])
    #expect(throws: UpdateError.missingAsset) { try ReleaseInfo.parse(json: renamed) }
    let noSig = releaseJSON(assets: [("WG-Multi-0.2.0.zip", "\(dl)/v0.2.0/WG-Multi-0.2.0.zip")])
    #expect(throws: UpdateError.missingAsset) { try ReleaseInfo.parse(json: noSig) }
    let twice = releaseJSON(assets: [
        ("WG-Multi-0.2.0.zip", "\(dl)/v0.2.0/WG-Multi-0.2.0.zip"),
        ("WG-Multi-0.2.0.zip", "\(dl)/v0.2.0/WG-Multi-0.2.0.zip"),
        ("WG-Multi-0.2.0.zip.sig", "\(dl)/v0.2.0/WG-Multi-0.2.0.zip.sig"),
    ])
    #expect(throws: UpdateError.missingAsset) { try ReleaseInfo.parse(json: twice) }
}

@Test(arguments: [
    "http://github.com/axolotty/wg-multi/releases/download/v0.2.0/WG-Multi-0.2.0.zip",
    "https://evil.example/axolotty/wg-multi/releases/download/v0.2.0/WG-Multi-0.2.0.zip",
    "https://github.com.evil.example/axolotty/wg-multi/releases/download/v0.2.0/WG-Multi-0.2.0.zip",
    "https://objects.githubusercontent.com/axolotty/wg-multi/releases/download/v0.2.0/WG-Multi-0.2.0.zip",
    "https://github.com/someone/wg-multi/releases/download/v0.2.0/WG-Multi-0.2.0.zip",
    "https://github.com/axolotty/other/releases/download/v0.2.0/WG-Multi-0.2.0.zip",
    "https://github.com/axolotty/wg-multi/releases/download/v0.1.0/WG-Multi-0.2.0.zip",
    "https://github.com/axolotty/wg-multi/releases/download/v0.2.0/../x/WG-Multi-0.2.0.zip",
    "https://user@github.com/axolotty/wg-multi/releases/download/v0.2.0/WG-Multi-0.2.0.zip",
    "https://github.com:8443/axolotty/wg-multi/releases/download/v0.2.0/WG-Multi-0.2.0.zip",
    "https://github.com/axolotty/wg-multi/releases/download/v0.2.0/WG-Multi-0.2.0.zip?x=1",
    "not a url",
])
func releaseRejectsForeignURL(_ url: String) {
    let json = releaseJSON(assets: [
        ("WG-Multi-0.2.0.zip", url),
        ("WG-Multi-0.2.0.zip.sig", "\(dl)/v0.2.0/WG-Multi-0.2.0.zip.sig"),
    ])
    #expect(throws: UpdateError.badURL) { try ReleaseInfo.parse(json: json) }
}

// MARK: UpdateVerifier

private let zip = Data("PK\u{3}\u{4} pretend zip bytes".utf8)

private func signed(_ data: Data, by key: Curve25519.Signing.PrivateKey) -> String {
    try! key.signature(for: data).base64EncodedString() + "\n"
}

@Test func verifierAcceptsValidSignature() {
    let key = Curve25519.Signing.PrivateKey()
    let pub = key.publicKey.rawRepresentation.base64EncodedString()
    #expect(UpdateVerifier.verify(data: zip, signatureBase64: signed(zip, by: key), publicKeyBase64: pub))
}

@Test func verifierRejectsAlteredDataOrSignature() {
    let key = Curve25519.Signing.PrivateKey()
    let pub = key.publicKey.rawRepresentation.base64EncodedString()
    let sig = signed(zip, by: key)
    var altered = zip
    altered[altered.count - 1] ^= 1
    #expect(!UpdateVerifier.verify(data: altered, signatureBase64: sig, publicKeyBase64: pub))
    var raw = Data(base64Encoded: sig.trimmingCharacters(in: .whitespacesAndNewlines))!
    raw[0] ^= 1
    #expect(!UpdateVerifier.verify(data: zip, signatureBase64: raw.base64EncodedString(), publicKeyBase64: pub))
}

@Test func verifierRejectsOtherKey() {
    let key = Curve25519.Signing.PrivateKey()
    let other = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString()
    #expect(!UpdateVerifier.verify(data: zip, signatureBase64: signed(zip, by: key), publicKeyBase64: other))
}

@Test func verifierRejectsGarbage() {
    let key = Curve25519.Signing.PrivateKey()
    let pub = key.publicKey.rawRepresentation.base64EncodedString()
    let sig = signed(zip, by: key)
    #expect(!UpdateVerifier.verify(data: zip, signatureBase64: "", publicKeyBase64: pub))
    #expect(!UpdateVerifier.verify(data: zip, signatureBase64: "@@not base64@@", publicKeyBase64: pub))
    #expect(!UpdateVerifier.verify(data: zip, signatureBase64: "AAAA", publicKeyBase64: pub))
    #expect(!UpdateVerifier.verify(data: zip, signatureBase64: sig, publicKeyBase64: "AAAA"))
    #expect(!UpdateVerifier.verify(data: zip, signatureBase64: sig, publicKeyBase64: "@@"))
}

@Test func verifierAcceptsSignUpdateFormat() {
    // sign-update.swift writes base64 + "\n"; the project key itself must decode.
    let key = Curve25519.Signing.PrivateKey()
    let pub = key.publicKey.rawRepresentation.base64EncodedString()
    #expect(UpdateVerifier.verify(data: zip, signatureBase64: "  " + signed(zip, by: key) + "\r\n",
                                  publicKeyBase64: pub + "\n"))
}

// MARK: FileDigest

@Test func digestListsDifferingAndMissing() throws {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("wgm-digest-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    func file(_ name: String, _ text: String) throws -> String {
        let url = dir.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url.path
    }
    let bundled = ["helper": try file("b-helper", "h2"), "wg": try file("b-wg", "w"),
                   "bash": try file("b-bash", "b"), "wg-quick": try file("b-q", "q")]
    let installed = ["helper": try file("i-helper", "h1"), "wg": try file("i-wg", "w"),
                     "wg-quick": dir.appendingPathComponent("absent").path]
    #expect(FileDigest.differing(installed: installed, bundled: bundled) == ["bash", "helper", "wg-quick"])
    #expect(FileDigest.differing(installed: ["wg": bundled["wg"]!], bundled: ["wg": bundled["wg"]!]) == [])
    #expect(FileDigest.sha256(path: bundled["wg"]!)
            == "50e721e49c013f00c62cf59f2163542a9d8df02464efeb615d31051b0fddc326")
    #expect(FileDigest.sha256(path: dir.path) == nil)
}

// MARK: Downloaded bundle checks

@Test func bundleCheckAcceptsValid() throws {
    try UpdatePolicy.checkBundle(bundleID: "io.github.axolotty.wg-multi", version: "0.2.0",
                                 releaseVersion: SemVer("0.2.0")!, current: SemVer("0.1.0")!)
}

@Test func bundleCheckRefusesWrongBundleID() {
    for id in ["io.github.other.wg-multi", "IO.GITHUB.AXOLOTTY.WG-MULTI", "", nil] as [String?] {
        #expect(throws: BundleRejection.wrongBundleID) {
            try UpdatePolicy.checkBundle(bundleID: id, version: "0.2.0",
                                         releaseVersion: SemVer("0.2.0")!, current: SemVer("0.1.0")!)
        }
    }
}

@Test func bundleCheckRefusesVersionOtherThanRelease() {
    for v in ["0.2.1", "0.1.9", "v0.2.0-rc1", "", nil] as [String?] {
        #expect(throws: BundleRejection.versionMismatch) {
            try UpdatePolicy.checkBundle(bundleID: "io.github.axolotty.wg-multi", version: v,
                                         releaseVersion: SemVer("0.2.0")!, current: SemVer("0.1.0")!)
        }
    }
}

@Test func bundleCheckRefusesNotNewer() {
    for current in ["0.2.0", "0.3.0"] {
        #expect(throws: BundleRejection.notNewer) {
            try UpdatePolicy.checkBundle(bundleID: "io.github.axolotty.wg-multi", version: "0.2.0",
                                         releaseVersion: SemVer("0.2.0")!, current: SemVer(current)!)
        }
    }
}

@Test(.fr) func bundleRejectionMessagesAreFrench() {
    #expect(BundleRejection.wrongBundleID.message.contains("identifiant"))
    #expect(BundleRejection.versionMismatch.message.contains("version"))
    #expect(BundleRejection.notNewer.message.contains("pas plus récente"))
}

// MARK: Relaunch

@Test func relaunchPassesPathAndPidAsArguments() {
    let path = #"/Ap ps/x"$(touch y)'`z`.app"#
    let args = Relaunch.shellArguments(appPath: path, pid: 4242)
    #expect(args == ["-c", Relaunch.script, path, "4242"])
    #expect(!Relaunch.script.contains("Ap ps"))
    #expect(!Relaunch.script.contains("4242"))
}

@Test func relaunchScriptWaitsThenOpensWithTimeout() {
    let s = Relaunch.script
    #expect(s.contains(#"/bin/kill -0 "$1""#))
    #expect(s.contains(#"/usr/bin/open "$0""#))
    #expect(s.contains("-ge 50"))  // 50 × 0.2 s = 10 s
    let waitAt = s.range(of: "/bin/kill")!.lowerBound
    let openAt = s.range(of: "/usr/bin/open")!.lowerBound
    #expect(waitAt < openAt)
}

// The update's zip is checked again on disk, just before ditto reads it: it
// must still be the bytes whose signature was verified.
@Test func zipOnDiskMustMatchTheVerifiedBytes() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wgm-zip-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let verified = Data("verified zip".utf8)
    let file = dir.appendingPathComponent("update.zip")
    try verified.write(to: file)
    let digest = FileDigest.sha256(data: verified)
    #expect(digest == "c0cea64c613543e3273f05ff00bb093c9a3fa1345e2bc21ed8cf81f1aa824f95")
    #expect(FileDigest.matches(path: file.path, sha256: digest))
    try Data("swapped zip!".utf8).write(to: file)
    #expect(!FileDigest.matches(path: file.path, sha256: digest))
    try FileManager.default.removeItem(at: file)
    #expect(!FileDigest.matches(path: file.path, sha256: digest))
}
