import Agents
import AppKit
import Core
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinAgents
@testable import BuiltinFiles
@testable import EditorKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

private typealias Turn = SessionConversation.Turn
private func said(_ role: SessionConversation.Role, _ text: String) -> Turn {
    Turn(id: UUID().uuidString, role: role, text: text)
}
private func did(_ deeds: [ChatDeed], _ files: [String] = []) -> Turn {
    var turn = said(.did, "Steps")
    turn.deeds = deeds
    turn.files = files.map { .init(path: $0, added: 1, removed: 0) }
    return turn
}
private func noted(_ note: ChatNotice) -> Turn {
    var turn = said(.did, note.words)
    turn.note = note
    return turn
}
private func printed(_ text: String) -> Turn {
    var turn = said(.agent, text)
    turn.printed = .plain
    return turn
}

/// Who speaks is said once for all that comes till the other does. A name in a title or a step isn't taken for a mark.
@Test @MainActor func aChatIsADocument() {
    let turns = [
        said(.user, "Make uploads survive a lost connection.\nKeep the order."),
        said(.agent, "A failed upload never leaves `running`."),
        did([ChatDeed(.edited, 2), ChatDeed(.ran, 3)], ["/p/Queue.swift", "/p/my_file.swift"]),
        said(.agent, "| a | b |\n| --- | --- |\n| 1 | 2 |"), noted(ChatNotice(.compacted)),
        said(.user, "Thanks" + CommentSend.heading + "x"), printed("a ``` b"),
        did([ChatDeed(.edited, 6)], (1...6).map { "/p/\($0).swift" })
    ]
    var document = ChatDocument(title: "Fix `run`_ing", agent: "Codex", about: ["Codex", "GPT-6"], turns: turns)
    #expect(
        document.text == """
            # Fix \\`run\\`\\_ing

            Codex · GPT-6

            ## You

            Make uploads survive a lost connection.\("  ")
            Keep the order.

            ## Codex

            A failed upload never leaves `running`.

            *Edited Queue.swift, my\\_file.swift, ran 3 commands*

            | a | b |
            | --- | --- |
            | 1 | 2 |

            *Conversation compacted*

            ## You

            Thanks

            *With comments on the changes*

            ## Codex

            ````
            a ``` b
            ````

            *Edited 6 files*

            """)
    document.more = true
    #expect(document.text.contains("GPT-6\n\n*The chat began before this.*\n\n## You"))
}

/// The agent's words are in the reader's language. The user's own, and what a command printed, stay as they are.
@Test @MainActor func aDocumentIsInTheReadersLanguage() {
    let fixed = "The queue is fixed."
    var document = ChatDocument(
        title: "t", agent: "a", turns: [said(.user, fixed), said(.agent, fixed), printed(fixed)])
    document.translated = [fixed: "Очередь починена."]
    #expect(document.text == "# t\n\n## You\n\n\(fixed)\n\n## a\n\nОчередь починена.\n\n```\n\(fixed)\n```\n")
}

/// A block of code that a message leaves open ends with it, also in a list's item and in a quote.
@Test(arguments: [
    ("Run:\n```sh\nmake", "\n```"), ("````md\n```\nx", "\n````"), ("~~~\n```", "\n~~~"), ("```\nx\n````", ""),
    ("- so:\n  ```\n  x", "\n  ```"), ("1. ```\n   x", "\n   ```"), ("> ```\n> x", "\n> ```"), ("```a``` b", "")
])
@MainActor func aBlockOfCodeEndsWithItsMessage(text: String, end: String) {
    let document = ChatDocument(title: "t", agent: "a", turns: [said(.agent, text), said(.user, "```\n<b>")])
    #expect(document.text == "# t\n\n## a\n\n\(text)\(end)\n\n## You\n\n```\n<b>\n```\n")
}

