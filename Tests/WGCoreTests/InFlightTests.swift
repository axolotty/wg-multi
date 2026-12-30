import Testing
@testable import WGCore

@Test func inFlightRefusesASecondOperationOnTheSameTunnel() {
    var f = InFlight()
    #expect(f.canToggle("a"))
    let first = f.begin("a")
    #expect(first)
    #expect(!f.canToggle("a"))
    let again = f.begin("a")
    #expect(!again)
    #expect(f.canToggle("b"))
    let other = f.begin("b")
    #expect(other)
    f.end("a")
    #expect(f.canToggle("a"))
    #expect(!f.canToggle("b"))
    #expect(f.names == ["b"])
}

@Test(.fr) func quitSkipsTunnelsWithAnOperationInFlight() {
    var f = InFlight()
    _ = f.begin("b")
    let plan = f.quitPlan(["a", "b", "c"])
    #expect(plan.down == ["a", "c"])
    #expect(plan.skipped == [.failed("b", reason: "opération toujours en cours")])
    #expect(InFlight().quitPlan(["a"]).down == ["a"])
    #expect(InFlight().quitPlan(["a"]).skipped.isEmpty)
}
