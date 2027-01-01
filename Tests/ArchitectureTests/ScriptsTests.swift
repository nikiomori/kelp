import Foundation
import Testing

/// `scripts/within.pl` stops a command that runs past its time and every process under it, also one that left the
/// command's process group as `swift test`'s helper does (killing the group alone left helpers running for days). A
/// command that ends in time keeps its exit status, and one that crashed failed (it passed for a success).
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
    #expect(try run("10", "kill -TRAP $$") == 128 + SIGTRAP)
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
        ([], 0, 1),   // nothing ran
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

/// `scripts/crash-report.py` says where a program crashed, by the report of that moment: functions, never a path. A trap
/// in WebKit ends the program with signal 9, as macOS does for memory.
@Test(arguments: [("SIGTRAP", SIGTRAP), ("SIGKILL", SIGKILL)])
func aCrashIsReadFromItsReport(kind: String, signal: Int32) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    func write(_ name: String, _ symbol: String) throws {
        let report = """
            {"app_name":"tides"}
            {"procName":"tides","faultingThread":1,"exception":{"type":"EXC_BREAKPOINT","signal":"\(kind)"},
            "asi":{"libswiftCore.dylib":["Tides/Chart.swift:7: Fatal error in /Users/ada/tides/Chart.swift"]},
            "usedImages":[{"name":"Tides","path":"/Users/ada/tides/Tides"}],
            "threads":[{"frames":[{"imageIndex":0,"symbol":"main"}]},
            {"frames":[{"imageIndex":0,"symbol":"\(symbol)"},{"imageIndex":9}]}]}
            """
        try Data(report.utf8).write(to: folder.appendingPathComponent(name))
    }
    try write("before.ips", "anOldCrash()")
    try FileManager.default.setAttributes(
        [.modificationDate: Date(timeIntervalSinceNow: -60)],
        ofItemAtPath: folder.appendingPathComponent("before.ips").path)
    try Data("half".utf8).write(to: folder.appendingPathComponent("unfinished.ips"))
    try write("now.ips", "Chart.draw()")
    try Data(memoryReport.utf8).write(to: folder.appendingPathComponent("JetsamEvent-now.ips"))   // another's
    let printed = try crashReport(signal: signal, in: folder)
    for part in [
        "tides EXC_BREAKPOINT \(kind)", "Fatal error in Chart.swift", "thread 1 crashed\n    Tides Chart.draw()"
    ] {
        #expect(printed.contains(part), "\(printed)")
    }
    #expect(!printed.contains("ada") && !printed.contains("anOldCrash") && !printed.contains("memory"))
}

/// When macOS ended a run for its memory there is no crash to read. The script says so, by macOS's report of that: whom
/// it ended, why, and what held the most.
@Test func aRunEndedForItsMemoryIsNamed() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try Data(memoryReport.utf8).write(to: folder.appendingPathComponent("JetsamEvent-now.ips"))
    #expect(
        try crashReport(signal: SIGKILL, in: folder) == """
            macOS ended programs for their memory:
              tides-helper: vm-pageshortage, it held 1024 MB
              most memory: tides-page 2048 MB, tides-helper 1024 MB, tides-clock 16 MB

            """)
}

private let memoryReport = """
    {"bug_type":"298"}
    {"memoryStatus":{"pageSize":16384},"largestProcess":"tides-page","processes":[
    {"name":"tides-clock","pid":7,"rpages":1024},
    {"name":"tides-helper","pid":8,"rpages":65536,"reason":"vm-pageshortage"},
    {"name":"tides-page","pid":9,"rpages":131072}]}
    """

/// What `scripts/crash-report.py` prints of the reports in `folder`, for a program that `signal` ended.
private func crashReport(signal: Int32, in folder: URL) throws -> String {
    let process = Process(), out = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = [
        "python3", root.appendingPathComponent("scripts/crash-report.py").path, "\(signal)", folder.path, "1"
    ]
    process.standardOutput = out
    try process.run()
    let printed = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    #expect(process.terminationStatus == 0)
    return printed
}

