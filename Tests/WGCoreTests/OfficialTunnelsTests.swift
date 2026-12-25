import Foundation
import Security
import Testing
@testable import WGCore

private let conf = Data("[Interface]\nPrivateKey = k\nAddress = 10.0.0.2/32\n".utf8)
private let uuid = "21A6B3C4-1D2E-4F50-8A9B-0C1D2E3F4A5B"

final class FakeKeychain: KeychainReading, @unchecked Sendable {
    var accounts: [String]
    var items: [String: Result<Data, KeychainReadError>]
    var listError: KeychainReadError?
    private(set) var reads: [String] = []

    init(accounts: [String] = [], items: [String: Result<Data, KeychainReadError>] = [:]) {
        self.accounts = accounts
        self.items = items
    }

    func listAccounts() throws -> [String] {
        if let listError { throw listError }
        return accounts
    }

    func data(forAccount account: String) throws -> Data {
        reads.append(account)
        guard let r = items[account] else { throw KeychainReadError.notFound }
        return try r.get()
    }
}

@Test func nameFromAccountSplitsOnUUID() {
    #expect(OfficialTunnels.name(fromAccount: "Mac full: \(uuid)") == "Mac full")
    #expect(OfficialTunnels.name(fromAccount: "home: \(uuid.lowercased())") == "home")
    #expect(OfficialTunnels.name(fromAccount: "a: b: \(uuid)") == "a: b")
    #expect(OfficialTunnels.name(fromAccount: "  x : \(uuid)") == "x")
}

@Test func nameFromAccountFallsBackToWholeAccount() {
    #expect(OfficialTunnels.name(fromAccount: "  plain  ") == "plain")
    #expect(OfficialTunnels.name(fromAccount: "a: not-a-uuid") == "a: not-a-uuid")
    #expect(OfficialTunnels.name(fromAccount: "a:\(uuid)") == "a:\(uuid)")
    #expect(OfficialTunnels.name(fromAccount: ": \(uuid)") == ": \(uuid)")
    #expect(OfficialTunnels.name(fromAccount: "a: \(uuid)x") == "a: \(uuid)x")
}

@Test func listSortsByNameAndDeduplicates() throws {
    let kc = FakeKeychain(accounts: ["work: \(uuid)", "Home: \(uuid)", "work: \(uuid)", "alpha"])
    let list = try OfficialTunnels.list(reader: kc)
    #expect(list.map(\.name) == ["alpha", "Home", "work"])
    #expect(list.map(\.account) == ["alpha", "Home: \(uuid)", "work: \(uuid)"])
    #expect(kc.reads.isEmpty)
}

@Test func listPassesErrors() {
    let kc = FakeKeychain()
    kc.listError = .other(-1)
    #expect(throws: KeychainReadError.other(-1)) { try OfficialTunnels.list(reader: kc) }
}

@Test func planReadsOnlySelectedAndNamesThem() throws {
    let a = "Mac full: \(uuid)", b = "home: \(uuid)", c = "unused: \(uuid)"
    let kc = FakeKeychain(accounts: [a, b, c], items: [a: .success(conf), b: .success(conf), c: .success(conf)])
    let plan = try OfficialTunnels.plan(accounts: [a, b], reader: kc, existing: ["home"])
    #expect(kc.reads == [a, b])
    #expect(plan.items.map(\.name) == ["Mac-full", "home-2"])
    #expect(plan.items.map(\.originalName) == ["Mac full", "home"])
    #expect(plan.renamed.map(\.to) == ["Mac-full", "home-2"])
    #expect(plan.skipped.isEmpty)
}

@Test(.fr) func planSkipsOnlyTheItemThatFailsToRead() throws {
    let a = "a: \(uuid)", b = "b: \(uuid)", c = "c: \(uuid)", d = "d: \(uuid)"
    let kc = FakeKeychain(items: [a: .failure(.denied), b: .success(conf), d: .failure(.other(-50))])
    let plan = try OfficialTunnels.plan(accounts: [a, b, c, d], reader: kc, existing: [])
    #expect(plan.items.map(\.name) == ["b"])
    #expect(plan.skipped == [
        SkippedFile(path: "a", reason: "accès refusé au trousseau"),
        SkippedFile(path: "c", reason: "tunnel introuvable dans le trousseau"),
        SkippedFile(path: "d", reason: "lecture du trousseau impossible (code -50)"),
    ])
}

@Test(.fr) func planValidatesKeychainContent() throws {
    let a = "evil: \(uuid)"
    let kc = FakeKeychain(items: [a: .success(Data("[Interface]\nPostUp = id\n".utf8))])
    let plan = try OfficialTunnels.plan(accounts: [a], reader: kc, existing: [])
    #expect(plan.items.isEmpty)
    #expect(plan.skipped == [SkippedFile(path: "evil", reason: "Clé interdite : PostUp (ligne 2)")])
}

@Test func keychainStatusMapping() {
    #expect(KeychainReadError(status: errSecAuthFailed) == .denied)
    #expect(KeychainReadError(status: errSecUserCanceled) == .denied)
    #expect(KeychainReadError(status: errSecInteractionNotAllowed) == .denied)
    #expect(KeychainReadError(status: errSecItemNotFound) == .notFound)
    #expect(KeychainReadError(status: errSecParam) == .other(errSecParam))
}

@Test(.fr) func keychainErrorMessagesInFrench() {
    #expect(KeychainReadError.denied.message == "accès refusé au trousseau")
    #expect(KeychainReadError.notFound.message == "tunnel introuvable dans le trousseau")
    #expect(KeychainReadError.other(-50).message == "lecture du trousseau impossible (code -50)")
}
