import Agents
import AppKit
import Core
import DesignKit
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

// The chat in a narrow pane: what is said there keeps its room, and the buttons beside it go under it instead.

/// `view` drawn `width` wide, in a window that isn't shown.
@MainActor private struct Drawn {
    let window: NSWindow, view: NSView

    init(_ content: some View, _ width: CGFloat, _ height: CGFloat? = nil) {
        view = NSHostingView(rootView: content.frame(width: width, height: height))
        view.frame.size = view.fittingSize
        window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.contentView = view
    }

    /// Where the part that says `words`, or begins with them, stands. nil when none does.
    func place(_ words: String) -> NSRect? { part(words)?.spokenFrame }
    func part(_ words: String) -> NSObject? {
        view.layoutSubtreeIfNeeded()
        return spoken(in: view).first { $0.spokenWords?.hasPrefix(words) == true }
    }
    /// Whether the part that says `lower` stands under the one that says `upper`.
    func isUnder(_ lower: String, _ upper: String) throws -> Bool {
        let (lower, upper) = (try #require(place(lower)), try #require(place(upper)))
        return lower.maxY <= upper.minY + 4
    }
}

extension OneAtATime {
    @MainActor @Suite(.serialized) struct NarrowChat {
        private func chat(_ status: AgentStatus = .working, _ change: (inout Session) -> Void = { _ in }) -> ChatModel {
            let app = BareApp().app
            var session = Session(
                id: "a", worktreeId: "w", cwd: "/p", command: "claude", agent: "claude", status: status)
            change(&session)
            app.sessions = [session]
            return ChatModel(id: "a", app: app)
        }
        private func height(_ view: some View, _ width: CGFloat) -> CGFloat {
            NSHostingView(rootView: view.frame(width: width)).fittingSize.height
        }

        /// A waiting message's buttons stand beside it while its words keep their room there, or all of them fit.
        @Test(arguments: [("Then add the error messages to the upload queue", true), ("Yes", false)])
        func aWaitingMessageKeepsItsWords(text: String, under: Bool) throws {
            let next = ChatNext(model: chat { $0.next = [text] }, field: ChatField.Handle())
            let narrow = Drawn(next, 292), wide = Drawn(next, 532)
            #expect(try narrow.isUnder("Send Now", text) == under && !wide.isUnder("Send Now", text))
            #expect(try #require(narrow.place(text)).width > (under ? 200 : 10))
        }

        /// The words by the buttons of an edited message go over them, and the buttons one under another, before a
        /// word of theirs is cut.
        @Test func anEditedMessagesButtonsKeepTheirWords() throws {
            func box(_ width: CGFloat, files: Int?) -> Drawn {
                let model = chat()
                var edit = ChatEdit(turn: "q", place: .start, draft: ChatDraft(text: "Do it"), rest: nil)
                edit.files = files.map { .init(turn: "q", paths: (0..<$0).map { "\($0).ts" }) }
                model.editing = edit
                return Drawn(ChatEditBox(model: model, edit: edit, main: ChatField.Handle()), width)
            }
            let wide = box(560, files: 3), middle = box(392, files: 3), narrow = box(240, files: nil)
            #expect(try !wide.isUnder("Cancel", "Put 3 files back too"))
            #expect(try middle.isUnder("Cancel", "Put 3 files back too") && !middle.isUnder("Send Here", "Cancel"))
            #expect(try narrow.isUnder("New Chat", "Cancel") && narrow.isUnder("Send Here", "New Chat"))
        }

        /// So do the ways on from a question asked aside.
        @Test func theWaysOnFromAnAsideKeepTheirWords() throws {
            let said = ChatAside.Said(id: "1", question: "Why?", answer: "Because.")
            let aside = ChatAside(quote: "the queue", said: [said], conversation: "c")
            func card(_ width: CGFloat) -> Drawn {
                Drawn(ChatAsideCard(model: chat(), aside: aside, field: ChatField.Handle(), room: 300), width)
            }
            #expect(try !card(330).isUnder("Open as Chat", "Add to Message"))
            #expect(try card(220).isUnder("Open as Chat", "Add to Message"))
        }

        /// The button that helps after an error stands under the reason once that would have too little room beside it.
        @Test(arguments: [(292, true), (560, false)] as [(CGFloat, Bool)])
        func anErrorKeepsItsWords(width: CGFloat, under: Bool) throws {
            let reason = "API Error: 401, please run /login to sign in again"
            let model = chat(.error) { $0.summary = reason }
            let line = Drawn(ChatStopped(model: model, reason: reason, session: model.session!), width)
            #expect(try line.isUnder("Sign In in Terminal", reason) == under)
        }

