import Foundation
import Testing
@testable import WGCore

private final class RecordingRunner: CommandRunner, @unchecked Sendable {
    var calls: [(String, [String], Data?)] = []
    var reply: (status: Int32, out: String, err: String)
    init(_ reply: (Int32, String, String)) { self.reply = reply }
    func run(_ executable: String, _ args: [String], stdin: Data?) -> (status: Int32, out: String, err: String) {
        calls.append((executable, args, stdin))
        return reply
    }
}

@Test func adminScriptGoesOnStdinNotArgv() {
    let r = RecordingRunner((0, "out\n", ""))
    let script = "do shell script \"secret\" with administrator privileges"
    _ = AdminScript.run(script, runner: r)
    #expect(r.calls.count == 1)
    #expect(r.calls[0].0 == "/usr/bin/osascript")
    #expect(r.calls[0].1 == ["-"])
    #expect(r.calls[0].2 == Data(script.utf8))
}

@Test func adminScriptOutcomes() {
    #expect(AdminScript.run("x", runner: RecordingRunner((0, "a\rb\n", ""))) == .ok("a\rb\n"))
    #expect(AdminScript.run("x", runner: RecordingRunner((1, "", "0:5: execution error: User canceled. (-128)\n")))
        == .cancelled)
    #expect(AdminScript.run("x", runner: RecordingRunner((1, "", "0:80: execution error: wg-multi : non (1)\n")))
        == .failed("non"))
}