/// A path with a space stands in `<…>`, as a Markdown tab wants it. In code it stays as it was written.
@Test(arguments: [
    (
        "![a](out/my chart.png \"b\")\n- [`c d.swift`](/e/c d.swift:12)",
        "![a](<out/my chart.png> \"b\")\n- [`c d.swift`](</e/c d.swift:12>)"
    ),
    ("[a](b.md) [c](<d e.md>) `[f](g h.md)`", "[a](b.md) [c](<d e.md>) `[f](g h.md)`"),
    ("```md\n[a](b c.md)\n```\n[a](b c.md)", "```md\n[a](b c.md)\n```\n[a](<b c.md>)")
])
@MainActor func aPathWithASpaceIsReadInADocument(text: String, written: String) {
    let document = ChatDocument(title: "t", agent: "a", turns: [said(.agent, text)])
    #expect(document.text == "# t\n\n## a\n\n\(written)\n")
}

/// A tag the user typed is a word, not a tag of the page.
@Test @MainActor func whatIsTypedIsRead() {
    let document = ChatDocument(title: "t", agent: "a", turns: [said(.user, "Why is <b> in `<p>` not </b>, 1 < 2?")])
    #expect(document.text.contains("Why is \\<b> in `<p>` not \\</b>, 1 < 2?"))
}

/// What a translated message is written from says what it said before.
@Test(arguments: [
    "**Fixed in `Queue.swift`:** it’s free", "Now **bold and `code`**.", "It is **very *much* so** *here*",
    "~~old `name`~~ new", "See **[the page](https://example.com/a)**.", "Use ``a`b`` and `` `c` ``.",
    "First  \nSecond", "- First  \n    second\n    - deeper  \n        still", "9. nine\n10. ten\n\n    more of ten",
    "````md\n```sh\nmake\n```\n````", "| A | B |\n| --- | --- |\n| `a \\| b` | c \\| d |"
])
func marksAreWrittenAsTheyWereRead(text: String) {
    #expect(ChatMarkdown.source(ChatMarkdown.blocks(text)) == text)
}

/// A mark with a space at its inner side is none, and the translator puts them there.
@Test func noSpaceIsInsideAMark() {
    var bold = AttributedString(" One ")
    bold.inlinePresentationIntent = .stronglyEmphasized
    let text = AttributedString("Now") + bold + AttributedString("two")
    #expect(ChatMarkdown.source([.text(text, heading: nil)]) == "Now **One** two")
}

@Test(
    arguments: [
        ("Upload queue", [], "untitled:Upload queue.md"), ("a/b: c", [], "untitled:ab c.md"),
        ("//", [], "untitled:Chat.md"),
        ("Queue", ["untitled:Queue.md"], "untitled:Queue 2.md"),
        ("Queue", ["untitled:Queue.md", "untitled:Queue 2.md"], "untitled:Queue 3.md")
    ] as [(String, [String], String)])
@MainActor func aDocumentHasANameOfItsOwn(name: String, taken: [String], uri: String) {
    #expect(NewDocument.free(name, taken) == uri)
}

/// A chat with an answer in its agent's file, and the window it is in.
@MainActor private final class Told {
    let rig: AppRig, chat: Session, main: MainWindowController
    let words = "The queue was stuck because of a lost connection. All of its tests pass again now."
    var opened: String? { NewDocument.text("untitled:Upload queue.md", rig.app) }

    init() async throws {
        rig = try await AppRig(files: [:])
        let folder = rig.root.appendingPathComponent("agents"), file = rig.root.appendingPathComponent("chat.jsonl")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(AgentManifest(id: "claude", name: "Claude Code", command: "/bin/sleep", args: ["30"]))
            .write(to: folder.appendingPathComponent("claude.json"))
        chat = try await rig.client.call(
            SessionCreate(worktreeId: rig.workspace.id, agent: "claude", title: "Upload queue"))
        rig.app.upsert(chat)
        main = MainWindowController(app: rig.app)
        rig.app.extensions.reload()
        main.showWorkspace(rig.workspace.id)
        let said: [[String: Any]] = [["type": "text", "text": words]]
        let lines: [[String: Any]] = [
            [
                "type": "user", "timestamp": "2026-12-27T09:00:00.000Z",
                "message": ["role": "user", "content": "Why is it stuck?"]
            ],
            [
                "type": "assistant", "timestamp": "2026-12-27T09:01:00.000Z",
                "message": ["id": "m", "role": "assistant", "model": "claude-opus-5-6", "content": said]
            ]
        ]
        try lines.map { try JSONSerialization.data(withJSONObject: $0) + [10] }.reduce(Data(), +).write(to: file)
        _ = try await rig.client.call(SessionHook(id: chat.id, event: "done", transcript: file.path))
    }
    func done() { rig.done() }
}

