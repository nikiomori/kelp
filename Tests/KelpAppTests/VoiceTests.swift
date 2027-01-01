import AppKit
import Core
import SwiftUI
import TestSupport
import Testing

@testable import BuiltinAgents
@testable import KelpKit

// Talking with an agent: what is heard in the field, what is read aloud, and how the two take turns. The microphone and
// the voice are stand-ins: nothing here listens or makes a sound.

private typealias Turn = SessionConversation.Turn

/// Steps of one turn, "text in the file | words on the way | still at work", and what is read aloud after each.
@Test(arguments: [
    // A sentence is read once it is whole, and once in all, however it comes to the file.
    (
        [" | Look", " | Looking now. I", " | Looking now. I see it.", "Looking now. I see it. | !"],
        ["", "Looking now.", "", "I see it."]
    ),
    // Words that were never seen on the way.
    (["Fixed it. Tests pass. | !"], ["Fixed it./Tests pass."]),
    // The same words in two messages are read twice.
    (["Done. |  | !"], ["Done."]), (["Done.~Done. | !"], ["Done./Done."]),
    // Code and tables are for the eye.
    (["Run it:\n\n```\nmake dev\n```\n\nThen look. | !"], ["Run it:/Then look."]),
    (["See:\n\n| a | b |\n|---|---|\n| one | two |\n\nFine. | !"], ["See:/Fine."])
])
@MainActor func eachSentenceIsReadOnce(steps: [String], read: [String]) {
    var spoken = SpokenTurn()
    for (step, read) in zip(steps, read) {
        let ends = step.hasSuffix(" | !"), step = ends ? String(step.dropLast(4)) : step
        let parts = ends ? [step] : step.components(separatedBy: " | ")
        let turns =
            parts[0].isEmpty || parts[0] == " "
            ? []
            : parts[0].components(separatedBy: "~").enumerated().map {
                Turn(id: "a\($0)", role: .agent, text: $1)
            }
        let said = parts.dropFirst().filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let new = spoken.new(turns, saying: Array(said), works: !ends).map { String($0.characters) }
        #expect(new.joined(separator: "/") == read, "after \(step)")
    }
}

@Test(arguments: [
    ("See https://www.github.com/a/b/pull/12?x=1 for more.", "See github.com for more."),
    ("It is (http://localhost:3000/a).", "It is (localhost:3000)."), ("No address.", "No address.")
])
func anAddressIsReadAsItsSite(text: String, said: String) {
    #expect(SpokenTurn.words(AttributedString(text)) == said)
}

@Test(
    arguments: [
        (nil, "ru", ["en-US", "ru-US"], "ru-US"), ("en-US", "ru", ["en-US", "ru-US"], "en-US"),
        (nil, "de", ["en-US"], "de"), (nil, nil, ["ru-RU"], "ru-RU"), (nil, "en", ["en-GB"], "en-GB")
    ] as [(String?, String?, [String], String)])
func itListensInTheKeyboardsLanguage(chosen: String?, keyboard: String?, mine: [String], language: String) {
    #expect(VoiceLanguage.pick(chosen: chosen, keyboard: keyboard, mine: mine).identifier(.bcp47) == language)
}

/// Words go where the caret is and change until they are final; ⌘Z takes back whole phrases.
@Test @MainActor func wordsHeardAreTypedWhereTheCaretIs() {
    let prompt = StartPrompt(placeholder: "", accessibilityLabel: "")
    let steps = prompt.undoManager(for: NSTextView())
    prompt.value = "Please: thanks"
    prompt.caret = 7
    for (words, isFinal, text) in [
        ("fix", false, "Please: fix thanks"), ("fix the", false, "Please: fix the thanks"),
        ("Fix the test.", true, "Please: Fix the test. thanks"), ("Then", false, "Please: Fix the test. Then thanks"),
        (" Then push.", true, "Please: Fix the test. Then push. thanks")
    ] {
        prompt.hear(words, isFinal: isFinal)
        #expect(prompt.value == text && !prompt.isHearing)
    }
    steps?.undo()
    while steps?.canUndo == true { steps?.undo() }
    #expect(prompt.value == "Please: thanks")
    prompt.value = "修复"
    prompt.hear("测试", isFinal: true)
    #expect(prompt.value == "修复测试")
}

extension OneAtATime {
    @MainActor @Suite(.serialized) struct Talking {
        private final class Mouth: Speaking {
            var said: [String] = []
            /// While it holds, a text goes on until it is stopped.
            var holds = false
            private var going: CheckedContinuation<Void, Never>?
            func say(_ words: String) async {
                said.append(words)
                if holds { await withCheckedContinuation { going = $0 } }
            }
            func stop() {
                going?.resume()
                going = nil
            }
        }
        private final class Microphone {
            var out: AsyncThrowingStream<Listening.Word, any Error>.Continuation?
            var times = 0
            func open() -> Listening {
                let (words, out) = AsyncThrowingStream<Listening.Word, any Error>.makeStream()
                (self.out, times) = (out, times + 1)
                out.yield(.ready)
                return Listening(words: words) { out.finish() }
            }
        }
        @MainActor private final class Rig {
            let app = BareApp().app, model: ChatModel, field = ChatField.Handle(), window: NSWindow
            let mouth = Mouth(), microphone = Microphone()
            var sent: [String] = []
            var voice: Voice { model.voice }
            var prompt: StartPrompt? { field.prompt }

