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

/// A test process or the app (the UI smoke's) that `scripts/within.pl` stops (CI's runs go through it) has its stacks
/// printed first: a hung run's log ends at what it started, not at what waits. Anything else just goes.
@Test(arguments: [("fake-swiftpm-testing-helper", true), ("KelpApp", true), ("some-tool", false)])
func withinPrintsWhereAHungProcessStood(name: String, sampled: Bool) throws {
    let process = Process(), err = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
    process.arguments = [
        root.appendingPathComponent("scripts/within.pl").path, "1", "/bin/bash", "-c", "exec -a \(name) sleep 30"
    ]
    process.standardError = err
    try process.run()
    let printed = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    #expect(process.terminationStatus == 124)
    #expect((printed.contains("timed out: the stacks of") && printed.contains("Call graph")) == sampled)
}

/// `scripts/whole-run.sh` fails a test run that ended before its summary, as a test process that quit midway with exit
/// code 0 does, and otherwise keeps the command's exit status.
@Test(
    arguments: [
        (["◇ Test run started.", "✔ Test run with 3 tests in 1 suite passed after 0.1 seconds."], 0, 0),
        (["◇ Test run started."], 0, 1),   // quit midway
        (
            [
                "◇ Test run started.", "✔ Test run with 1 test in 0 suites passed after 0.1 seconds.",
                "◇ Test run started."
            ], 0, 1
        ),
        (["◇ Test run started.", "✘ Test run with 1 test in 0 suites failed after 0.1 seconds."], 1, 1),
        (["◇ Test run started."], 3, 3),
        (
            [   // a test's own argument quotes the line
                "◇ Test run started.", "◇ Test case passing 1 argument line → \"◇ Test run started.\" started.",
                "✔ Test run with 1 test in 0 suites passed after 0.1 seconds."
            ], 0, 0
        )
    ] as [([String], Int32, Int32)])
func wholeRunFailsARunThatEndedBeforeItsSummary(printed: [String], status: Int32, exits: Int32) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/bash")
    let lines = printed.map { "'\($0)'" }.joined(separator: " ")
    process.arguments = [
        root.appendingPathComponent("scripts/whole-run.sh").path, "/bin/sh", "-c",
        "printf '%s\\n' \(lines); exit \(status)"
    ]
    process.standardOutput = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    #expect(process.terminationStatus == exits)
}