        /// Every answer of a question shows all its words in the chat, as it does alone.
        @Test(arguments: [320, 420] as [CGFloat]) func aLongAnswerIsWhole(width: CGFloat) throws {
            let labels = [
                "Put it last and try again later on (Recommended)", "Give up and tell the user that it wasn’t uploaded",
                "Stop the whole queue"
            ]
            let notes = [
                "The other files go first. Once the network is back it starts over from the first byte, and nobody has "
                    + "to do a thing.",
                "The list shows the file in red then, with a button for another try.",
                "Nothing goes out any more until someone clicks “Continue”."
            ]
            let model = chat(.waiting) {
                $0.summary = "What should happen to a file that still isn’t uploaded after three tries?"
                ($0.choices, $0.choiceNotes) = (labels, notes)
            }
            let drawn = Drawn(
                ChatView(model: model, watched: Watched(.conversation, in: model.app), field: ChatField.Handle()),
                width, 700)
            for (index, label) in labels.enumerated() {
                let row = AnswerRow(key: "\(index + 1)", label: label, note: notes[index], chosen: false) {}
                let place = try #require(drawn.place("\(index + 1)"))
                #expect(abs(place.height - height(row, place.width)) < 1, "\(label): \(place)")
            }
        }

        /// The mark of a recommended answer takes a line of its own before it takes the words' room.
        @Test func theMarkOfAnAnswerLeavesItsWordsTheirRoom() {
            func answer(_ label: String) -> CGFloat {
                height(AnswerRow(key: "1", label: label, note: "", chosen: false) {}, 280)
            }
            let long =
                "Put it last and try again later on, as often as it takes, and tell the user only when all of "
                + "the others are through"
            #expect(answer(long + " (Recommended)") - answer(long) < 20)
            #expect(answer("Yes (Recommended)") == answer("Yes"))
        }

        /// How long a turn took never breaks in two. Under the answer it gives way first, then when the answer came, and
        /// the buttons stay. Over it "Worked for" goes.
        @Test func aTimeStaysOnOneLine() {
            let asked = Date(timeIntervalSince1970: 1000), took = ChatAnswer.took(134), model = chat(.idle)
            let answer = ChatAnswer(ended: asked + 134, began: asked)
            let acts = ChatActs(text: "Done", answer: answer, model: model, translate: (false, {}))
            let under = [400, 180, 110].map { Drawn(acts, $0) }
            #expect(under.map { line in answer.words.count { line.place($0) != nil } } == [2, 1, 0])
            #expect(under.allSatisfy { $0.place("Copy Answer") != nil })
            #expect(Set(under.map(\.view.frame.height)).count == 1)

            func turn(_ id: String, _ role: SessionConversation.Role, _ second: Double) -> ChatModel.Turn {
                .init(id: id, role: role, text: id, at: asked + second)
            }
            let turns = [turn("q", .user, 0), turn("d", .did, 1), turn("a", .agent, 100)]
            let part = ChatPart.all(ChatItem.all(turns, ["a": answer]))[0]
            let over = [400, 185].map { pane in
                Drawn(
                    ChatPartView(part: part, model: model, code: .labelColor, place: ChatPlacing(pane)) { _ in
                        Color.clear.frame(height: 40)
                    }, pane)
            }
            #expect(over[0].place("Worked for " + took) != nil && over[1].place(took) != nil)
            #expect(over[0].view.frame.height == over[1].view.frame.height)
        }

