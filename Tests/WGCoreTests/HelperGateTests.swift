import Foundation
import Testing
@testable import WGCore

@Test func currentHelperBlocksNothing() {
    #expect(HelperGate.blocker(.current) == nil)
}

@Test(.fr) func olderOrModifiedHelperBlocksWithTheUpdatePrompt() throws {
    for state in [InstalledFiles.outdated, .modified] {
        let p = try #require(HelperGate.blocker(state))
        #expect(p.title == "Mets d'abord à jour l'assistant")
        #expect(p.text.contains(state == .outdated ? "ne prend pas en charge cette action" : "cette action est bloquée"))
        #expect(p.buttons == ["Mettre à jour l'assistant…", "Annuler"])
    }
    // The first button starts the update; Escape and Cancel do not.
    #expect(HelperGate.confirmsUpdate(button: 0))
    #expect(!HelperGate.confirmsUpdate(button: 1))
    #expect(!HelperGate.confirmsUpdate(button: -1))
}

@Test(.fr) func launchOffersTheUpdateOnlyForAnOutdatedWorkingHelper() throws {
    let p = try #require(HelperGate.launchPrompt(setup: .ok, files: .outdated))
    #expect(p.text.contains("correctifs de sécurité"))
    #expect(p.buttons == ["Mettre à jour l'assistant…", "Plus tard"])
    #expect(HelperGate.launchPrompt(setup: .ok, files: .current) == nil)
    // Modified files have their own warning: never a one-click offer.
    #expect(HelperGate.launchPrompt(setup: .ok, files: .modified) == nil)
    // No helper (or an untrusted one): the install item covers it.
    for setup in [SetupState.helperMissing, .untrusted, .toolsMissing] {
        #expect(HelperGate.launchPrompt(setup: setup, files: .outdated) == nil)
    }
}

@Test func onceAtLaunchWhenBothStatesAreKnown() {
    var once = LaunchOffer()
    #expect(once.record(setup: .ok) == nil)  // installed files not compared yet
    #expect(once.record(files: .outdated) != nil)
    #expect(once.record(setup: .ok) == nil)  // already decided
    #expect(once.record(files: .outdated) == nil)

    var other = LaunchOffer()
    #expect(other.record(files: .outdated) == nil)  // setup not known yet
    #expect(other.record(setup: .helperMissing) == nil)  // decided: nothing to offer
    #expect(other.record(setup: .ok) == nil)  // a later install never brings it back
}

@Test func usageFromAnOlderHelperMeansOutdated() {
    let usage = "wg-multi : usage : helper list | status | version | show NOM | up NOM | down NOM | import NOM"
    #expect(HelperGate.isOutdatedUsage(status: 2, text: usage))
    #expect(HelperGate.isOutdatedUsage(status: 2, text: "usage : helper list"))
    #expect(!HelperGate.isOutdatedUsage(status: 1, text: usage))
    #expect(!HelperGate.isOutdatedUsage(status: 2, text: "nom de tunnel invalide : « a b »"))
}

@Test(.fr) func usageTextIsShownAsOutdatedEverywhere() {
    let outdated = L10n.tr("helper.outdated")
    #expect(outdated.contains("Mets d'abord à jour l'assistant"))
    let usage = "usage : helper list | status | version | show NOM | up NOM | down NOM | import NOM"
    // The batch commands' FAIL lines and every helper message go through here.
    #expect(HelperMessages.localized(usage) == outdated)
    #expect(HelperMessages.localized("wg-multi : " + usage) == "wg-multi : " + outdated)
    // The administrator prompt's error: exit 2 at the end.
    #expect(ConfEditor.adminErrorMessage("0:10: execution error: wg-multi : \(usage) (2)") == outdated)
    #expect(Importer.parseBatchOutput("FAIL vpn wg-multi : \(usage)\n") == [.failed("vpn", reason: outdated)])
    // install.sh's own usage is not the helper's.
    #expect(HelperMessages.localized("usage : install.sh UTILISATEUR") == "usage : install.sh UTILISATEUR")
}

@Test(.fr) func helperClientMapsAnExit2UsageToOutdated() throws {
    final class Fake: CommandRunner, @unchecked Sendable {
        func run(_ e: String, _ a: [String], stdin: Data?) -> (status: Int32, out: String, err: String) {
            (2, "", "wg-multi : usage : helper list | status\n")
        }
    }
    let client = HelperClient(runner: Fake(), helperPath: "/x/helper", fileExists: { _ in true })
    #expect(throws: HelperError.failed(L10n.tr("helper.outdated"))) { _ = try client.list() }
    #expect(throws: SignedError.helperOutdated) { _ = try client.keyID() }
}

@Test func everyLanguageHasTheGateTexts() {
    for lang in L10n.languages {
        inLanguage(lang) {
            for key in ["gate.title", "gate.text", "gate.update", "helper_update.launch.title",
                        "helper_update.launch.text", "helper_update.later", "helper.outdated"] {
                #expect(L10n.tr(key) != key, "\(lang): \(key)")
            }
        }
    }
}

@Test(.fr) func modifiedFilesGetTheirOwnGateText() throws {
    let outdated = try #require(HelperGate.blocker(.outdated))
    let modified = try #require(HelperGate.blocker(.modified))
    #expect(modified.title == outdated.title)
    #expect(modified.text != outdated.text)
    #expect(modified.text.contains("diffèrent"))
    #expect(!modified.text.contains("version précédente"))
    #expect(modified.buttons == outdated.buttons)
}
