import Core
import Foundation
import Testing

@testable import AgentData
@testable import AppTestKit
@testable import BuiltinAgents

/// What the app says in Kelp's language is, in English, the line the daemon wrote.
@Test(
    arguments: [
        [("Read", "a.swift"), ("Read", "b.swift"), ("Bash", ""), ("Bash", "")],
        [("Edit", "/p/a.swift")], [("Edit", "/p/a.swift"), ("Write", "/p/b.swift")],
        [("Edit", "a.swift"), ("Edit", "b.swift"), ("Bash", ""), ("Bash", "")],
        [("Grep", ""), ("Grep", "")], [("Agent", ""), ("Agent", "")],
        [("WebFetch", ""), ("WebFetch", ""), ("Grep", ""), ("Glob", "")],
        [("Edit", "1"), ("Edit", "2"), ("Edit", "3"), ("Edit", "4")]
    ])
func aRunsLineIsSaidFromItsCounts(calls: [(String, String)]) throws {
    var run = ConversationTurns.Run()
    for (tool, path) in calls { run.used(tool, ["file_path": path]) }
    #expect(try ChatDeed.line(run.deeds) == #require(run.line))
    let sent = try JSONEncoder().encode(run.deeds)
    #expect(try JSONDecoder().decode([ChatDeed].self, from: sent) == run.deeds)
}

@Test func aWishToEditNamesItsFiles() {
    var run = ConversationTurns.Run()
    run.commands = 2
    run.wanted = ["/p/Sources/App.swift"]
    #expect(run.line == "Ran 2 commands, wants to edit App.swift" && ChatDeed.line(run.deeds) == run.line)
}

/// A test has no string catalog, so how one of a thing is said is read from the file.
@Test(
    arguments: [
        (ChatDeed.Kind.searched, "searched for %lld patterns"), (.read, "read %lld files"),
        (.edited, "edited %lld files"), (.ran, "ran %lld commands"), (.artifacts, "used %lld artifacts"),
        (.agents, "started %lld agents"), (.tools, "used %lld tools"), (.wantsRun, "wants to run %lld commands")
    ])
func oneOfAThingIsSaidAsOne(kind: ChatDeed.Kind, key: String) throws {
    let file = URL(filePath: #filePath).deletingLastPathComponent().appending(
        path: "../../Resources/Localizable.xcstrings")
    let all = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
    var found: Any? = all?["strings"]
    for step in [key, "localizations", "en", "variations", "plural", "one", "stringUnit", "value"] {
        found = (found as? [String: Any])?[step]
    }
    var run = ConversationTurns.Run()
    switch kind {
    case .searched: run.patterns = 1
    case .read: run.read = ["a"]
    case .edited: (run.edited, run.commands) = (["a"], 1)   // alone, it is named
    case .ran: run.commands = 1
    case .artifacts: run.artifacts = ["a"]
    case .agents: run.helpers = 1
    case .tools, .wants: run.others = 1
    case .wantsRun: run.wantedCommands = 1
    }
    let one = try #require(found as? String).replacing("%lld", with: "1")
    #expect(run.line?.lowercased().hasPrefix(one) == true)
}
