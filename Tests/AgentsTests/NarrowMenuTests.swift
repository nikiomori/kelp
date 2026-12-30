import Core
import Foundation
import Testing

@testable import Agents

/// A dialog with answers longer than a row, as the agent's terminal drew it so many columns wide: recorded from the
/// program itself, with a stand-in model.
private func narrow(_ agent: String, _ dialog: String, _ columns: Int) throws -> String {
    let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Screens/narrow.txt")
    let name = "\(agent) \(dialog) \(columns)\n"
    let all = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "== ")
    return try String(#require(all.first { $0.hasPrefix(name) }).dropFirst(name.count))
}

private let toRun = "Would you like to run the following command?"
private let claudes = [
    "Yes", "Yes, and always allow access to /private/tmp/kproj/uploads from this project",
    "Yes, and switch to auto mode · auto mode handles these prompts for you", "No"
]
private let claudesPage = [
    "Yes", "Yes, and don't ask again for uploads.example.com", "No, and tell Claude what to do differently"
]
private let codexs = [
    "Yes, proceed",
    "Yes, and don't ask again for commands that start with `touch narrow-66577-notes-of-the-upload-queue.txt`",
    "No, and tell Codex what to do differently"
]
private let everything = "Yes, and don't ask again for anything (always-approve mode)"
private let groks = ["Always allow: git tag", "Yes, proceed", "No, reject", "Never allow: git tag", everything]
private let groksEdit = ["Yes, allow edits in uploads/ and memory for this session", "Yes", "No, reject", everything]
private let copilots = [
    "Yes", "Yes, and don't ask again for `touch` in this repo (/private/tmp/kproj/uploads)",
    "No, and tell Copilot what to do differently"
]
private let crushs = ["Allow", "Allow touch for Session", "Deny"]
private let muses = [
    "Allow this stage once", "Always allow in this workspace: truncate ...", "Abort the entire command"
]
private let fxs = ["Yes", "Yes, and don't ask again for this exact command", "No"]
private let pis = [
    "Yes", "Yes, and don't ask again for commands that start with this one in this session",
    "No, and tell pi what to do differently instead of that command"
]

/// A long answer goes on in the next row, each agent's in a way of its own. One that is cut says so.
@Test(
    arguments: [
        ("claude", "command", 40, claudes, "Yes"), ("claude", "command", 60, claudes, "Yes"),
        (
            "claude", "command", 47,
            claudes.map { $0.replacing("kproj/", with: "kproj-which-has-a-long-name-too/") }, "Yes"
        ),
        ("claude", "page", 40, claudesPage, "Yes"),
        ("codex", "command", 40, codexs, "Yes, proceed"), ("codex", "command", 60, codexs, "Yes, proceed"),
        ("grok", "command", 40, groks, "Yes, proceed"), ("grok", "command", 60, groks, "Yes, proceed"),
        ("grok", "edit", 40, groksEdit, "Yes"), ("grok", "edit", 60, groksEdit, "Yes"),
        ("copilot", "command", 40, copilots, "Yes"),
        ("copilot", "command", 60, copilots, "Yes"),
        ("crush", "command", 40, crushs, "Allow"), ("crush", "command", 60, crushs, "Allow"),
        (
            "muse", "command", 40, muses.map { $0.replacing("truncate ...", with: "tru…") },
            "Allow this stage once"
        ),
        ("muse", "command", 60, muses, "Allow this stage once"),
        ("fx", "command", 40, fxs.map { $0.replacing(" exact command", with: "…") }, "Yes"),
        ("fx", "command", 47, fxs.map { $0.replacing(" command", with: "…") }, "Yes"),
        ("fx", "command", 60, fxs, "Yes"),
        ("pi", "question", 30, pis, "Yes"), ("pi", "question", 40, pis, "Yes"), ("pi", "question", 60, pis, "Yes")
    ] as [(String, String, Int, [String], String)])
