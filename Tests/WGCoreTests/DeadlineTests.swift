import Foundation
import Testing
@testable import WGCore

@Test func deadlineReturnsTheResultInTime() async {
    let v = await Deadline.run(seconds: 5) { 42 }
    #expect(v == 42)
}

@Test func deadlineGivesUpOnHungWork() async {
    let start = Date()
    let v = await Deadline.run(seconds: 0.2) { () -> Int in
        Thread.sleep(forTimeInterval: 3)
        return 1
    }
    #expect(v == nil)
    #expect(Date().timeIntervalSince(start) < 2)
}

@Test func deadlineKeepsANilResult() async {
    // Work that itself returns nil (a failed status) is not a timeout.
    let v: Int?? = await Deadline.run(seconds: 5) { () -> Int? in nil }
    #expect(v == .some(nil))
}
