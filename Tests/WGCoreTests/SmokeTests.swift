import Testing
@testable import WGCore

@Test func namespaceExists() {
    #expect(WGCore.self != nil)
}
