import Foundation
import Testing
@testable import WGCore

// The French texts are checked by each type's own tests (pinned to fr); these
// check the English ones on a representative set.

@Test(.en) func englishErrorMessages() {
    #expect(DeleteError.emptyBatch.message == "No tunnel to delete.")
    #expect(DeleteError.tooManyItems.message == "At most 64 tunnels per deletion.")
    #expect(DeleteError.duplicateName("x").message == "“x” appears twice.")
    #expect(ImportError.item("a b.conf", .invalidName).message.hasPrefix("a b.conf: Invalid name"))
    #expect(ImportError.tooLarge.message == "File too large (65536 bytes at most).")
    #expect(ImportError.invalidConfig(.forbiddenKey("PostUp", line: 4)).message == "Forbidden key: PostUp (line 4)")
    #expect(ImportError.invalidConfig(.keyOutsideSection(3)).message == "Line 3: key outside a section.")
    #expect(ImportError.invalidConfig(.controlCharacter(line: 2)).message == "Line 2: forbidden control character.")
    #expect(ImportError.invalidConfig(.forbiddenCharacter(line: 4)).message
        == "Line 4: forbidden wildcard character (* ? [ ( )).")
    #expect(KeychainReadError.other(-25300).message == "cannot read the keychain (code -25300)")
    #expect(SignedError.notInstalled.message == "The helper is not installed.")
    #expect(SignedError.failed("").message == "Action failed.")
    #expect(TouchIDError.cancelled.message == "Touch ID cancelled.")
    #expect(BundleRejection.notNewer.message == "Update refused: the downloaded version is not newer.")
    #expect(TouchIDAdmin.enrollBlocker(setup: .helperMissing, helperOutdated: false)
        == "Install the helper first with “Install Helper…”.")
}

@Test(.en) func englishCountsUsePlurals() {
    #expect(BatchDelete.report(names: ["a"], outcomes: [.deleted("a")]).summary == "1 tunnel deleted.")
    #expect(BatchDelete.report(names: ["a"], outcomes: []).summary == "0 tunnels deleted.")
    #expect(BatchDelete.confirmation(names: ["a", "b"]).title == "Delete 2 tunnels?")
    #expect(BatchDelete.touchIDReason(names: ["a", "b", "c"]) == "delete 3 tunnels")
    #expect(BatchDelete.touchIDReason(names: ["home"]) == "delete “home”")
    #expect(TouchIDAdmin.importReason(count: 1) == "import 1 tunnel")
    #expect(TouchIDAdmin.importReason(count: 4) == "import 4 tunnels")
    #expect(Importer.failureSummary(count: 1) == "1 import failed (details in the alert)")
    #expect(Importer.failureSummary(count: 3) == "3 imports failed (details in the alert)")
    #expect(Importer.capped(["a", "b", "c"], limit: 2) == ["a", "b", "… and 1 more"])
}

@Test(.en) func englishUnitsAndStates() {
    #expect(MenuModel.formatBytes(999) == "999 B")
    #expect(MenuModel.formatBytes(1_500_000) == "1.5 MB")
    #expect(TunnelRow(name: "a", address: nil, active: true, rx: 0, tx: 0).stateText == "● active")
    #expect(ManageActions.activeHelp == "Turn the tunnel off to change it")
}

@Test(.en) func englishConflicts() {
    let v4 = try! WGConfig.parse("[Interface]\nPrivateKey = k\n[Peer]\nAllowedIPs = 0.0.0.0/0\n")
    let v6 = try! WGConfig.parse("[Interface]\nPrivateKey = k\n[Peer]\nAllowedIPs = ::/0\n")
    let r = ConflictChecker.check(candidate: v4, candidateName: "a", active: ["b": v6], officialConnected: ["x"])
    #expect(r.warnings == [
        "Default route IPv4 here, IPv6 in “b”: IPv4 will go through this tunnel, IPv6 through the other one.",
        "Tunnel active in the official WireGuard app: “x”.",
    ])
}

@Test(.fr) func numbersAreNotGrouped() {
    // Only counts follow the language's rules; sizes and codes stay plain.
    #expect(ImportError.tooLarge.message == "Fichier trop volumineux (65536 octets maximum).")
    #expect(KeychainReadError.other(-25300).message == "lecture du trousseau impossible (code -25300)")
}
