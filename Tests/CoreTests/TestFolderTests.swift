import Foundation
import Testing

/// A test process takes its folder with it even when no test in it asked for one (`TestIsolation.root`).
@Test func aTestProcessRemovesItsFolderUnasked() async throws {
    let ended = try #require(
        await #expect(processExitsWith: .success, observing: [\.standardOutputContent]) {
            print("home=" + String(cString: getenv("KELP_HOME")) + ";")
        })
    let said = String(decoding: ended.standardOutputContent, as: UTF8.self)
    let home = try #require(said.firstMatch(of: /home=(\/tmp\/kr-\w{6})\/home;/)).1
    // Its own, not this one's.
    #expect(home != getenv("KELP_HOME").map { String(String(cString: $0).dropLast(5)) } ?? "")
    #expect(!FileManager.default.fileExists(atPath: String(home)))
}
