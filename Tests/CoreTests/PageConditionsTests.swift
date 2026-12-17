import Darwin
import Foundation
import TestSupport
import Testing

@testable import Core

/// Each word of `kelp browser set`, and how an agent reads the page after it. A wrong one says what it takes.
@Test func aPagesConditionsAreReadFromWords() throws {
    let rows: [(String, String, String?)] = [
        ("size", "390x844", "390×844"), ("size", "820×1180", "820×1180"), ("size", "pane", nil),
        ("cpu", "4", "4× slower"), ("cpu", "1", nil), ("cpu", "20", "20× slower"),
        ("network", "offline", "offline"), ("network", "online", nil),
        ("gpu", "off", "no graphics acceleration"), ("gpu", "on", nil),
        ("appearance", "dark", "dark"), ("appearance", "default", nil)
    ]
    for (name, value, said) in rows {
        var page = PageConditions()
        try page.set(name, value)
        #expect(page.said == said, "\(name)=\(value)")
    }
    for (name, value) in [
        ("size", "tiny"), ("size", "100x100"), ("size", "390"), ("size", "390xwide"), ("cpu", "0"), ("cpu", "21"),
        ("cpu", "fast"), ("network", "slow"), ("gpu", ""), ("appearance", "blue"), ("speed", "1")
    ] {
        var page = PageConditions()
        #expect(throws: BrowserWords.Wrong.self, "\(name)=\(value)") { try page.set(name, value) }
        #expect(page == PageConditions())
    }
    var page = PageConditions()
    for (name, value) in [("gpu", "off"), ("cpu", "4"), ("size", "390x844")] { try page.set(name, value) }
    page.flags = ["B": false, "A": true]
    #expect(page.said == "390×844, 4× slower, no graphics acceleration, A on, B off")
}

@Test func setIsReadAndPrinted() throws {
    func params(_ words: String...) throws -> [String: JSONValue] {
        var words = words
        return try BrowserWords.params(.set, &words, .init(path: { $0 }, read: { _ in nil }, stdin: { "" }))
    }
    #expect(
        try params("cpu=4", "flag.corner-shape=on")
            == ["reset": false, "set": .object(["cpu": "4", "flag.corner-shape": "on"])])
    #expect(try params("reset") == ["reset": true, "set": .object([:])])
    #expect(throws: BrowserWords.Wrong.self) { try params() }
    #expect(throws: BrowserWords.Wrong.self) { try params("cpu") }
    #expect(throws: BrowserWords.Wrong.self) { try params("cpu=") }

    let page: [String: JSONValue] = ["title": "Shop", "url": "http://localhost/", "conditions": "4× slower"]
    #expect(BrowserWords.text(.set, "", .object(page)) == "page is 4× slower")
    #expect(
        BrowserWords.text(.set, "", .object(page.merging(["reopened": true]) { $1 }))
            == "page is 4× slower\nthe page opened again: its refs are new")
    #expect(BrowserWords.text(.info, "", .object(page)) == "page \"Shop\" http://localhost/\npage is 4× slower")
}

/// A braked process gets its share of the processor and no more, and all of it back when the brake goes. A process
/// that ended takes its brake's work with it.
@Test func aBrakedProcessRunsSlowerUntilLetGo() async throws {
    let busy = Process()
    busy.executableURL = URL(fileURLWithPath: "/usr/bin/yes")
    busy.standardOutput = FileHandle.nullDevice
    try busy.run()
    defer { busy.terminate() }
    let pid = busy.processIdentifier
    func share() async throws -> Double {
        let from = try #require(ProcessUsage(pid)).cpu, start = mach_absolute_time()
        try await Task.sleep(for: .milliseconds(600))   // how much it runs in a while is the thing measured
        return Double(try #require(ProcessUsage(pid)).cpu - from) / Double(mach_absolute_time() - start)
    }
    var brake: ProcessBrake? = ProcessBrake(pid, slower: 10)
    let slowed = try await share()
    // Of the time that passed, not of what it got before: on a busy Mac that is little to begin with.
    #expect(slowed < 0.25, "\(slowed)")
    #expect(brake?.pid == pid)
    brake = nil
    #expect(try await waitFor { try await share() > slowed * 2 })
}
