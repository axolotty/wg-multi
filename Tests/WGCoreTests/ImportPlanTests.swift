import Foundation
import Testing
@testable import WGCore

private let conf = Data("[Interface]\nPrivateKey = k\nAddress = 10.0.0.2/32\n".utf8)

@Test func planNamesAndRenames() throws {
    let plan = Importer.plan([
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
    let plan = Importer.plan([ImportCandidate(label: "x", wantedName: "Home", content: conf)], existing: ["home"])
    #expect(plan.items.map(\.name) == ["Home-2"])
}

@Test(.fr) func planSkipsInvalidWithoutUsingName() throws {
    let bad = Data("[Interface]\nPostUp = id\n".utf8)
    let plan = Importer.plan([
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
    let plan = Importer.plan(many, existing: [])
    #expect(plan.items.count == Importer.maxBatch)
    #expect(plan.skipped.map(\.reason) == Array(repeating: ImportError.tooManyItems.message, count: 2))
}

@Test func fileCandidateStripsConf() {
    let c = ImportCandidate(file: CollectedConf(path: "a.zip/sub/home.CONF", content: conf))
    #expect(c.label == "a.zip/sub/home.CONF")
    #expect(c.wantedName == "home")
}
