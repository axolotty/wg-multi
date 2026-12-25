import CryptoKit
import Foundation
import Testing
@testable import WGCore

private let helper = "/usr/local/libexec/wg-multi/helper"

@Test func enrollStagesThePEMAndPipesItToTheHelper() throws {
    let pem = Data(P256.Signing.PrivateKey().publicKey.pemRepresentation.utf8)
    var staged: [Data] = []
    let s = try TouchIDAdmin.enrollCommand(publicKeyPEM: pem, reader: try ConfReader.asUser("val"),
                                           helperPath: helper) { staged.append($0); return "/stage/1.conf" }
    #expect(staged == [pem])
    let shell = "set -o pipefail || exit 1; /usr/bin/sudo -n -u 'val' -- /bin/cat -- '/stage/1.conf' | '\(helper)' enroll"
    #expect(s == "do shell script \"\(shell)\" with administrator privileges")
    #expect(!s.contains("BEGIN PUBLIC KEY"))
}

@Test func enrollRefusesSomethingElseThanAPEMKey() {
    let reader = try! ConfReader.asUser("val")
    for bad in [Data(), Data("hello".utf8), Data(("-----BEGIN PUBLIC KEY-----\n" + String(repeating: "A", count: 5000)).utf8)] {
        #expect(throws: TouchIDAdmin.Error.badKey) {
            try TouchIDAdmin.enrollCommand(publicKeyPEM: bad, reader: reader, helperPath: helper) { _ in "/x" }
        }
    }
}

@Test func unenrollCommandExact() {
    #expect(TouchIDAdmin.unenrollCommand(helperPath: helper)
        == "do shell script \"'\(helper)' unenroll\" with administrator privileges")
}

@Test(.fr) func enrollmentNeedsAnUpToDateHelper() {
    #expect(TouchIDAdmin.enrollBlocker(setup: .ok, helperOutdated: false) == nil)
    #expect(TouchIDAdmin.enrollBlocker(setup: .ok, helperOutdated: true)?.contains("Mettre à jour l'assistant") == true)
    #expect(TouchIDAdmin.enrollBlocker(setup: .helperMissing, helperOutdated: false)?.contains("Installer l'assistant") == true)
    #expect(TouchIDAdmin.enrollBlocker(setup: .untrusted, helperOutdated: false) != nil)
    #expect(TouchIDAdmin.enrollBlocker(setup: .toolsMissing, helperOutdated: false) != nil)
}

@Test(.fr) func reasonsNameTheAction() {
    #expect(TouchIDAdmin.importReason(count: 1) == "importer 1 tunnel")
    #expect(TouchIDAdmin.importReason(count: 4) == "importer 4 tunnels")
}