/// `scripts/test-bundles.sh` runs its bundles at the same time, hands each its own arguments, prints what every one of
/// them said, and fails when any failed or quit before its summary, whichever ended first.
@Test(
    arguments: [
        (["One", "Two --filter a(b|c)"], 0),
        (["Fails", "One"], 1),
        (["One", "Quits"], 1)
    ] as [([String], Int32)])
func testBundlesRunSideBySideAndAnyFailureFails(runs: [String], exits: Int32) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bundles-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    // Each stand-in run waits until every other has started: one after another, none would end.
    let helper = """
        name=$(basename "$2")
        echo "◇ Test run started."
        : > "\(folder.path)/$name.up"
        while [ "$(ls "\(folder.path)" | grep -c up)" -lt \(runs.count) ]; do sleep 0.05; done
        shift 7
        echo "$name got: $*"
        [ "$name" = Quits ] && exit 0
        echo "✔ Test run with 1 test in 0 suites passed after 0.1 seconds."
        [ "$name" != Fails ]
        """
    let (status, printed) = try testBundles(runs, in: folder, helper: helper)
    #expect(status == exits, "\(printed)")
    for run in runs {
        let words = run.split(separator: " ", maxSplits: 1)
        #expect(printed.contains("\(words[0]) got: \(words.count > 1 ? words[1] : "")\n"), "\(printed)")
    }
}

