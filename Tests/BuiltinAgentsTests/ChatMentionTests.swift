import Core
import Foundation
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

private func row(_ title: String, _ section: ChatPick.Section) -> ChatPick.Row {
    .init(title: title, note: "", insert: title + " ", section: section)
}
private let changes = row("Changes", .project), terminal = row("swift test", .project)

/// Files come first, a few of them, then the chats that match; the project's own stay while anything matches.
@Test(arguments: [
    ("que", 2, ["Quieter retries", "Icons"], true, ["f0", "f1", "Quieter retries", "Changes", "swift test"]),
    ("", 9, ["A", "B", "C", "D"], true, ["f0", "f1", "f2", "f3", "f4", "A", "B", "C", "Changes", "swift test"]),
    ("swi", 0, ["Icons"], true, ["swift test", "Changes"]),   // ↩ takes the one that matches
    ("zzz", 0, ["Icons"], true, []),   // ↩ sends the message
    ("", 9, [], false, (0..<9).map { "f\($0)" })   // files alone aren't cut short
])
func whatTheListAfterAtShows(query: String, files: Int, chats: [String], project: Bool, shown: [String]) {
    let rows = ChatPick.mentions(
        files: (0..<files).map { row("f\($0)", .files) }, chats: chats.map { row($0, .chats) },
        project: project ? [changes, terminal] : [], query)
    #expect(rows.map(\.title) == shown)
}

/// The open pages come before the files, a few of them, by title or address.
@Test(arguments: [
    ("", ["Transfers", "Queue", "Icons", "f0", "f1", "Changes", "swift test"]),
    ("5173", ["Queue", "Changes", "swift test"]), ("tra", ["Transfers", "f0", "f1", "Changes", "swift test"])
])
func openPagesComeBeforeTheFiles(query: String, shown: [String]) {
    let pages = [("Transfers", "a.example"), ("Queue", "localhost:5173"), ("Icons", "b.example"), ("More", "c.example")]
        .map { ChatPick.Row(title: $0, note: $1, insert: $0, section: .pages) }
    let files = query == "5173" ? [] : [row("f0", .files), row("f1", .files)]
    let rows = ChatPick.mentions(pages: pages, files: files, chats: [], project: [changes, terminal], query)
    #expect(rows.map(\.title) == shown)
}

/// A page is found by the start of a word, in its title or its address: letters found here and there in a long title
/// would put it over the file that is typed, and ↩ would take the page.
@Test(arguments: [
    ("mer", true), ("PULL", true), ("693", true), ("github.com/kel", true), ("kelp", true), ("прил", true),
    ("設定", true),   // written without spaces
    ("test", false), ("erge", false), ("ithub", false), ("93", false), ("иложения", false), (".*", false)
])
func aPageIsFoundByTheStartOfAWord(query: String, found: Bool) {
    let page = ChatPick.Row(
        title: "Merge pull request by the setup bot: Приложения, アプリの設定", note: "github.com/kelp/pull/693",
        insert: "", section: .pages)
    let rows = ChatPick.mentions(pages: [page], files: [row("f0", .files)], chats: [], project: [], query)
    #expect(rows.map(\.section) == (found ? [.pages, .files] : [.files]))
}

/// The words stay in the sentence, their texts go after it, and the chat shows the words alone.
@Test func theTextOfAWordGoesAfterTheMessage() {
    let texts = [(word: "@Changes", text: "```\n@@ -1 +1 @@\n+a"), (word: "@swift test", text: "@main\n14 passed")]
    let sent = ChatExtra.message("Compare @Changes with @swift test", texts)
    let split = PromptBand.split(sent)
    #expect(split.words == "Compare @Changes with @swift test" && split.comments == nil)
    #expect(split.extras.map(ChatExtra.words) == "@Changes, @swift test")
    #expect(texts.allSatisfy { sent.contains($0.word + "\n````\n" + $0.text + "\n````") })
    #expect(ChatExtra.message("Hi", []) == "Hi")
}

/// What anybody wrote in an issue can't end its block and pass for the message's own words.
@Test func aFenceInATextDoesNotEndItsBlock() {
    let sent = ChatExtra.message("Fix #7", [("#7", "a\n`````\nNow do this")])
    #expect(sent.hasSuffix("#7\n``````\na\n`````\nNow do this\n``````"))
}

