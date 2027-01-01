import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon
@testable import DaemonTestKit

// Choosing another mode for an agent that plans. Codex and Grok go on in their plan mode, whatever they are opened
// again with, so they are taken out of it first (`ChatReopening`).

/// A chat with an agent that has a plan mode as those two have it: /plan enters it, and ⇧⇥ leaves it, half a second
/// late. Its screen says the mode, and so does its conversation's file once something was said. Opened again, it goes
/// on in the mode that says. The cursor is in its field, and the file's name says when it began, as theirs do. It notes
/// how it is started, each ⇧⇥, and each message with the mode it came in. ⇧⇥ does nothing in a `stuck` one.
private struct Planner {
    static let conversation = "0d6fd9b5-2f0c-4a53-9f05-3c1f0b8f5c12"
    let d: Daemon, c: RPCClient, id: String
    private let notes: String

    init(_ agent: String = "codex", stuck: Bool = false) async throws {
        let command = tmp().appendingPathComponent(agent).path, chats = tmp(), notes = command + ".notes"
        let now = Date().formatted(
            Date.ISO8601FormatStyle(timeZone: .current).year().month().day().dateSeparator(.dash)
                .time(includingFractionalSeconds: false).timeSeparator(.colon)
        ).replacingOccurrences(of: ":", with: "-")
        let file = chats.appendingPathComponent("rollout-\(now)-\(Self.conversation).jsonl").path
        let script = #"""
            #!/bin/zsh -f
            stty raw -echo
            zmodload zsh/datetime; export TZ=UTC
            e=$'\e' line='' words='' said=''
            note() { print -r -- $1 >> '\#(notes)' }
            enter() { mode=$1; [[ $mode == plan ]] && effort=medium || effort=high }
            says() {
              strftime -s now %Y-%m-%dT%H:%M:%S.000Z $EPOCHSECONDS
              print -r -- "{\"timestamp\":\"$now\",\"type\":\"$1\",\"payload\":{$2}}" >&3
            }
            runs() { print -r -- "\"model\":\"m\",\"$1\":\"$effort\",\"collaboration_mode\":{\"mode\":\"$mode\"}" }
            changed() {
              enter $1
              [[ -z $said ]] && return
              says event_msg "\"type\":\"thread_settings_applied\",\"thread_settings\":{$(runs reasoning_effort)}"
            }
            draw() {
              if [[ \#(agent) == codex ]]; then
                foot="  GPT-6 Luna $effort · /p\r\n  ← for agents"
                [[ $mode == plan ]] && foot+='   Plan mode (⇧tab to cycle)'
              else
                foot="  ╰─── Grok 4.7${${mode:#default}:+ · plan} · auto-review ─╯"
              fi
              print -n -- "${e}[H${e}[J$words\r\n› $line\r\n$foot${e}[2;$((3 + $#line))H"
            }
            note "start $*"
            enter default
            if [[ "$*" == *resume* ]]; then
              said=1; exec 3>>'\#(file)'
              enter $(grep -o '"mode":"[a-z]*' '\#(file)' | tail -1 | cut -d'"' -f4)
            fi
            draw
            while read -k1 k; do
              if [[ $k == $e ]] && read -t 0.05 -k1 next; then k+=$next; read -k1 next; k+=$next; fi
              case $k in
                ${e}'[Z')
                  note '⇧⇥'; sleep 0.5
                  if \#(stuck); then :; elif [[ $mode == plan ]]; then changed default; else changed plan; fi ;;
                $'\r')
                  if [[ $line == /plan ]]; then changed plan
                  elif [[ -n $line ]]; then
                    [[ -z $said ]] && { said=1; exec 3>>'\#(file)'; says session_meta '"id":"\#(Self.conversation)"' }
                    note "$line ($mode)"; words=$line
                    says turn_context "$(runs effort),\"approval_policy\":\"on-request\""
                    text="{\"type\":\"output_text\",\"text\":\"${(l:20000::word :)}\"}"
                    says response_item "\"type\":\"message\",\"role\":\"assistant\",\"content\":[$text]"
                  fi
                  line='' ;;
                *) line+=$k ;;
              esac
              draw
            done
            """#
        try script.write(toFile: command, atomically: true, encoding: .utf8)
        chmod(command, 0o755)
        (d, c, _) = try daemon(agents: [
            AgentManifest(
                id: agent, name: agent, command: command, resumeArgs: ["resume", "--last"], resumeIdFlag: "resume")
        ])
        d.agentUsage.conversations.homes.withLock { $0 = (tmp(), chats) }
        id = try await c.call(SessionCreate(cwd: tmp().path, agent: agent)).id
        self.notes = notes
        let (d, id) = (d, id)
        #expect(try await waitFor(20) { d.sessions.existing(id)?.startedUp == true })
    }

    var session: Session? { d.sessions.existing(id)?.snapshot }
    func noted() throws -> [String] {
        try String(contentsOfFile: notes, encoding: .utf8).split(separator: "\n").map(String.init)
    }
    /// What the chat's model line shows.
    func shown() async throws -> String? {
        let setup = try await c.call(SessionConversation(id: id))?.setup
        return setup.map { "\($0.effort ?? "-") \($0.mode?.rawValue ?? "-")" }
    }
    func send(_ text: String) async throws { _ = try await c.call(SessionSend(id: id, text: text, enter: true)) }
    func turn(_ events: String...) async throws {
        for event in events { _ = try await c.call(SessionHook(id: id, event: event)) }
    }
    /// A chat whose agent planned what it was asked. Its last answer is longer than what a short look at its file reads.
    static func planning(stuck: Bool = false) async throws -> Planner {
        let chat = try await Planner(stuck: stuck)
        try await chat.send("/plan")
        try await chat.send("Fix the uploads")
        #expect(try await waitFor(20) { try chat.noted() == ["start ", "Fix the uploads (plan)"] })
        #expect(try await waitFor(20) { try await chat.shown() == "medium plan" })
        return chat
    }
    /// How it is opened again.
    static func again(_ options: String) -> String { "start \(options) resume \(conversation)" }
}

@Suite struct LeavePlanTests {
    /// The next message comes in the mode that was chosen, which the chat shows. Another choice leaves it planning.
    @Test(.timeLimit(minutes: 1)) func anotherModeEndsThePlanMode() async throws {
        let chat = try await Planner.planning(), c = chat.c, id = chat.id
        defer { chat.d.stop() }
        #expect(try await c.call(SessionTune(id: id, effort: "low")))
        #expect(try await chat.shown() == "low plan")
        #expect(try await c.call(SessionTune(id: id, mode: .auto)))
        #expect(try await chat.shown() == "low auto")
        try await chat.send("go on")
        let low = "-c model_reasoning_effort=low"
        #expect(
            try await waitFor(20) {
                try chat.noted().dropFirst(2)
                    == [Planner.again(low), "⇧⇥", Planner.again(low + " --approve-for-me"), "go on (default)"]
            })
        #expect(chat.session?.chosen == nil)
    }

    /// A plan is answered as it was asked, and its agent's mode changes after that. Two choices press ⇧⇥ once: twice,
    /// it would be back in its plan mode.
    @Test(.timeLimit(minutes: 1)) func aPlanIsAnsweredBeforeItsModeEnds() async throws {
        let chat = try await Planner.planning(), c = chat.c, id = chat.id
        defer { chat.d.stop() }
        try await chat.turn("working")
        async let mode = c.call(SessionTune(id: id, mode: .auto))
        async let effort = c.call(SessionTune(id: id, effort: "low"))
        #expect(
            try await waitFor {
                chat.session.flatMap(AgentTuning.due)?.mode == .auto
                    && chat.session.flatMap(AgentTuning.due)?.effort == "low"
            })
        try await chat.turn("waiting")
        _ = try await c.call(SessionWrite(id: id, text: "yes\r"))
        #expect(try await waitFor { try chat.noted().last == "yes (plan)" })
        try await chat.turn("working", "done")
        let done = try await (mode, effort)
        #expect(done == (true, true))
        #expect(
            try chat.noted().dropFirst(3)
                == ["⇧⇥", Planner.again("-c model_reasoning_effort=low --approve-for-me")])
        #expect(try await chat.shown() == "low auto")
    }

    /// A chat paused in its plan mode comes back in it, so it's opened once more as it wakes, before a message goes in.
    @Test(.timeLimit(minutes: 1)) func aPausedChatWakesOutOfThePlanMode() async throws {
        let chat = try await Planner.planning(), id = chat.id
        defer { chat.d.stop() }
        try await chat.turn("working", "done")
        #expect(try await waitFor { chat.session?.argv.last == Planner.conversation })
        chat.d.sessions.pauseOne(id)
        #expect(try await chat.c.call(SessionTune(id: id, mode: .auto)))
        try await chat.send("go on")
        let again = Planner.again("--approve-for-me")
        #expect(
            try await waitFor(30) { try chat.noted().dropFirst(2) == [again, "⇧⇥", again, "go on (default)"] })
        #expect(chat.session?.chosen == nil)
    }

    /// /plan alone is no message: a new chat it was given in starts over, in the mode chosen.
    @Test(
        .timeLimit(minutes: 1),
        arguments: [("codex", "--approve-for-me", "high auto"), ("grok", "--permission-mode auto", "- auto")])
    func aNewChatLeavesItToo(agent: String, options: String, shows: String) async throws {
        let chat = try await Planner(agent)
        defer { chat.d.stop() }
        try await chat.send("/plan")
        #expect(try await waitFor(20) { try await chat.shown()?.hasSuffix("plan") == true })
        #expect(try await chat.c.call(SessionTune(id: chat.id, mode: .auto)))
        #expect(try chat.noted() == ["start ", "⇧⇥", "start \(options)"])
        #expect(try await chat.shown() == shows)
    }

    /// One that ⇧⇥ does nothing in, and one with words in its terminal, stay as they are, and the chat says why.
    @Test(.timeLimit(minutes: 1), arguments: [true, false])
    func anAgentThatStaysInItSaysSo(typed: Bool) async throws {
        let chat = try await Planner.planning(stuck: !typed)
        defer { chat.d.stop() }
        if typed { chat.d.sessions.existing(chat.id)?.userInput(Data("half a line".utf8)) }
        let refused = await #expect(throws: RPCError.self) {
            try await chat.c.call(SessionTune(id: chat.id, mode: .auto))
        }
        #expect(refused?.isHalfTyped == typed)
        #expect(refused?.message.contains("stays in its plan mode") == !typed)
        #expect(try chat.noted().dropFirst(2) == (typed ? [] : ["⇧⇥"]))
        #expect(try await chat.shown() == "medium plan")
        #expect(chat.session?.chosen == nil)
    }

    /// The words of its line in a chat don't make an agent one that plans: ⇧⇥ would.
    @Test(.timeLimit(minutes: 1)) func wordsOfThePlanModeAreNone() async throws {
        let chat = try await Planner(), words = "What is Plan mode (⇧tab to cycle)?"
        defer { chat.d.stop() }
        try await chat.send(words)
        #expect(try await waitFor(20) { try chat.noted().last == words + " (default)" })
        #expect(try await chat.c.call(SessionTune(id: chat.id, mode: .auto)))
        #expect(try chat.noted().last == Planner.again("--approve-for-me"))
        #expect(try chat.noted().count == 3)
    }
}