/// "Big/2" is two runs that share the bundle's tests out: each function in one of them, whichever arguments its labels
/// name, and none left over. A bundle that lists nothing fails, as its tests would run nowhere.
@Test(arguments: [(["One/a()", "One/b(x:)", "One/b(y:)", "c()", "Two/d()"], 0), ([], 1)] as [([String], Int32)])
func aSplitBundleRunsEveryTestOnce(tests: [String], exits: Int32) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("split-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let helper = """
        case "$*" in *--list-tests) printf '\(tests.map { "Big.\($0)\\n" }.joined())'; exit 0;; esac
        shift 7
        echo "◇ Test run started."
        echo "got: $*"
        echo "✔ Test run with 1 test in 0 suites passed after 0.1 seconds."
        """
    let (status, printed) = try testBundles(["Big/2 --no-parallel"], in: folder, helper: helper)
    #expect(status == exits, "\(printed)")
    let filters = printed.split(separator: "\n").filter { $0.hasPrefix("got: --no-parallel --filter ") }
        .map { String($0.dropFirst("got: --no-parallel --filter ".count)) }
    #expect(filters.count == (tests.isEmpty ? 0 : 2), "\(printed)")
    for test in tests {
        let runs = filters.filter { "Big.\(test)/File.swift:1:1".range(of: $0, options: .regularExpression) != nil }
        #expect(runs.count == 1, "\(test) in \(filters)")
    }
}

/// What a stand-in run says the first time and when what failed is run again, and whether the bundle passes for it.
struct RunAgain: Sendable, CustomTestStringConvertible {
    let testDescription: String
    var failed = ["slow()"], first = "", again = "✔ Test run with 1 test in 0 suites passed after 0.1 seconds."
    var sanitize = "", triesAgain = true, passes = false
}

/// A test that failed is run once more by itself, and passes only when it does then: told as flaky. Many failures, a
/// run that quit, a second run without the test, and one with a data race (nightly) fail as they did.
@Test(
    arguments: [
        RunAgain(testDescription: "passes by itself", passes: true),
        RunAgain(
            testDescription: "three, one with arguments", failed: ["a()", "b(x:_:) with 2 test cases", "c()"],
            again: "✔ Test run with 3 tests in 1 suite passed after 0.1 seconds.", passes: true),
        RunAgain(testDescription: "fails again", again: "✘ Test run with 1 test in 0 suites failed after 0.1 seconds."),
        RunAgain(
            testDescription: "the test isn't found",
            again: "✔ Test run with 0 tests in 0 suites passed after 0.1 seconds."),
        RunAgain(testDescription: "quits again", again: ""),
        RunAgain(testDescription: "four failed", failed: ["a()", "b()", "c()", "d()"], triesAgain: false),
        RunAgain(testDescription: "no test failed", failed: [], triesAgain: false),
        RunAgain(testDescription: "another run quit", first: "◇ Test run started.", triesAgain: false),
        RunAgain(testDescription: "with the sanitizer", sanitize: "thread", passes: true),
        RunAgain(
            testDescription: "the sanitizer saw a data race", first: "WARNING: ThreadSanitizer: data race (pid=1)",
            sanitize: "thread", triesAgain: false)
    ])
func aFailedTestIsRunOnceMoreByItself(run: RunAgain) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("again-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let failures = run.failed.map { "echo '✘ Test \($0) failed after 0.1 seconds with 1 issue.'" }
    let helper = """
        shift 7
        echo "◇ Test run started."
        echo "got: $*"
        case "$*" in *--filter*) echo '\(run.again)'; case '\(run.again)' in *failed*) exit 1;; esac; exit 0;; esac
        \(failures.joined(separator: "\n"))
        echo "✘ Test run with 9 tests in 0 suites failed after 0.1 seconds with 1 issue."
        echo '\(run.first)'
        exit 1
        """
    let (status, printed) = try testBundles(
        ["Big"], in: folder, helper: helper, environment: ["SANITIZE": run.sanitize])
    #expect((status == 0) == run.passes, "\(printed)")
    let names = run.failed.map { String($0.prefix { $0 != "(" }) }
    let filter = "got: --no-parallel --filter ^Big\\.(.*/)?(\(names.joined(separator: "|")))\\(\n"
    #expect(printed.contains(filter) == run.triesAgain, "\(printed)")
    let flaky = names.filter { printed.contains("::warning title=Flaky test::\($0) failed, then passed by itself\n") }
    #expect(flaky == (run.passes ? names : []), "\(printed)")
}

/// A run of tests that a crash ended: where, and what the run after it does.
struct CutOff: Sendable, CustomTestStringConvertible {
    let testDescription: String
    var frames = ["IPC::Connection::dispatcher()", "IPC::StreamConnectionWorkQueue::processStreams()"]
    var reported = true, first = "", second = "✔ Test run with 9 tests in 1 suite passed after 0.1 seconds."
    var sanitize = "", runs = 2, passes = false
}

/// A run that WebKit's crash at a closing page cut off starts again whole, once, and a warning tells of it. Any other
/// crash, one with no report and a run with a failed test before it fail at once, as does a second run that isn't whole.
@Test(
    arguments: [
        CutOff(testDescription: "WebKit's crash", passes: true),
        CutOff(testDescription: "WebKit's crash twice", second: ""),
        CutOff(
            testDescription: "a failed test in the second run",
            second: """
                ✘ Test slow() failed after 0.1 seconds with 1 issue.
                ✘ Test run with 9 tests in 1 suite failed after 0.1 seconds with 1 issue.
                """),
        CutOff(testDescription: "another crash", frames: ["Chart.draw()"], runs: 1),
        CutOff(testDescription: "another of the connection's", frames: ["IPC::Connection::dispatcher()"], runs: 1),
        CutOff(testDescription: "no report", reported: false, runs: 1),
        CutOff(
            testDescription: "a test failed before", first: "✘ Test slow() failed after 0.1 seconds with 1 issue.",
            runs: 1),
        CutOff(testDescription: "with the sanitizer", sanitize: "thread", runs: 1)
    ])
func aRunThatWebKitCutOffStartsAgain(run: CutOff) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cut-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let crashed = run.frames.map { #"{"imageIndex":0,"symbol":"\#($0)"}"# }.joined(separator: ",")
    try """
    {"app_name":"helper"}
    {"procName":"helper","faultingThread":1,"exception":{"type":"EXC_BREAKPOINT","signal":"SIGKILL"},
    "usedImages":[{"name":"WebKit"}],"threads":[{"frames":[{"imageIndex":0,"symbol":"main"}]},{"frames":[\(crashed)]}]}
    """.write(to: folder.appendingPathComponent("report"), atomically: true, encoding: .utf8)
    let (status, printed) = try testBundles(
        ["Big --no-parallel --filter a"], in: folder,
        helper: """
            shift 7
            echo "◇ Test run started."
            echo "got: $*"
            if [ -e "\(folder.path)/ran" ] && [ -n '\(run.second)' ]; then
                echo '\(run.second)'
                case '\(run.second)' in *✘*) exit 1;; esac
                exit 0
            fi
            : > "\(folder.path)/ran"
            echo '\(run.first)'
            \(run.reported ? "cp '\(folder.path)/report' '\(folder.path)/crash.ips'" : "")
            kill -9 $$
            """,
        environment: ["SANITIZE": run.sanitize, "KELP_CRASH_REPORTS": "\(folder.path) 1"])
    #expect((status == 0) == run.passes, "\(printed)")
    let runs = printed.components(separatedBy: "got: --no-parallel --filter a\n").count - 1
    #expect(runs == run.runs, "\(printed)")
    // Both runs stand in the log, the first one's crash too, with a line between them.
    let parts = printed.components(separatedBy: "\nOnce more, from its first test: Big\n")
    #expect(parts.count == run.runs && parts.allSatisfy { $0.contains("got: --no-parallel") }, "\(printed)")
    #expect(parts[0].contains("crash report: helper EXC_BREAKPOINT SIGKILL") == run.reported, "\(printed)")
    #expect(printed.contains("::warning title=A run started twice::") == run.passes, "\(printed)")
    #expect(printed.contains("\n::error::") != run.passes, "\(printed)")
}

/// Runs `scripts/test-bundles.sh` with `helper`, a shell script, in place of SwiftPM's.
private func testBundles(
    _ runs: [String], in folder: URL, helper: String, environment: [String: String] = [:]
) throws -> (status: Int32, printed: String) {
    let program = folder.appendingPathComponent("helper")
    try "#!/bin/sh\n\(helper)\n".write(to: program, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
    let process = Process(), out = Pipe()
    process.executableURL = URL(fileURLWithPath: "/bin/bash")
    process.arguments = [root.appendingPathComponent("scripts/test-bundles.sh").path] + runs
    process.environment = ProcessInfo.processInfo.environment
        .merging(["KELP_TEST_HELPER": program.path, "LIMIT": "20"]) { $1 }.merging(environment) { $1 }
    process.standardOutput = out
    try process.run()
    let printed = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    return (process.terminationStatus, printed)
}

/// KELP_BUILD with a test module's name alone (Package.swift) keeps what its tests need, also what they don't import, and
/// leaves out what they don't: a build of CoreTests doesn't compile the app.
@Test(
    arguments: [
        ("CoreTests", ["Core", "TestSupport"], ["Daemon", "KelpKit", "KelpAppTests"]),
        ("DaemonPhoneTests", ["Daemon", "kelp", "kelpd", "KelpResume"], ["KelpKit", "DaemonTests"]),
        ("MarkdownTests", ["Markdown", "EditorKit"], ["Daemon", "KelpKit"]),
        ("BuiltinBrowserTests", ["BuiltinBrowser", "AppTestKit"], ["KelpApp", "BuiltinAgents", "BuiltinFiles"])
    ] as [(String, Set<String>, Set<String>)])
func aTestModulesNameIsEnoughToBuildIt(module: String, needs: Set<String>, leavesOut: Set<String>) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("manifest-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let process = Process(), out = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/swift")   // CI's `swift` sets a KELP_BUILD of its own
    // A build folder of its own: the one this test was built in may be locked by the `swift test` that runs it.
    process.arguments = [
        "package", "--package-path", root.path, "--scratch-path", folder.path, "--manifest-cache", "none",
        "dump-package"
    ]
    process.environment = ProcessInfo.processInfo.environment.merging(["KELP_BUILD": module]) { $1 }
    process.standardOutput = out
    try process.run()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    struct Manifest: Decodable {
        struct Target: Decodable { var name: String }
        var targets: [Target]
    }
    let names = Set(try JSONDecoder().decode(Manifest.self, from: data).targets.map(\.name))
    #expect(needs.subtracting(names) == [] && names.isDisjoint(with: leavesOut), "\(names.sorted())")
}
