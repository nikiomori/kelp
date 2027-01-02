import AppKit
import Core
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

private let brief = TaskBrief(title: "Share a station", words: "Send it as a link.", wrote: "let’s share them")
private let told = "It is done when: it opens.\n\nkelp tree draft \"Where?\""
private let turn = SessionConversation.Turn(id: "u", role: .user, text: brief.message(telling: told), at: .now)

extension OneAtATime {
    @MainActor @Suite(.serialized) struct TaskChat {
        private func chat() -> ChatModel {
            let app = BareApp().app
            app.sessions = [Session(id: "s", cwd: "/tmp", command: "claude", agent: "claude")]
            return ChatModel(id: "s", app: app)
        }

        /// It begins with the task and the user's words, and what Kelp told the agent is folded until it is asked for.
        @Test func aTasksChatBeginsWithTheUsersWords() throws {
            let model = chat()
            let host = NSHostingView(rootView: PromptBand(text: turn.text, model: model).frame(width: 420))
            host.frame.size = host.fittingSize
            let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            func words() -> [String] {
                host.layoutSubtreeIfNeeded()
                return spoken(in: host).compactMap(\.spokenWords)
            }
            let before = words()
            #expect(before.contains("You: Share a station: Send it as a link.: You wrote: “let’s share them”"))
            #expect(!before.contains { $0.contains("It is done when") })
            let fold = try #require(spoken(in: host).first { $0.spokenWords == "What Kelp told the agent" })
            fold.spokenPress()
            #expect(model.holds && model.isUnfolding)   // the page stays where it is
            #expect(words().contains { $0.contains(told) })
        }

        /// Asked another way, the message still tells the agent how Kelp wants it done.
        @Test func anEditedTaskKeepsWhatTheAgentWasTold() async throws {
            let model = chat()
            await model.edit(turn, at: .start)
            let edit = try #require(model.editing), rest = try #require(edit.rest)
            #expect(!edit.draft.text.contains("kelp"))
            #expect(edit.draft.text + "\n\n" + rest == turn.text)
        }

        /// Someone who writes about the tag sees all they wrote.
        @Test(arguments: ["Why does <kelp-told> stand here?", "Why does\n\n<kelp-told>\nstand here?"])
        func aMessageThatNamesTheTagStaysWhole(text: String) {
            let (words, told, _, _) = PromptBand.split(text)
            #expect(words == text && told == nil)
        }

        /// What the chat doesn't show isn't found in it, nor copied out of it.
        @Test(arguments: [("as a link", 1), ("let’s share", 1), ("tree draft", 0)])
        func findLooksThroughTheWordsShown(needle: String, found: Int) {
            #expect(ChatFound.spots([turn], needle).count == found)
        }
    }
}