extension OneAtATime {
    /// The document is beside its chat, and in the reader's language when the chat's switch is on.
    @Test func aChatOpensAsADocument() async throws {
        let told = try await Told()
        defer { told.done() }
        let app = told.rig.app, chat = told.chat.id
        app.workbench.openDocument?(chat)
        #expect(try await waitFor(10) { told.opened != nil })
        #expect(app.workbench.tabURIs == [TabURI.session(chat), "untitled:Upload queue.md"])
        let day = try Date("2026-12-27T09:00:00Z", strategy: .iso8601)
        #expect(
            told.opened == """
                # Upload queue

                Claude Code · Opus 5.6 · \(day.formatted(.dateTime.day().month(.wide).year()))

                ## You

                Why is it stuck?

                ## Claude Code

                \(told.words)

                """)

        // What the chat's page shows translated isn't translated again.
        let pane = try #require(SessionTab.of(chat, in: app)?.pane), russian = Locale.Language(identifier: "ru")
        pane.showChat(true)
        let model = try #require(pane.chat?.model)
        model.reads = russian
        model.translator = { _, _ in throw CocoaError(.featureUnsupported) }   // the page translates no more by itself
        model.translate(all: true)
        model.known = [russian: ["The queue was stuck because of a lost connection.": "Очередь стояла."]]
        await ChatDocument.open(chat, in: app, by: { lines, _ in lines.map { _ in "Тесты проходят." } }, ["ru"])
        let second = try #require(NewDocument.text("untitled:Upload queue 2.md", app))
        #expect(second.hasSuffix("## You\n\nWhy is it stuck?\n\n## Claude Code\n\nОчередь стояла. Тесты проходят.\n"))
    }

    /// A long chat takes a while to translate. It is shown at once, wherever the user was; then they go on elsewhere and
    /// aren't taken back, or do without the document.
    @Test(arguments: [false, true]) func aDocumentThatIsWaitedFor(cancelled: Bool) async throws {
        let told = try await Told()
        defer { told.done() }
        let app = told.rig.app, name = "untitled:Upload queue.md",
            window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered,
                defer: false)
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        ChatModel(id: told.chat.id, app: app).translate(all: true)
        var other = told.rig.workspace
        other.id = "other"
        app.worktrees.append(other)
        app.workbench.show(workspace: "other")
        let (gate, over) = AsyncStream<Void>.makeStream()
        let opening = Task {
            await ChatDocument.open(
                told.chat.id, in: app,
                by: { lines, _ in
                    for await _ in gate {}
                    return lines
                }, ["ru"])
        }
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        func card() -> [NSView]? {
            NSApp.windows.compactMap { $0.contentView?.superview ?? $0.contentView }.flatMap(views).map(views).first {
                "\(type(of: $0[0]))" == "BannerCard"
                    && $0.contains { ($0 as? NSTextField)?.stringValue == "Translating…" }
            }
        }
        #expect(try await waitFor(10) { card() != nil })
        #expect(app.workbench.tabURIs == [TabURI.session(told.chat.id)])
        app.workbench.show(workspace: "other")
        let button = card()?.lazy.compactMap { $0 as? NSButton }.first { $0.title == "Cancel" }
        if cancelled { click(try #require(button)) }
        over.finish()
        await opening.value
        #expect((told.opened == nil) == cancelled)
        #expect(app.workbench.workspaceId == "other" && !app.workbench.tabURIs.contains(name))
        #expect((app.workbench.layouts[told.rig.workspace.id].tab(uri: name) == nil) == cancelled)
        #expect(try await waitFor(5) { card() == nil })
    }

    /// It is offered after Share…, in the row's menu and in the tab's, where Kelp can read the conversation.
    @Test func aChatsMenuOpensItAsADocument() throws {
        func chat(_ agent: String) -> Session {
            Session(id: agent, worktreeId: "w", cwd: "/", command: agent, agent: agent, status: .done, title: agent)
        }
        let repo = Repo(id: "r", name: "Atlas", path: "/tmp/kelp-atlas")
        try withSidebar(
            repos: [repo], worktrees: [Worktree(id: "w", repoId: "r", branch: "main", path: repo.path)],
            sessions: [chat("claude"), chat("gemini")]
        ) { vc, outline in
            var opened: [String] = []
            vc.app.workbench.openDocument = { opened.append($0) }
            for (id, offered) in [("claude", ["Share…", "Open as Markdown"]), ("gemini", [])] {
                let row = try #require(
                    (0..<outline.numberOfRows).first {
                        (outline.item(atRow: $0) as? SidebarController.Node)?.kind == .agent(id)
                    })
                let tab = NSMenu()
                AgentActions(vc.app).addSessionItems(to: tab, id)
                for menu in [try rowMenu(vc, outline, row: row), tab] {
                    let items = menu.items.drop { $0.title != "Copy Link" }.dropFirst()
                    #expect(items.prefix { $0.title != "Copy Context" }.map(\.title) == offered)
                    if let item = menu.item(withTitle: "Open as Markdown") {
                        menu.performActionForItem(at: menu.index(of: item))
                    }
                }
            }
            #expect(opened == ["claude", "claude"])
        }
    }

    /// It opens on its page, whatever files open as. One too long to write on opens in its preview.
    @Test(arguments: [false, true]) func aDocumentOpensToBeRead(long: Bool) async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        rig.app.settings.set(SettingKeys.markdownMode, "edit")
        let text = String(repeating: "Some words\n\n", count: long ? CodeEditor.pageLimit / 12 + 1 : 1)
        rig.app.uiState["document.untitled:Long.md"] = .string(text)
        let tab = UntitledTab(uri: "untitled:Long.md", app: rig.app), page = try #require(tab.markdown)
        #expect(page.writesOnPage != long && page.currentMode == "preview")
        #expect(page.editor.view.isHidden == long && page.view.allSubviews(of: DropWebView.self).isEmpty != long)
        let icon = rig.app.fileIcons.image("Long.md").tiffRepresentation
        #expect(icon != nil && tab.icon?.tiffRepresentation == icon)
    }

    /// It is there after a launch, and asks to be saved only once it was changed.
    @Test func aDocumentStaysUntilItsTabIsClosed() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let app = rig.app, main = MainWindowController(app: app)
        defer { withExtendedLifetime(main) {} }
        app.extensions.reload()
        main.showWorkspace(rig.workspace.id)
        let made = try #require(
            await app.call(SessionCreate(worktreeId: rig.workspace.id, command: "cat", title: "Upload queue")))
        app.upsert(made)
        app.uiState["document.untitled:Gone.md"] = "its workspace was removed"
        NewDocument.open("# Upload queue\n\nHello\n", named: "Upload queue", besideChat: made.id, in: app)
        let uri = "untitled:Upload queue.md"
        #expect(app.workbench.tabURIs.contains(uri) && NewDocument.text("untitled:Gone.md", app) == nil)

        for launch in 1...2 {
            let tab = UntitledTab(uri: uri, app: app)
            #expect(tab.title == "Upload queue.md" && tab.editor.text == "# Upload queue\n\nHello\n", "\(launch)")
            #expect(!tab.isEdited && tab.proposed == "Upload queue.md")
        }
        let tab = UntitledTab(uri: uri, app: app)
        tab.editor.setText("changed")
        tab.editor.onChange?("changed")
        #expect(tab.isEdited)
        tab.editor.setText("# Upload queue\n\nHello\n")
        tab.editor.onChange?("# Upload queue\n\nHello\n")
        try #require(!tab.isEdited)   // closing it would ask
        #expect(await tab.close() && NewDocument.text(uri, app) == nil)
        app.uiState["document." + uri] = "Hello"
        tab.discard()   // Don't Save
        #expect(NewDocument.text(uri, app) == nil)
    }
}
