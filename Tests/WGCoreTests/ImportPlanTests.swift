import Foundation
import Testing
@testable import WGCore

private let conf = Data("[Interface]\nPrivateKey = k\nAddress = 10.0.0.2/32\n".utf8)

@Test func planNamesAndRenames() throws {
    let plan = try Importer.plan([
        ImportCandidate(label: "a/home.conf", wantedName: "home", content: conf),
        ImportCandidate(label: "Mac full", wantedName: "Mac full", content: conf),
        ImportCandidate(label: "b/home.conf", wantedName: "home", content: conf),
    ], existing: ["work"])
    #expect(plan.items.map(\.name) == ["home", "Mac-full", "home-2"])
    #expect(plan.items.map(\.originalName) == ["a/home.conf", "Mac full", "b/home.conf"])
    #expect(plan.renamed.map(\.from) == ["Mac full", "b/home.conf"])
    #expect(plan.renamed.map(\.to) == ["Mac-full", "home-2"])
    #expect(plan.skipped.isEmpty)
}

@Test func planAvoidsExistingNamesIgnoringCase() throws {
    let plan = try Importer.plan([ImportCandidate(label: "x", wantedName: "Home", content: conf)], existing: ["home"])
    #expect(plan.items.map(\.name) == ["Home-2"])
}

@Test func planSkipsInvalidWithoutUsingName() throws {
    let bad = Data("[Interface]\nPostUp = id\n".utf8)
    let plan = try Importer.plan([
        ImportCandidate(label: "bad.conf", wantedName: "home", content: bad),
        ImportCandidate(label: "good.conf", wantedName: "home", content: conf),
    ], existing: [])
    #expect(plan.items.map(\.name) == ["home"])
    #expect(plan.skipped == [SkippedFile(path: "bad.conf", reason: "Clé interdite : PostUp (ligne 2)")])
    #expect(plan.renamed.isEmpty)
}

@Test func planSkipsBeyondMaxBatch() throws {
    let many = (0..<(Importer.maxBatch + 2)).map {
        ImportCandidate(label: "t\($0).conf", wantedName: "t\($0)", content: conf)
    }
    let plan = try Importer.plan(many, existing: [])
    #expect(plan.items.count == Importer.maxBatch)
    #expect(plan.skipped.map(\.reason) == Array(repeating: ImportError.tooManyItems.message, count: 2))
}

@Test func planDropsOverflowAndItsRename() throws {
    // Each item about 59 KiB of base64-ish text, so 64 of them exceed 512 KiB.
    let line = "# " + String(repeating: "x", count: 1000) + "\n"
    let big = conf + Data(String(repeating: line, count: 40).utf8)
    let many = (0..<20).map { ImportCandidate(label: "n \($0)", wantedName: "n \($0)", content: big) }
    let plan = try Importer.plan(many, existing: [])
    #expect(!plan.items.isEmpty && plan.items.count < 20)
    #expect(plan.renamed.count == plan.items.count)
    #expect(plan.skipped.count == 20 - plan.items.count)
    #expect(plan.skipped.allSatisfy { $0.reason == ImportError.batchTooLarge.message })
}

@Test func fileCandidateStripsConf() {
    let c = ImportCandidate(file: CollectedConf(path: "a.zip/sub/home.CONF", content: conf))
    #expect(c.label == "a.zip/sub/home.CONF")
    #expect(c.wantedName == "home")
}
