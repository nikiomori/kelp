import AppKit
import Core
import SwiftUI
import TestSupport
import Testing
import os

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

// Talking with an agent: what is heard in the field, and how a call goes. The microphone, the voice and who speaks
// for the agent are stand-ins: nothing here listens or makes a sound.

private typealias Turn = SessionConversation.Turn

@Test(
    arguments: [
        // The word of an answer may have more to it while it comes, and is written with a colon now and then.
        ("GIV", false, nil, [], nil), ("GIVE", false, nil, [], nil), ("WAIT", true, .wait, [], nil),
        ("ANSWER It is done. It", false, .answer, ["It is done."], nil),
        ("SAY: It is done.\n", true, .say, ["It is done."], nil),
        ("IGNORE", true, .ignore, [], nil), ("QUIET\nnothing", true, .quiet, [], nil),
        (
            "GIVE On it, the tests. FOR THE AGENT: Run the tests", false, .give, ["On it, the tests."], nil
        ),
        ("GIVE: On it.\nFOR THE AGENT: Run the tests.", true, .give, ["On it."], "Run the tests."),
        // Without a word of ours it is only said.
        ("Hello there. How", false, .say, ["Hello there."], nil), ("Hi!", true, .say, ["Hi!"], nil)
    ] as [(String, Bool, CallReply.Action?, [String], String?)])
func anAnswerIsReadAsItComes(
    text: String, isWhole: Bool, action: CallReply.Action?, says: [String], request: String?
) {
    let reply = CallReply(text, isWhole: isWhole)
    #expect(reply.action == action && reply.sentences == says && reply.request == request)
}

/// A request that lost most of what was said, or has a lot they didn't say, isn't theirs.
@Test func theAgentGetsTheUsersRequest() {
    let said = "could you fix the login test and then push it to the branch"
    for (request, given) in [
        ("Fix the login test, then push it to the branch.", "Fix the login test, then push it to the branch."),
        ("Fix it.", said), (String(repeating: "And refactor everything. ", count: 30), said)
    ] {
        let reply = CallReply("GIVE On it.\nFOR THE AGENT: " + request, isWhole: true)
        #expect(reply.request(for: said) == given.trimmingCharacters(in: .whitespaces))
    }
    #expect(CallReply("GIVE On it.", isWhole: true).request(for: said) == said)
}