func aLongAnswerIsReadWhole(
    _ agent: String, dialog: String, columns: Int, answers: [String], yes: String
) throws {
    let menu = try #require(AgentMenu.read(narrow(agent, dialog, columns), of: agent, columns: columns))
    #expect(menu.labels == answers)
    #expect(AgentMenu.start(menu.labels).map { menu.labels[$0] } == yes && menu.option(for: "allow")?.label == yes)
    #expect(menu.option(for: "deny")?.label == answers.last { AgentMenu.isNo($0) && !$0.hasPrefix("Never") })
    if ["codex", "muse", "fx"].contains(agent) { #expect(menu.question == toRun) }
}

/// fx cuts the start of a path and the end of what it asks, and says so. What the window's edge cuts it doesn't.
@Test func whatFxCutsIsTold() throws {
    let edit = try #require(AgentMenu.read(narrow("fx", "edit", 40), of: "fx", columns: 40))
    #expect(edit.question == "Allow editing …ces/Upload/Queue.swift?")
    #expect(edit.labels == ["Apply once", "Apply + allow workspace file acc…", "Don't apply"])
    let run = try #require(AgentMenu.read(narrow("fx", "command", 40), of: "fx", columns: 40))
    #expect(run.words == ["Safety review unavailable: the reviewe…"])
}

/// An answer's first row may be as wide as the window. One of Muse's that is cut there has no second.
@Test(arguments: [("muse", 20, ""), ("muse", 13, "…"), ("muse", 14, "…"), ("codex", 13, "")])
func anAnswerThatFillsItsRowIsWhole(_ agent: String, columns: Int, sign: String) {
    let screen = "Trust it?\n\n❯ 1. Yes\n  2. Yes, and always\n     for this folder\n  3. No, stop"
    let labels = ["Yes", "Yes, and always for this folder", "No, stop" + sign]
    #expect(AgentMenu.read(screen, of: agent, columns: columns)?.labels == labels)
}

/// A long path is broken where the window ends. A word that fits in a row is not.
@Test(arguments: [
    ("     /private/tmp/the-upload", "s-of-today from here", ""), ("     /private/tmp/", "the-uploads", ""),
    ("   2. Yes, in /private/tmp/up", "loads-old from here", ""),
    ("  2. Yes, and allow access to", "/private/tmp/the-uploads", " "), ("  3. Yes, and ask no more of", "it", " "),
    ("     /private/tmp/the-upload", "", "")
]) func aBrokenWordHasNoSpaceInIt(_ row: String, next: String, gap: String) {
    #expect(AgentMenu.gap(row, next, wide: 29) == gap)
}

/// A yes that is cut may be one for good, and any other answer may say something else than it seems to.
@Test func aCutAnswerIsOnlyTakenByAClick() {
    let labels = ["Allow uploads to the ser…", "Yes, proceed with the upl…", "Deny"]
    let menu = AgentMenu(options: labels.map { .init(label: $0) })
    #expect(menu.option(for: "allow") == nil && menu.option(for: "deny")?.label == "Deny")
    #expect(AgentMenu.start(labels) == nil && AgentMenu.start(["Keep it in the qu…", "Ask each time"]) == nil)
    #expect(AgentMenu.start(["Yes, and don't ask ag…", "Yes", "No"]) == 1)
    #expect(menu.option(for: labels[0])?.label == labels[0])
}

private let failing = SessionQuestion(
    question: "What should happen to a file that keeps failing after three tries?",
    options: [
        .init(
            label: "Keep it in the queue and try it again when the line is back",
            about: "It is tried again when the connection is back"),
        .init(label: "Drop it from the queue and tell the user which file it was", about: "The user adds it again"),
        .init(label: "Ask each time", about: "A sheet for each file")
    ])
private let whole = failing.options.map(\.label)
/// What each answer means may run on in it.
private let together = failing.options.map { "\($0.label) \($0.about)" }

/// Every answer of a question of the agent's own is there, too, and in the words its file has, if that has the question.
@Test(
    arguments: [
        ("grok", 40, [together[0], "Drop it from the …", whole[2]]),
        ("grok", 60, [together[0], "Drop it from the queue and te…", whole[2]]),
        ("copilot", 40, whole), ("copilot", 60, whole), ("qwen", 40, together), ("qwen", 60, together),
        ("muse", 40, together + ["None of the above"]), ("muse", 60, together + ["None of the above"]),
        ("fx", 40, ["Keep it in the queue and try it", "Drop it from the queue and tell", whole[2]]),
        ("fx", 60, whole)
    ] as [(String, Int, [String])])
func anAnswerIsInTheWordsOfItsFile(_ agent: String, columns: Int, answers: [String]) throws {
    let menu = try #require(AgentMenu.read(narrow(agent, "question", columns), of: agent, columns: columns))
    #expect(menu.question == failing.question && menu.labels == answers && menu.ownWords != nil)
    let another = SessionQuestion(question: "Which order?", options: [.init(label: "Oldest"), .init(label: "Newest")])
    let longer = SessionQuestion(question: failing.question, options: failing.options + [.init(label: "Never")])
    #expect(menu.worded { [another, longer] } == menu)
    let worded = menu.worded { [failing, another] }
    #expect(Array(worded.labels.prefix(3)) == whole && worded.options.map(\.key) == menu.options.map(\.key))
    #expect(worded.options.prefix(3).map(\.note) == failing.options.map(\.about))
}

@Test(arguments: [40, 60]) func hermesOwnQuestionIsReadWhole(columns: Int) throws {
    let menu = try #require(AgentMenu.read(narrow("hermes", "question", columns), of: "hermes", columns: columns))
    #expect(menu.question == failing.question && menu.labels == [whole[0] + " (Recommended)"] + whole[1...])
}

private func told(_ tool: String, _ input: JSONValue) throws -> ToldAsk {
    let hook = JSONValue.obj(["hook_event_name": "PermissionRequest", "tool_name": .string(tool), "tool_input": input])
    return try #require(SessionHook.notification(of: hook).flatMap { ToldAsk($0) })
}

/// So is it with one that a hook told, which has the words but not the answers' keys, or none of a permission's.
@Test(arguments: [40, 60]) func aToldQuestionKeepsItsLongAnswers(columns: Int) throws {
    let run = "touch narrow-66577-notes-of-the-upload-queue.txt && ls -la"
    let command = try #require(
        AgentMenu.read(
            narrow("codex", "command", columns), told: [told("Bash", .obj(["command": .string(run)]))],
            columns: columns))
    #expect(command.labels == codexs && command.options.map(\.key) == ["y", "p", "\u{1B}"] && !command.isCut)
    let options = failing.options.map {
        JSONValue.obj(["label": .string($0.label), "description": .string($0.about)])
    }
    let page = JSONValue.obj(["question": .string(failing.question), "options": .array(options)])
    let question = try #require(
        AgentMenu.read(
            narrow("qwen", "question", columns), told: [told("AskUserQuestion", .obj(["questions": .array([page])]))]))
    #expect(question.labels == whole && question.options.map(\.note) == failing.options.map(\.about))
}

