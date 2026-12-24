import XCTest
@testable import WGCore

final class SmokeTests: XCTestCase {
    func testNamespaceExists() {
        XCTAssertNotNil(WGCore.self)
    }
}