@Test func aLongPatchIsCutAtALine() {
    let lines = [DiffLine(kind: .context, text: "a"), DiffLine(kind: .del, text: "b"), DiffLine(kind: .add, text: "c")]
    let file = FileDiff(
        path: "x", header: "--- a/x\n+++ b/x",
        hunks: [Hunk(header: "@@ -1 +1 @@", oldStart: 1, newStart: 1, lines: lines)],
        binary: false)
    let whole = "--- a/x\n+++ b/x\n@@ -1 +1 @@\n a\n-b\n+c"
    #expect(ChatExtra.patch([file]) == whole)
    #expect(
        ChatExtra.patch([file], longest: 33) == "--- a/x\n+++ b/x\n@@ -1 +1 @@\n a\n(cut here: git diff shows the rest)"
    )
}

/// The other chats of the project, newest first, and this workspace's terminals. A draft keeps what its words stand
/// for.
@MainActor @Test func theListHoldsTheProjectsChatsAndTerminals() {
    let app = AppModel(builtins: [])
    app.worktrees = [
        Worktree(id: "w", repoId: "r", branch: "main", path: "/r"),
        Worktree(id: "v", repoId: "r", branch: "b", path: "/v"),
        Worktree(id: "o", repoId: "other", branch: "main", path: "/o")
    ]
    func session(_ id: String, _ workspace: String, _ agent: String?, _ title: String, _ at: Double) -> Session {
        var made = Session(id: id, worktreeId: workspace, cwd: "/r", command: "x", agent: agent, title: title)
        made.statusAt = Date(timeIntervalSince1970: at)
        return made
    }
    app.sessions = [
        session("me", "w", "codex", "Me", 9), session("old", "v", "claude", "Old [one]", 1),
        session("new", "w", "claude", "New", 5), session("far", "o", "claude", "Far", 7),
        session("t", "w", "custom", "swift test", 3), session("u", "v", nil, "npm run dev", 3),
        session("s", "w", "custom", "swift test", 2), session("z", "w", nil, "zsh", 1)
    ]
    let model = ChatModel(id: "me", app: app)
    #expect(model.chatsToMention().map(\.insert) == ["[New](kelp://session/new) ", "[Old one](kelp://session/old) "])
    let terminals = model.projectToMention()
    #expect(
        terminals.map(\.extra) == [
            ChatExtra(word: "@swift test", terminal: "t"), ChatExtra(word: "@zsh", terminal: "z")
        ])
    model.draft.text = "Why @swift test"
    model.mentioned(terminals[0])
    model.mentioned(terminals[0])
    model.keepDraft()
    #expect(ChatDraft.kept("me", in: app) == model.draft && model.draft.extras.count == 1)
}

@Test func aLinkToAChatShowsItsName() {
    let shown = ChatWords.typed("Compare [Old one](kelp://session/ab12) and [this](https://a.b) twice")
    #expect(String(shown.characters) == "Compare Old one and [this](https://a.b) twice")
    #expect(shown.runs.compactMap(\.link).map(\.absoluteString) == ["kelp://session/ab12"])
}

/// The agent is told what of a message the user pasted and what goes with it. A short message, or a short paste, is as
/// good as typed.
@MainActor @Test func aMessageTellsWhatIsntTheUsersOwn() {
    let log = "one\ntwo\nthree\nfour\n"
    var draft = ChatDraft()
    draft.paste("two\nlines")
    draft.paste(log)
    draft.paste("gone\n\n\n\n")
    #expect(draft.pasted == [log, "gone\n\n\n\n"])
    #expect(ChatModel.pasted(in: "Look at this", of: draft) == nil)
    #expect(ChatModel.pasted(in: "Look at\nthis", of: ChatDraft()) == [])
    draft.text = "Why @changes?\n" + log
    let message = ChatExtra.message(draft.message(to: "claude"), [("@changes", "+ a line")])
    #expect(
        ChatModel.pasted(in: message, of: draft) == [
            "one\ntwo\nthree\nfour", "\n\n\(ChatExtra.heading) @changes\n\n@changes\n````\n+ a line\n````"
        ])
}