        /// What an agent does stands under its task where the line is too short for both, and a row stays as tall when
        /// that changes. That one is done is said once, not for its mark too.
        @Test(arguments: [(300, true), (800, false)] as [(CGFloat, Bool)])
        func whatAnAgentDoesIsReadable(width: CGFloat, under: Bool) async throws {
            let start = Date(), task = "Look for faults in the upload code"
            var run = Subagent(id: "h", kind: "Explore", task: task, started: start)
            let model = chat { $0.subagentRuns = [run] }
            var step = SessionConversation.Step(tool: "Task", detail: "", id: "t")
            var other = ChatHelper(id: "o", task: "Check the waits", started: start)
            other.ended = start + 5
            step.helpers = [ChatHelper(id: "h", task: task, started: start), other]
            var turn = ChatModel.Turn(id: "d", role: .did, text: "", at: start)
            turn.steps = [step]
            model.show(.init(turns: [turn], more: false, known: true))
            let now = Drawn(ChatNow(model: model), width, 300)
            try #require(now.part("1 agents at work")).spokenPress()
            #expect(try await waitFor { now.place(task) != nil })
            #expect(now.part("Check the waits")?.spokenWords?.components(separatedBy: "Done").count == 2)
            let row = try #require(now.place(task)).height
            #expect((row > 36) == under)   // two lines, and room before the next agent's
            // Its mark stands by the first line.
            let mark = try #require(now.view.allSubviews(of: Spinner.self).first), place = try #require(now.place(task))
            let middle = now.window.convertToScreen(mark.convert(mark.bounds, to: nil)).midY
            #expect(place.maxY - middle < 14, "\(place), \(middle)")
            run.asks = true
            model.app.sessions[0].subagentRuns = [run]
            #expect(try await waitFor { now.part(task)?.spokenWords?.contains("Asks for permission") == true })
            #expect(now.place(task)?.height == row)
        }

        /// A step that never ran says why in its row. "Failed" is for one that did.
        @Test(
            arguments: [(nil, "Failed"), (.denied, "Denied"), (.skipped, "Skipped")]
                as [(SessionConversation.Step.NotRun?, String)])
        func aStepSaysWhyItNeverRan(why: SessionConversation.Step.NotRun?, words: String) throws {
            var step = SessionConversation.Step(tool: "Bash", detail: "make clean", failed: true)
            step.notRun = why
            let row = Drawn(ChatStepRow(step: step, model: chat()), 292)
            #expect(try #require(row.part("make clean")).spokenWords == "make clean, \(words)")
        }

        /// A step is one line until it is opened. Then its command stands whole: its first lines, and the rest once
        /// they are asked for.
        @Test func anOpenStepShowsItsWholeCommand() async throws {
            let rig = try await AppRig(files: [:])
            defer { rig.done() }
            let long = "swift test --filter UploadQueueTests --parallel --num-workers 4 --xunit-output results.xml"
            let command = long + (2...20).map { "\necho \($0)" }.joined()
            let model = ChatModel(id: try await rig.chat(ran: command).id, app: rig.app)
            let read = try await rig.client.call(SessionConversation(id: model.id))
            let step = try #require(read?.turns.last?.steps?.first)

            let row = Drawn(ChatStepRow(step: step, model: model), 292, 600), closed = try #require(row.part(long))
            let line = height(Text(verbatim: "a").font(.ui(TextSize.row)), 292)
            #expect(closed.spokenWords == long && closed.spokenFrame.height < line * 2)
            closed.spokenPress()
            #expect(try await waitFor(10) { row.part("Show All") != nil })
            let open = try #require(row.part(long))
            #expect(open.spokenWords?.hasSuffix("echo 12") == true && open.spokenFrame.height > line * 11)
            try #require(row.part("Show All")).spokenPress()
            #expect(try await waitFor { row.part(long)?.spokenWords == command })
            #expect(try #require(row.place(long)).height > line * 18)
        }
    }
}

extension AppRig {
    /// A chat with an agent that ran `command`.
    fileprivate func chat(ran command: String) async throws -> Session {
        let folder = root.appendingPathComponent("agents"), file = root.appendingPathComponent("chat.jsonl")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(AgentManifest(id: "claude", name: "Claude Code", command: "/bin/sleep", args: ["30"]))
            .write(to: folder.appendingPathComponent("claude.json"))
        let chat = try await client.call(SessionCreate(cwd: repo, agent: "claude"))
        app.sessions = [chat]
        func said(_ role: String, _ block: [String: Any]) -> [String: Any] {
            [
                "type": role, "timestamp": "2026-12-29T09:00:00.000Z",
                "message": ["id": "m", "role": role, "content": [block]]
            ]
        }
        let lines = [
            said("user", ["type": "text", "text": "Run the tests"]),
            said("assistant", ["type": "tool_use", "id": "t", "name": "Bash", "input": ["command": command]]),
            said("user", ["type": "tool_result", "tool_use_id": "t", "content": "All passed"])
        ]
        try lines.map { try JSONSerialization.data(withJSONObject: $0) + [10] }.reduce(Data(), +).write(to: file)
        _ = try await client.call(SessionHook(id: chat.id, event: "done", transcript: file.path))
        return chat
    }
}