            init() throws {
                CallWatch.listens = false
                app.sessions = [
                    Session(id: "a", worktreeId: "w", cwd: "/p", command: "claude", agent: "claude", status: .done)
                ]
                model = ChatModel(id: "a", app: app)
                model.show(
                    .init(
                        turns: [Turn(id: "u1", role: .user, text: "Hi"), Turn(id: "a1", role: .agent, text: "Hello.")],
                        more: false, known: true))
                window = NSWindow(
                    contentRect: .init(x: 0, y: 0, width: 500, height: 300), styleMask: .titled, backing: .buffered,
                    defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = NSHostingView(rootView: ChatFoot(model: model, field: field).frame(width: 500))
                window.contentView?.layoutSubtreeIfNeeded()
                _ = try #require(field.prompt?.window)
                voice.mouth = mouth
                voice.open = { [microphone] _ in microphone.open() }
                voice.pause = .milliseconds(50)
                field.prompt?.onReturn = { [weak self] in
                    self?.sent.append($0)
                    self?.field.prompt?.value = ""
                }
            }
            func hear(_ words: String) { microphone.out?.yield(.said(words, isFinal: true)) }
            func turns(_ status: AgentStatus, _ said: String...) {
                app.sessions[0].status = status
                let said = said.enumerated().map { Turn(id: "b\($0)", role: .agent, text: $1) }
                model.show(
                    .init(
                        turns: model.turns.prefix(2) + [Turn(id: "u2", role: .user, text: "Go")] + said, more: false,
                        known: true))
            }
        }

        /// Without replies aloud, the words wait in the field: silence only turns the microphone off. So does typing.
        @Test func dictationOnlyWrites() async throws {
            let rig = try Rig()
            rig.voice.silence = .milliseconds(50)
            rig.voice.toggle(rig.model)
            rig.hear("Fix the test")
            #expect(CallWatch.isOurs)
            #expect(try await waitFor { rig.voice.ear == nil && rig.prompt?.value == "Fix the test" })
            #expect(rig.sent == [] && rig.model.draft.text == "Fix the test" && !CallWatch.isOurs)
            rig.voice.silence = .seconds(30)
            rig.voice.toggle(rig.model)
            #expect(rig.voice.hears(rig.model))
            rig.prompt?.type("!")
            #expect(!rig.voice.hears(rig.model) && rig.prompt?.value == "Fix the test!")
        }

        /// A pause sends, the reply is read, and the microphone is on again. What was there before isn't read.
        @Test func aConversationTakesTurns() async throws {
            let rig = try Rig()
            rig.voice.read(rig.model, true)
            rig.voice.toggle(rig.model)
            rig.hear("Go")
            #expect(try await waitFor { rig.sent == ["Go"] })
            #expect(rig.voice.ear == nil && rig.mouth.said == [])
            rig.turns(.working, "On it. It")
            #expect(try await waitFor { rig.mouth.said == ["On it."] })
            #expect(rig.voice.ear == nil)
            rig.turns(.done, "On it. It works.")
            #expect(try await waitFor { rig.voice.ear == .listening && rig.microphone.times == 2 })
            #expect(rig.mouth.said == ["On it.", "It works."])
        }

        /// Who typed the message reads on or types on: the reply is read and nothing listens.
        @Test func aTypedMessageIsOnlyAnsweredAloud() async throws {
            let rig = try Rig()
            rig.voice.read(rig.model, true)
            rig.prompt?.type("Go")
            rig.field.send()
            rig.turns(.done, "It works.")
            #expect(try await waitFor { rig.mouth.said == ["It works."] && !rig.voice.isSpeaking })
            await mainActorTurns()
            #expect(rig.microphone.times == 0)
        }

        /// What the agent asks is read, but a voice doesn't answer it: it says so in the field and waits for the user.
        @Test(arguments: [nil, ["Yes", "No"]]) func aQuestionIsNotAnsweredByVoice(choices: [String]?) async throws {
            let rig = try Rig()
            rig.voice.read(rig.model, true)
            var session = rig.app.sessions[0]
            (session.status, session.asksWhole, session.choices) = (.waiting, "rm -rf build", choices)
            rig.app.sessions = [session]
            #expect(try await waitFor { rig.mouth.said.count == 1 && !rig.voice.isSpeaking })
            #expect(rig.mouth.said[0].contains("needs your permission") && !rig.mouth.said[0].contains("build"))
            rig.voice.silence = .milliseconds(50)
            rig.voice.toggle(rig.model)
            rig.hear("Yes")
            #expect(try await waitFor { rig.voice.ear == nil && rig.prompt?.value == "Yes" })
            #expect(rig.sent == [])
        }

        /// ⎋ ends the reading, and the rest of it isn't taken up again. The microphone cuts it short too.
        @Test(arguments: [true, false]) func readingCanBeCutShort(byKey: Bool) async throws {
            let rig = try Rig()
            rig.mouth.holds = true
            rig.voice.read(rig.model, true)
            rig.turns(.done, "One. Two. Three.")
            #expect(try await waitFor { rig.voice.isSpeaking && rig.mouth.said == ["One."] })
            if byKey { #expect(rig.voice.quiets(rig.model)) } else { rig.voice.toggle(rig.model) }
            #expect(try await waitFor { !rig.voice.isSpeaking })
            #expect(rig.mouth.said == ["One."] && rig.voice.hears(rig.model) == !byKey)
        }

        /// The microphone isn't on where nobody sees it, and what goes wrong turns it off.
        @Test func itIsOffOnceItsChatIsGone() async throws {
            let rig = try Rig()
            rig.voice.toggle(rig.model)
            rig.voice.left(rig.model)
            #expect(rig.voice.ear == nil && rig.voice.hearing == nil)
            rig.voice.toggle(rig.model)
            rig.microphone.out?.finish(throwing: VoiceTrouble.noMicrophone)
            #expect(try await waitFor { rig.voice.ear == nil })
            rig.voice.read(rig.model, true)
            rig.voice.moves("a", to: nil)   // shown as its terminal
            #expect(rig.voice.aloud == nil)
        }
    }
}
