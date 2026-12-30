import AppKit
import Core
import DesignKit
import TestSupport
import Testing

@testable import BuiltinAgents
@testable import KelpKit

/// The chat's field on the page of an empty workspace, and what a chat is started with there.
@MainActor
struct ChatStartTests {
    /// What the page was asked to start, and whether it did.
    @MainActor final class Started {
        var orders: [StartOrder] = [], works = true
    }
    private let rig = BareApp(), started = Started()

    private func chat(_ agent: String = "codex", repo: String? = nil, ago: TimeInterval, argv: [String] = []) -> Session
    {
        var chat = Session(
            worktreeId: rig.workspace.id, cwd: rig.repo, command: agent, agent: agent,
            createdAt: Date(timeIntervalSinceNow: -ago), argv: argv)
        if let repo {
            let other = Worktree(repoId: repo, branch: "main", path: "/tmp/kelp-bare/" + repo)
            rig.app.worktrees.append(other)
            chat.worktreeId = other.id
        }
        return chat
    }
    private func place(_ agent: String = "codex") -> StartFieldPlace {
        StartFieldPlace(workspace: rig.workspace, agent: agent) { [started] order in
            started.orders.append(order)
            return started.works
        }
    }
    private func field(_ agent: String = "codex") -> (start: ChatStart, window: NSWindow, text: NSTextView?) {
        let start = ChatStart(place(agent), rig.app)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 300), styleMask: .titled, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = start.view
        start.view.layoutSubtreeIfNeeded()
        start.focus()
        return (start, window, window.firstResponder as? NSTextView)
    }

    /// The settings are those of the agent's newest chat in this project, else of its newest at all. One another agent
    /// started has the model it was given there, so it says nothing.
    @Test func itGoesByTheNewestChatOfItsAgent() {
        #expect(ChatBeginning(place(), rig.app).like == nil)
        let far = chat(repo: "other", ago: 10)
        var helper = chat(ago: 1)
        helper.parent = "x"
        rig.app.sessions = [far, helper, chat("claude", ago: 1)]
        #expect(ChatBeginning(place(), rig.app).like?.id == far.id && !ChatBeginning(place(), rig.app).isNear)
        let near = chat(ago: 100), older = chat(ago: 200)
        rig.app.sessions += [older, near]
        let found = ChatBeginning(place(), rig.app)
        #expect(found.like?.id == near.id && found.isNear)
    }

    /// The model is told only when somebody picked it: by the name its file has, "opus[1m]" would lose its window. A
    /// mode that asks for nothing isn't taken over.
    @Test(
        arguments: [
            ("claude", [], ChatSetup.Mode.plan, nil, ChatSetup.Mode.plan),
            ("claude", ["claude", "--model", "opus"], .bypassPermissions, "opus", nil),
            ("codex", ["codex", "-m", "gpt-6-luna"], .auto, "gpt-6-luna", .auto),
            ("codex", ["codex"], .plan, nil, nil)
        ] as [(String, [String], ChatSetup.Mode, String?, ChatSetup.Mode?)])
    func itTakesOverWhatThatChatRanWith(
        agent: String, argv: [String], mode: ChatSetup.Mode, model: String?, starts: ChatSetup.Mode?
    ) {
        rig.app.sessions = [chat(agent, ago: 1, argv: argv)]
        var beginning = ChatBeginning(place(agent), rig.app)
        beginning.takeOver(ChatSetup(model: "in-its-file", effort: "high", mode: mode))
        let order = beginning.order(agent, "Hi", pasted: nil, elsewhere: false)
        #expect(beginning.setup.model == "in-its-file")
        #expect(order.model == model && order.effort == "high" && order.mode == starts)
        let other = beginning.order("grok", "Hi", pasted: nil, elsewhere: true)
        #expect(other.agent == "grok" && other.model == nil && other.effort == nil && other.mode == nil)
    }

    /// What is picked goes with the start, and an effort the new model hasn't goes.
    @Test func whatIsPickedGoesWithTheStart() {
        rig.app.sessions = [chat(ago: 1)]
        var beginning = ChatBeginning(place(), rig.app)
        beginning.takeOver(ChatSetup(model: "gpt-6-luna", effort: "xhigh", mode: .manual))
        let models = [
            SessionOffers.Model(id: "gpt-6-luna", name: "gpt-6-luna", efforts: ["high", "xhigh"]),
            SessionOffers.Model(id: "small", name: "Small", efforts: ["low"])
        ]
        beginning.pick(SessionTune(id: "", mode: .auto), from: models)
        beginning.pick(SessionTune(id: "", model: "small"), from: models)
        #expect(beginning.setup == ChatSetup(model: "Small", mode: .auto))
        beginning.pick(SessionTune(id: "", effort: "low"), from: models)
        let order = beginning.order("codex", "", pasted: nil, elsewhere: false)
        #expect(order.model == "small" && order.effort == "low" && order.mode == .auto && order.prompt == nil)
    }

    /// ↩ starts the agent with the words and the files. They stay in the field when it didn't start, and go once it did.
    @Test func returnStartsItWithWhatIsThere() async throws {
        started.works = false
        let (start, window, text) = field()
        defer { window.close() }
        let typed = try #require(text)
        typed.insertText("Look at this", replacementRange: NSRange())
        start.model.draft.add([rig.repo + "/notes.md"])
        start.start("codex", elsewhere: false)
        #expect(try await waitFor { started.orders.count == 1 && start.model.beginning?.isStarting == false })
        #expect(started.orders[0].prompt == "\(rig.repo)/notes.md Look at this")
        #expect(typed.string == "Look at this" && start.model.draft.files.count == 1)
        started.works = true
        start.start("claude", elsewhere: true)
        #expect(try await waitFor { typed.string.isEmpty })
        #expect(started.orders.count == 2 && start.model.draft == ChatDraft())
        #expect(started.orders[1].prompt == "@\(rig.repo)/notes.md Look at this" && started.orders[1].elsewhere)
    }

    /// What is typed is there when the page is made again, as it is whenever the agents change, and when another chat's
    /// words are kept meanwhile.
    @Test func whatIsTypedStaysWithTheWorkspace() throws {
        defer { rig.app.uiState[ChatDraft.key] = nil }
        let (_, window, text) = field()
        defer { window.close() }
        try #require(text).insertText("Half a thought", replacementRange: NSRange())
        window.contentView = NSView()
        rig.app.sessions = [chat(ago: 1)]
        ChatDraft(text: "Another").keep(rig.app.sessions[0].id, in: rig.app)
        #expect(ChatStart(place(), rig.app).model.draft.text == "Half a thought")
    }

    /// The page grows with the words, and the list opens under them without moving anything.
    @Test func thePageHasTheChatsField() async throws {
        let (start, window, text) = field()
        defer { window.close() }
        #expect(start.model.fieldSays == "What should Codex do?")
        let one = start.view.fittingSize.height
        try #require(text).insertText("one\ntwo\nthree\nfour", replacementRange: NSRange())
        #expect(try await waitFor { start.view.fittingSize.height > one + 30 })
        #expect(start.list.fittingSize.height == 0)
        start.put("Make a doc: ")
        #expect(start.model.draft.text == "Make a doc: ")
    }
}
