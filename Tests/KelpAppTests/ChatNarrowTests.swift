import Agents
import AppKit
import Core
import DesignKit
import SwiftUI
import TestSupport
import Testing

@testable import BuiltinAgents
@testable import KelpKit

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
                edit.files = files.map { .init(turn: "q", count: $0) }
                model.editing = edit
                return Drawn(ChatEditBox(model: model, edit: edit), width)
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
    }
}
