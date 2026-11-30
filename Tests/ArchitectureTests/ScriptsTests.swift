import Foundation
import Testing

/// `scripts/within.pl` stops a command that runs past its time and every process under it, also one that left the
/// command's process group as `swift test`'s helper does (killing the group alone left helpers running for days). A
/// command that ends in time keeps its exit status.
@Test func withinStopsARunAndEverythingUnderIt() throws {
    let script = root.appendingPathComponent("scripts/within.pl").path
    func run(_ seconds: String, _ shell: String) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = [script, seconds, "/bin/sh", "-c", shell]
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }
    // A sleep no other process has, so finding it means it was left behind.
    let mark = "30.\(Int.random(in: 100_000...999_999))"
    let leaves = "perl -e 'setpgrp(0, 0); exec \"sleep\", \"\(mark)\"' & sleep \(mark)"
    #expect(try run("1", leaves) == 124)
    let left = Process(), out = Pipe()
    left.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
    left.arguments = ["-f", "sleep \(mark)"]
    left.standardOutput = out
    try left.run()
    left.waitUntilExit()
    #expect(String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).isEmpty)
    #expect(try run("10", "exit 3") == 3)
}