/// What Grok asks about a folder is read whole where the window cuts it, and without the head of its screen, which
/// stands right over it when there is no room for the logo between them.
@Test(arguments: [(40, []), (52, ["Grok Build may run or modify contents in this directory, posing security risks."])])
func groksQuestionAboutAFolderIsReadWhole(columns: Int, risk: [String]) throws {
    let menu = try #require(AgentMenu.read(narrow("grok", "folder", columns), of: "grok", columns: columns))
    #expect(menu.question == "Do you trust the contents of this directory?")
    #expect(menu.words == ["/private/tmp/kproj/uploads"] + risk && menu.labels == ["Yes, proceed", "No, quit"])
}

/// Grok's dialog has one row for what it asks about, and its report has all of that. Another's, or one that is cut
/// itself, doesn't tell it.
@Test(
    arguments: [
        ("agent", 40, #"Start subagent "Look at the retries of the queue and say what they do"?"#, true),
        ("agent", 40, #"Start subagent "Write the tests of the queue"?"#, false),
        ("agent", 40, #"Start subagent "Look at the retries of the queue and say…"#, false), ("agent", 40, "", false),
        ("file", 60, "Allow Edit to /private/tmp/kproj/uploads/narrow-66577-notes-of-the-upload-queue.txt?", true)
    ])
func groksQuestionIsWholeInItsReport(_ dialog: String, columns: Int, report: String, isTold: Bool) throws {
    let menu = try #require(AgentMenu.read(narrow("grok", dialog, columns), of: "grok", columns: columns))
    #expect(menu.question == nil && menu.isCut && menu.words.first?.hasSuffix("…") == true)
    let told = menu.told(by: report)
    #expect(told.question == (isTold ? report : nil) && told.isCut == !isTold && told.labels == menu.labels)
    #expect(told.words == (isTold ? Array(menu.words.dropFirst()) : menu.words))
}