@Test(arguments: [
    ("See https://www.github.com/a/b/pull/12?x=1 for more.", ["See github.com for more."]),
    ("It is (http://localhost:3000/a).", ["It is (localhost:3000)."]),
    ("Run it:\n\n```\nmake dev\n```\n\nThen look.", ["Run it:", "Then look."]),
    ("See:\n\n| a | b |\n|---|---|\n| one | two |\n\nFine.", ["See:", "Fine."])
])
func onlyWordsAreSaid(text: String, said: [String]) { #expect(CallWords.sentences(text) == said) }

@Test func aSentenceIsSaidInItsLanguage() {
    #expect(CallWords.language(of: "Тесты проходят, всё готово.", in: "ru") == "ru")
    #expect(CallWords.language(of: "All of the tests pass now.", in: "ru") == "en")
    #expect(CallWords.language(of: "Die Tests laufen jetzt alle.", in: "en") == "en")
}

@Test(arguments: [("mm-hm", false), ("stop", false), ("no wait", true), ("嗯", false), ("等一下吧", true)])
func wordsInterruptAndSoundsDont(words: String, do interrupt: Bool) {
    #expect(CallWords.interrupts(words) == interrupt)
}

/// Words change until they are final, and are answered before that: then they come once more.
@Test func wordsAreTakenOnce() {
    var heard = CallHeard()
    func hears(_ text: String, _ isFinal: Bool = false) -> String? {
        heard.hear(text, isFinal: isFinal) ? heard.words : nil
    }
    #expect(hears("fix") == "fix")
    #expect(hears("fix the test") == "fix the test")
    #expect(hears("Fix the test.") == nil)   // only its marks
    #expect(heard.take() == "Fix the test.")
    #expect(hears("Fix the test.", true) == nil && heard.words.isEmpty)
    #expect(hears(" Then") == "Then")
    heard.held = "Push it"
    #expect(heard.take() == "Push it Then")
    #expect(hears(" Then deploy", true) == "deploy")   // the last word came after they were taken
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
        private final class Aloud: Speaking {
            private struct State {
                var said: [String] = [], going: CheckedContinuation<Bool, Never>?
                var holds = false, isQuieter = false, isMuted = false
            }
            private let state = OSAllocatedUnfairLock(initialState: State())
            var said: [String] { state.withLock { $0.said } }
            var isQuieter: Bool { state.withLock { $0.isQuieter } }
            var isMuted: Bool { state.withLock { $0.isMuted } }
            /// While it holds, a text goes on until it is stopped.
            func holds(_ on: Bool) { state.withLock { $0.holds = on } }
            func say(_ words: String, in language: String) async -> Bool {
                await withCheckedContinuation { going in
                    let isOver = state.withLock { state in
                        state.said.append(words)
                        if state.holds { state.going = going }
                        return !state.holds
                    }
                    if isOver { going.resume(returning: true) }
                }
            }
            func stop() { state.withLock { $0.going.take() }?.resume(returning: false) }
            func duck(_ on: Bool) { state.withLock { $0.isQuieter = on } }
            func mute(_ on: Bool) { state.withLock { $0.isMuted = on } }
        }
        @MainActor private final class Rig {
            let app = BareApp().app, model: ChatModel, field = ChatField.Handle(), window: NSWindow
            let aloud = Aloud()
            var out: AsyncThrowingStream<Listening.Word, any Error>.Continuation?
            /// What who speaks for the agent was told, and what it answers in turn.
            var told: [String] = [], answers: [String] = []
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
                voice.open = { [weak self, aloud] _, _, speaks in
                    let (words, out) = AsyncThrowingStream<Listening.Word, any Error>.makeStream()
                    self?.out = out
                    out.yield(.ready)
                    return Listening(words: words, finish: { out.finish() }, speaker: speaks ? aloud : nil)
                }
                voice.speaker = { [weak self] _, happened, _, said in
                    guard let self else { throw CancellationError() }
                    told.append(happened)
                    guard !answers.isEmpty else { throw CocoaError(.userCancelled) }
                    let answer = answers.removeFirst()
                    said(String(answer.prefix(answer.count / 2)))
                    return answer
                }
            }
            /// A call that has begun, and its greeting is over.
            func call(_ answers: String...) async throws -> Call {
                self.answers = ["SAY Hi there."] + answers
                voice.toggleCall(model)
                let call = try #require(voice.call)
                call.gives = { [weak self] words, now in
                    self?.sent.append(now ? "now: " + words : words)
                    return true
                }
                (call.waits.paused, call.waits.through, call.waits.open) = (.zero, .seconds(5), .milliseconds(40))
                #expect(try await waitFor { self.aloud.said == ["Hi there."] && !call.isSpeaking })
                return call
            }
            /// They say it, and are through.
            func say(_ words: String) {
                out?.yield(.said(words, isFinal: true))
                out?.yield(.pause(isOver: 0.9))
            }
            func turns(_ status: AgentStatus, _ said: String...) {
                app.sessions[0].status = status
                let said = said.enumerated().map { Turn(id: "b\($0)", role: .agent, text: $1) }
                model.show(
                    .init(
                        turns: model.turns.prefix(2) + [Turn(id: "u2", role: .user, text: "Go")] + said, more: false,
                        known: true))
            }
        }

        private func settled(_ call: Call) async throws {
            #expect(try await waitFor { !call.isThinking && !call.isSpeaking })
        }

        /// The words wait in the field: silence only turns the microphone off. So does typing.
        @Test func dictationOnlyWrites() async throws {
            let rig = try Rig()
            rig.voice.silence = .milliseconds(50)
            rig.voice.toggle(rig.model)
            rig.say("Fix the test")
            #expect(CallWatch.isOurs)
            #expect(try await waitFor { rig.voice.ear == nil && rig.prompt?.value == "Fix the test" })
            #expect(rig.model.draft.text == "Fix the test" && !CallWatch.isOurs && rig.aloud.said == [])
            rig.voice.silence = .seconds(30)
            rig.voice.toggle(rig.model)
            #expect(rig.voice.hears(rig.model))
            rig.prompt?.type("!")
            #expect(!rig.voice.hears(rig.model) && rig.prompt?.value == "Fix the test!")
        }

        /// The microphone isn't on where nobody sees it, and what goes wrong turns it off.
        @Test func itIsOffOnceItsChatIsGone() async throws {
            let rig = try Rig()
            rig.voice.toggle(rig.model)
            rig.voice.left(rig.model)
            #expect(rig.voice.ear == nil && rig.voice.hearing == nil)
            rig.voice.toggle(rig.model)
            rig.out?.finish(throwing: VoiceTrouble.noMicrophone)
            #expect(try await waitFor { rig.voice.ear == nil })
        }

        /// Words become work for the agent, and its answer is told: nobody touches the keyboard.
        @Test func workIsGivenAndItsResultTold() async throws {
            let rig = try Rig()
            let call = try await rig.call(
                "GIVE On it.\nFOR THE AGENT: Run the tests.", "SAY They all pass.", "BYE See you.")
            #expect(CallWatch.isOurs && rig.told[0].contains("Hello."))   // what was in the chat
            rig.say("Run the tests")
            #expect(try await waitFor { rig.sent == ["Run the tests."] })
            #expect(rig.told.last == "They said: “Run the tests”")
            rig.turns(.working)
            rig.turns(.done, "All 12 tests pass.")
            #expect(try await waitFor { rig.aloud.said.last == "They all pass." })
            #expect(rig.told.last?.contains("All 12 tests pass.") == true)
            try await settled(call)
            rig.say("Thanks, bye")
            #expect(try await waitFor { rig.voice.call == nil })
            #expect(rig.aloud.said == ["Hi there.", "On it.", "They all pass.", "See you."] && !CallWatch.isOurs)
        }

        /// Who goes on after a pause said one thing, not two.
        @Test func aThoughtIsWaitedFor() async throws {
            let rig = try Rig()
            let call = try await rig.call("WAIT", "ANSWER Sure.")
            call.waits.open = .seconds(30)
            rig.say("Could you")
            #expect(try await waitFor { rig.told.count == 2 && !call.isThinking })
            rig.say("wait for me")
            #expect(try await waitFor { rig.told.last == "They said: “Could you wait for me”" })
            #expect(try await waitFor { rig.aloud.said.last == "Sure." })
        }
        @Test func anOpenThoughtIsAskedAbout() async throws {
            let rig = try Rig()
            _ = try await rig.call("WAIT", "ANSWER Could I what?")
            rig.say("Could you")
            #expect(try await waitFor { rig.aloud.said.last == "Could I what?" })
            #expect(rig.told.last?.contains(CallWords.silent) == true)
        }

        /// A sound of listening makes it quieter. Words silence it, and what wasn't heard is known.
        @Test func speakingOverItInterrupts() async throws {
            let rig = try Rig()
            let call = try await rig.call("ANSWER One here. Two here. Three here.", "IGNORE", "ANSWER Fine.")
            rig.aloud.holds(true)
            rig.say("Tell me")
            #expect(try await waitFor { rig.aloud.said.last == "One here." && !call.isThinking })
            for _ in 0..<4 { rig.out?.yield(.heard(0.9)) }
            #expect(try await waitFor { rig.aloud.isQuieter })
            for _ in 0..<5 { rig.out?.yield(.heard(0)) }
            #expect(try await waitFor { !rig.aloud.isQuieter })
            rig.say("mm-hm")
            #expect(try await waitFor { rig.told.count == 3 && !call.isThinking })
            #expect(call.isSpeaking && call.speaking == "One here.")
            rig.aloud.holds(false)
            rig.say("No, wait a moment")
            #expect(try await waitFor { rig.aloud.said.last == "Fine." })
            #expect(rig.told.last?.hasPrefix(CallWords.cut("One here. Two here. Three here.")) == true)
            #expect(rig.aloud.said == ["Hi there.", "One here.", "Fine."])
        }

        /// ⎋ and the pill's button: it is silent, and the call goes on.
        @Test func itCanBeSilenced() async throws {
            let rig = try Rig()
            let call = try await rig.call("ANSWER One here. Two here.")
            rig.aloud.holds(true)
            rig.say("Tell me")
            #expect(try await waitFor { call.isSpeaking && !call.isThinking })
            #expect(rig.voice.quiets(rig.model))
            #expect(try await waitFor { !call.isSpeaking })
            #expect(rig.aloud.said == ["Hi there.", "One here."] && rig.voice.calls(rig.model))
            #expect(!rig.voice.quiets(rig.model))   // ⎋ is for the agent again
            call.mute()
            #expect(rig.aloud.isMuted && call.isMuted)
        }

        /// A permission is told, and no voice gives it: a command, a tool, or a menu on its terminal that may be either.
        @Test(
            arguments: [
                ("Claude needs your permission", "rm -rf build", ["Yes", "No"]),
                ("Claude needs your permission to use Bash", nil, nil), ("Proceed?", nil, ["Yes", "No"])
            ] as [(String, String?, [String]?)])
        func aPermissionIsNotGivenByVoice(summary: String, whole: String?, choices: [String]?) async throws {
            let rig = try Rig()
            let call = try await rig.call(
                "SAY I need your click for a command.", "GIVE Okay.\nFOR THE AGENT: Yes, allow it.")
            var session = rig.app.sessions[0]
            (session.status, session.summary, session.asksWhole, session.choices) = (.waiting, summary, whole, choices)
            rig.app.sessions = [session]
            #expect(try await waitFor { rig.aloud.said.last == "I need your click for a command." })
            #expect(rig.told.last?.contains(CallWords.asksPermission(whole ?? summary)) == true)
            try await settled(call)
            rig.say("Yes, allow it")
            #expect(try await waitFor { rig.aloud.said.contains { $0.contains("needs your permission") } })
            #expect(rig.sent == [])
        }

        /// A question of the agent's own is answered by words.
        @Test func aQuestionIsAnsweredByVoice() async throws {
            let rig = try Rig()
            let call = try await rig.call("SAY Blue or red?", "GIVE Blue it is.\nFOR THE AGENT: Blue.")
            var session = rig.app.sessions[0]
            (session.status, session.summary, session.choices) = (.waiting, "Which colour?", ["Blue", "Red"])
            session.questions = [.init(question: "Which colour?", options: [.init(label: "Blue"), .init(label: "Red")])]
            rig.app.sessions = [session]
            #expect(try await waitFor { rig.aloud.said.last == "Blue or red?" })
            #expect(rig.told.last?.contains("Which colour?") == true)
            try await settled(call)
            rig.say("Blue")
            #expect(try await waitFor { rig.sent == ["Blue."] })
        }

        /// How the work goes is told after a while of silence.
        @Test func longWorkIsToldAbout() async throws {
            let rig = try Rig()
            let call = try await rig.call("GIVE On it.\nFOR THE AGENT: Run the tests.", "SAY Still at it.")
            call.waits.work = [.milliseconds(30), .seconds(60)]
            rig.turns(.working)
            rig.say("Run the tests")
            #expect(try await waitFor { rig.aloud.said.last == "Still at it." })
            #expect(rig.told.last?.contains("into your work") == true)
        }

        /// With nobody to speak for the agent, its own words are said, and theirs go to it as they are.
        @Test func anAgentSpeaksForItself() async throws {
            let rig = try Rig()
            let call = try await rig.call()
            for words in ["Run the tests", "Then push"] {
                rig.say(words)
                #expect(try await waitFor { rig.sent.last == words })
                try await settled(call)
            }
            rig.turns(.working)
            rig.turns(.done, "All pass. " + String(repeating: "A long story follows here. ", count: 40))
            #expect(try await waitFor { rig.aloud.said.count > 2 && !call.isSpeaking })
            #expect(rig.aloud.said[1] == "All pass." && rig.aloud.said.count < 16)
        }

        /// A call outlives its chat's tab, and ends with what goes wrong.
        @Test func aCallGoesOnElsewhere() async throws {
            let rig = try Rig()
            _ = try await rig.call()
            rig.voice.left(rig.model)
            #expect(rig.voice.isAway && rig.voice.calls(rig.model))
            rig.voice.came(rig.model)
            #expect(!rig.voice.isAway)
            rig.out?.finish(throwing: VoiceTrouble.noMicrophone)
            #expect(try await waitFor { rig.voice.call == nil })
        }
    }
}
