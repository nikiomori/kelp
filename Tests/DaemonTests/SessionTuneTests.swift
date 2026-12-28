import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import AgentData
@testable import Daemon

// Changing a chat's model, effort and mode with Claude Code's own keys (`LiveSession.tune`).

/// Claude Code's prompt with its line of modes, and the model screen ⌥P opens over it, as 2.1.358 draws and answers
/// them. `ASKS` opens a permission in their place after that many keys, `AGAIN` the question a switch may bring, and
/// `SMALL` has no room for the effort's line.
private let standIn = #"""
    stty raw -echo
    names=(Default Opus Fable Sonnet Haiku 'Sonnet 4.6'); said=(Default opus fable sonnet haiku claude-sonnet-4-6)
    ids=(claude-opus-5-6 claude-opus-5-6 claude-fable-5-2 claude-sonnet-5-6 claude-haiku-5-5)
    efforts=(Low Medium High xHigh Max); modes=('⏸ manual mode' '⏵⏵ accept edits' '⏸ plan mode' '⏵⏵ auto mode')
    e=$'\e'; at=${ON:-1}; now=$at; ef=2; mo=1; keys=0; screen=prompt; line=''; notes=''; rule=────────────────────
    draw() {
      out="${e}[H${e}[J▐▛███▛█   Claude Code v2.1.358\r\n▝▜██████▀  Opus 5.6 with medium effort · Claude Max\r\n$notes$rule\r\n"
      case $screen in
        prompt) out+="❯ $line\r\n$rule\r\n  ${modes[mo]} on (shift+tab to cycle)" ;;
        models) out+="  Select model\r\n  Your pick is the default for new sessions.\r\n"
          for i in {1..6}; do
            [[ $i == $at ]] && out+='  ❯ ' || out+='    '
            out+="$i. ${names[i]}"; [[ $i == $now ]] && out+=' ✔'; out+="    words\r\n"
          done
          [[ -z $SMALL ]] && out+="  ◐ ${efforts[ef]} effort ←/→ to adjust\r\n"
          out+='  ↑/↓ to navigate · s to use this session only · enter to save · esc to cancel' ;;
        again) out+="  Switch model?\r\n  ❯ 1. Yes, switch to ${names[at]}\r\n    2. No, go back" ;;
        asks) out+=' Do you want to create it?\r\n ❯ 1. Yes\r\n   2. Yes, and allow all edits (shift+tab)\r\n   3. No' ;;
      esac
      print -n -- $out
    }
    note() { notes+="$1\r\n"; screen=prompt }
    choose() {
      now=$at; id=${ids[at]:+ (${ids[at]})}
      note "∷ Model set to ${said[at]}$id for this session only, ${efforts[ef]}"
    }
    move() { [[ $((++keys)) == $ASKS ]] && screen=asks }
    draw
    while read -k1 k; do
      if [[ $k == $e ]] && read -t 0.05 -k1 next; then k+=$next; [[ $next == '[' ]] && read -k1 next && k+=$next; fi
      case $screen,$k in
        asks,*) note "ANSWERED ${(q)k}" ;;
        prompt,${e}p) [[ -z $NO_KEY ]] && { screen=models; at=$now } ;;
        prompt,$e'[Z') mo=$((mo % 4 + 1)); move ;;
        prompt,$e) note STOPPED ;;
        prompt,$'\r') note "SENT($line)"; line='' ;;
        prompt,*) line+=$k ;;
        models,$e'[B') at=$((at % 6 + 1)); move ;;
        models,$e'[D') ((ef > 1)) && ef=$((ef - 1)); [[ $at$ef == 64 ]] && ef=3 ;;
        models,$e'[C') ((ef < 5)) && ef=$((ef + 1)); [[ $at$ef == 64 ]] && ef=5 ;;
        models,s) [[ -n $AGAIN ]] && screen=again || choose ;;
        models,$'\r') note 'SAVED FOR ALL' ;;
        again,$'\r') choose ;;
        *,$e) screen=prompt ;;
      esac
      draw
    done
    """#

private func claude(_ env: [String: String] = [:], startedUp: Bool = true) async throws -> LiveSession {
    let file = tmp().appendingPathComponent("claude.zsh")
    try standIn.write(to: file, atomically: true, encoding: .utf8)
    let manifest = AgentManifest(id: Session.claudeAgent, name: "Claude Code", command: "/bin/zsh")
    let ls = try LiveSession(
        record: Session(cwd: file.deletingLastPathComponent().path, command: "claude", agent: Session.claudeAgent),
        manifest: manifest, argv: ["/bin/zsh", "-f", file.path],
        env: ["PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"].merging(env) { $1 }, historyDir: tmp(), cols: 110,
        rows: 40, callbacks: .init())
    ls.start()
    #expect(try await waitFor(15) { ls.setupOnScreen(start: true).mode != nil })
    ls.state.withLock { $0.startedUp = startedUp }
    return ls
}

private func shown(_ ls: LiveSession) throws -> String {
    try Screen.text(of: ls.state.withLock { $0.drawn }, cols: 110, rows: 40)
}

@Suite struct SessionTuneTests {
    /// Each change reaches the wanted row, effort or mode, for this chat only: Return would save it for every new one.
    /// It works as the agent does, and leaves what is typed there.
    @Test(
        .timeLimit(minutes: 1),
        arguments: [
            (SessionTune(id: "", model: "sonnet"), [:], "sonnet (claude-sonnet-5-6)", "Medium"),
            (SessionTune(id: "", model: "sonnet"), ["AGAIN": "1"], "sonnet (claude-sonnet-5-6)", "Medium"),
            (SessionTune(id: "", effort: "max"), [:], "Default (claude-opus-5-6)", "Max"),
            (SessionTune(id: "", effort: "low"), ["ON": "6"], "claude-sonnet-4-6", "Low"),
            (SessionTune(id: "", model: "opus", effort: "xhigh"), ["ON": "5"], "opus (claude-opus-5-6)", "xHigh")
        ])
    func aChoiceIsMadeForThisChatOnly(change: SessionTune, env: [String: String], says: String, effort: String)
        async throws
    {
        let ls = try await claude(env)
        defer { _ = ls.discard() }
        ls.write(Data("half a line".utf8))
        ls.state.withLock { $0.kept.typing = "half a line" }
        ls.hook(.working)
        #expect(try await ls.tune(change))
        let screen = try shown(ls)
        #expect(screen.contains("Model set to \(says) for this session only, \(effort)\n"), "\(screen)")
        #expect(screen.contains("❯ half a line\n") && !screen.contains("SAVED"))
        let chosen = ls.snapshot.chosen, model = says.split { "( )".contains($0) }.last.map(String.init)
        #expect(chosen?.model == model && chosen?.effort == effort.lowercased())
        #expect(ls.state.withLock { !$0.tuning })
    }

    @Test(.timeLimit(minutes: 1)) func aModeIsReachedRoundTheOthers() async throws {
        let ls = try await claude()
        defer { _ = ls.discard() }
        ls.hook(.working)
        for mode in [ChatSetup.Mode.auto, .acceptEdits, .acceptEdits] {
            #expect(try await ls.tune(SessionTune(id: "", mode: mode)))
            #expect(ls.setupOnScreen(start: false).mode == mode)
        }
    }

    /// What isn't there to choose, a window with no room to read it, and an agent that doesn't know the key change
    /// nothing, and leave no screen open: a Return there would save a choice for every new chat.
    @Test(
        .timeLimit(minutes: 1),
        arguments: [
            (SessionTune(id: "", model: "gpt"), [:]), (SessionTune(id: "", mode: .bypassPermissions), [:]),
            (SessionTune(id: "", effort: "xhigh"), ["ON": "6"]), (SessionTune(id: "", effort: "max"), ["SMALL": "1"]),
            (SessionTune(id: "", model: "opus"), ["NO_KEY": "1"])
        ])
    func whatCantBeChangedIsSaid(change: SessionTune, env: [String: String]) async throws {
        let ls = try await claude(env)
        defer { _ = ls.discard() }
        #expect(try await !ls.tune(change))
        ls.write(Data("\r".utf8))
        #expect(try await waitFor(5) { try shown(ls).contains("SENT()") })
        let screen = try shown(ls)
        #expect(!screen.contains("SAVED") && !screen.contains("Model set"), "\(screen)")
        #expect(ls.snapshot.chosen == nil)
    }

    /// A permission that comes up under the keys is left for the user: the next one would answer it.
    @Test(
        .timeLimit(minutes: 1),
        arguments: [SessionTune(id: "", model: "haiku"), SessionTune(id: "", mode: .auto)])
    func whatTheAgentAsksIsntAnswered(change: SessionTune) async throws {
        let ls = try await claude(["ASKS": "2"])
        defer { _ = ls.discard() }
        #expect(try await !ls.tune(change))
        let screen = try shown(ls)
        #expect(screen.contains("Do you want to create it?") && !screen.contains("ANSWERED"), "\(screen)")
    }

    /// A change asked for while the agent starts goes in once it's up, and Stop then stops the turn: its key would
    /// only close the model screen.
    @Test(.timeLimit(minutes: 1)) func aChangeWaitsForThePromptAndStopForTheChange() async throws {
        let ls = try await claude(startedUp: false)
        defer { _ = ls.discard() }
        async let changed = ls.tune(SessionTune(id: "", model: "haiku"))
        ls.write(Data("typed first".utf8))
        try await waitFor(5) { try shown(ls).contains("❯ typed first\n") }
        ls.state.withLock { $0.startedUp = true }
        ls.hook(.working)
        try await waitFor(5) { try shown(ls).contains("Select model") }
        #expect(ls.asksSomething && !ls.asksTheUser)   // its screen is a menu, and not one for the user
        _ = try await ls.stop()
        #expect(try await changed)
        try await waitFor(5) { try shown(ls).contains("STOPPED") }
        #expect(ls.snapshot.chosen?.model == "claude-haiku-5-5")
    }

    /// What a chat runs with is read off its first lines.
    @Test(.timeLimit(minutes: 1)) func aNewChatsSetupIsRead() async throws {
        let ls = try await claude()
        defer { _ = ls.discard() }
        #expect(ls.setupOnScreen(start: true) == ChatSetup(model: "Opus 5.6", effort: "medium", mode: .manual))
    }

    /// A choice shows until an answer asked for after it says what it ran with, and the chat comes back with it. A new
    /// chat says what it runs with before it has a file.
    @Test(.timeLimit(minutes: 1)) func aChoiceShowsTillAnAnswerRanWithIt() async throws {
        let folder = tmp().resolvingSymlinksInPath(), script = folder.appendingPathComponent("claude.zsh")
        try standIn.write(to: script, atomically: true, encoding: .utf8)
        let (d, c, _) = try daemon(agents: [
            AgentManifest(id: "claude", name: "Claude", command: "/bin/zsh", args: ["-f", script.path])
        ])
        defer { d.stop() }
        let id = try await c.call(SessionCreate(cwd: folder.path, agent: "claude")).id
        func runs() async throws -> [String?] {
            let setup = try await c.call(SessionConversation(id: id))?.setup
            return [setup?.model, setup?.effort]
        }
        #expect(try await waitFor(20) { d.sessions.existing(id)?.startedUp == true })
        #expect(try await runs() == ["Opus 5.6", "medium"])

        let name = UUID().uuidString.lowercased()
        let root = d.sessions.setup.claudeProjects(try #require(try d.store.session(id)))
        let file = ClaudeHistory.folder(cwd: folder.path, root: root).appendingPathComponent(name + ".jsonl")
        try Paths.ensure(file.deletingLastPathComponent())
        var lines = ""
        func answer(_ model: String, _ effort: String, asked: Date) throws {
            let at = asked.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
            lines += """
                {"type":"user","timestamp":"\(at)","cwd":"\(folder.path)","message":{"content":"Go on"}}
                {"type":"assistant","effort":"\(effort)","message":{"model":"\(model)","content":"Done"}}

                """
            try Data(lines.utf8).write(to: file)
        }
        try answer("claude-opus-5-6", "medium", asked: Date(timeIntervalSinceNow: -60))
        _ = try await c.call(SessionHook(id: id, event: "done", transcript: file.path))
        #expect(try await runs() == ["claude-opus-5-6", "medium"])
        #expect(try await c.call(SessionTune(id: id, model: "sonnet", effort: "high")))
        #expect(try await runs() == ["claude-sonnet-5-6", "high"])
        try answer("claude-opus-5-6", "medium", asked: Date(timeIntervalSinceNow: -30))   // it was on its way
        #expect(try await runs() == ["claude-sonnet-5-6", "high"])

        let claude = try #require(AgentManifest.presets.first { $0.id == "claude" })
        #expect(try await waitFor(5) { try d.store.session(id)?.chosen != nil })
        var saved = try #require(try d.store.session(id))
        saved.argv = ["claude", "--session-id", name]
        #expect(
            d.sessions.setup.resumeArgv(saved, claude)
                == ["claude", "--resume", name, "--model", "claude-sonnet-5-6", "--effort", "high"])
        try answer("claude-haiku-5-5", "low", asked: Date(timeIntervalSinceNow: 1))
        #expect(try await runs() == ["claude-haiku-5-5", "low"])
        #expect(
            d.sessions.setup.resumeArgv(saved, claude) == ["claude", "--resume", name, "--effort", "low"])
    }

    /// Claude Code is asked in the chat's own folder, and only about a chat of its own.
    @Test func aChatsClaudeIsAskedInItsFolder() async throws {
        let command = tmp().appendingPathComponent("claude").path, folder = tmp().resolvingSymlinksInPath()
        let script = """
            #!/bin/sh
            case "$*" in *stream-json*) ;; *) exec sleep 60 ;; esac
            printf '{"response":{"response":{"commands":[{"name":"%s"}],"models":[]}}}\\n' "${PWD##*/}"
            """
        try script.write(toFile: command, atomically: true, encoding: .utf8)
        chmod(command, 0o755)
        let claude = AgentManifest(id: "claude", name: "Claude", command: command)
        let other = AgentManifest(id: "pi", name: "Pi", command: command)
        let (d, c, _) = try daemon(agents: [claude, other])
        defer { d.stop() }
        let chat = try await c.call(SessionCreate(cwd: folder.path, agent: "claude"))
        let offers = try await c.call(SessionOffers(id: chat.id))
        #expect(offers.commands == [.init(name: folder.lastPathComponent, about: "", skill: true)])
        _ = d.sessions.pause(try #require(d.sessions.live[chat.id]), [claude, other])   // opening one asks first
        #expect(try await c.call(SessionOffers(id: chat.id)) == offers)
        let pi = try await c.call(SessionCreate(cwd: folder.path, agent: "pi"))
        #expect(try await c.call(SessionOffers(id: pi.id)).commands.isEmpty)
        await #expect(throws: RPCError.self) { try await c.call(SessionTune(id: pi.id, model: "opus")) }
    }

    @Test func whatClaudeCodeOffersIsRead() {
        let answer = """
            {"type":"system"}
            {"type":"control_response","response":{"request_id":"models","response":{"commands":[
            {"name":"compact","builtin":true,"description":"Free up context\\nmore"},{"name":"ship","source":"project"},{"name":"__hidden","description":""}],"models":[
            {"value":"default","displayName":"Default"},
            {"value":"opus","displayName":"Opus 5.6","supportedEffortLevels":["low","high"],"supportsAutoMode":true},
            {"value":"opus[1m]","displayName":"Opus (1M context)"},
            {"value":"claude-opus-5-5","displayName":"Opus 5.5","overflow":true}]}}}
            """.replacingOccurrences(of: ",\n", with: ",").replacingOccurrences(of: "[\n", with: "[")
        let offers = SessionOffers.claude(Data(answer.utf8))
        #expect(offers.models == [.init(id: "opus", name: "Opus 5.6", efforts: ["low", "high"])])
        #expect(offers.modes == [.manual, .acceptEdits, .plan, .auto])
        #expect(
            offers.commands == [
                .init(name: "compact", about: "Free up context"), .init(name: "ship", about: "", skill: true)
            ])
        #expect(SessionOffers.claude(Data("not json".utf8)) == .init())
    }

    @Test(arguments: [
        ("⏵⏵ accept edits on (shift+tab", ChatSetup.Mode.acceptEdits), ("⏸ plan mode on", .plan),
        ("⏸ manual mode on\n⏵⏵ auto mode on", .auto), ("⏵⏵ bypass permissions on", .bypassPermissions),
        ("turn auto mode on first", nil)   // words of the chat's, not the line under the prompt
    ])
    func aModeIsReadFromTheLineUnderThePrompt(screen: String, mode: ChatSetup.Mode?) {
        #expect(ClaudeScreens.mode(screen) == mode)
    }

    /// An agent that takes its choices only as it starts is opened again in its own conversation, under the same id, and
    /// comes back as it was when it won't start with one. A message sent meanwhile reaches the new one.
    @Test(.timeLimit(minutes: 2)) func aChatIsOpenedAgainWithTheChange() async throws {
        let command = tmp().appendingPathComponent("qwen").path, starts = command + ".starts"
        let script = """
            #!/bin/sh
            echo "start $*" >> '\(starts)'
            case "$*" in *broken*) echo 'no such model'; exit 1 ;; esac
            echo ready   # its first screen
            while read -r line; do echo "$line" >> '\(starts)'; done
            """
        try script.write(toFile: command, atomically: true, encoding: .utf8)
        chmod(command, 0o755)
        let (d, c, _) = try daemon(agents: [
            AgentManifest(
                id: "qwen", name: "Qwen", command: command, modelFlag: "--model", resumeArgs: ["--continue"])
        ])
        defer { d.stop() }
        func started() throws -> [String] {
            try String(contentsOfFile: starts, encoding: .utf8).split(separator: "\n").map(String.init)
        }
        let id = try await c.call(SessionCreate(cwd: tmp().path, agent: "qwen")).id
        #expect(try await waitFor(20) { d.sessions.existing(id)?.startedUp == true })
        // Nothing says yet which conversation it is in, and the newest in the folder may be another chat's.
        await #expect(throws: RPCError.self) { try await c.call(SessionTune(id: id, model: "a")) }
        let chat = "/chats/0d6fd9b5-2f0c-4a53-9f05-3c1f0b8f5c11.jsonl", name = "0d6fd9b5-2f0c-4a53-9f05-3c1f0b8f5c11"
        for event in ["working", "done"] {
            _ = try await c.call(SessionHook(id: id, event: event, transcript: chat))
        }
        let pid = d.sessions.existing(id)?.snapshot.pid

        async let changed = c.call(SessionTune(id: id, model: "a"))
        #expect(try await waitFor(20) { d.sessions.existing(id).map { $0.snapshot.pid != pid } == true })
        _ = try await c.call(SessionSend(id: id, text: "go on", enter: true))
        #expect(try await changed)
        #expect(try await waitFor(20) { try started() == ["start ", "start --model a --resume \(name)", "go on"] })
        #expect(d.sessions.existing(id)?.transcriptPath == chat)

        _ = try await c.call(SessionHook(id: id, event: "done", transcript: chat))
        #expect(try await !c.call(SessionTune(id: id, model: "broken")))
        #expect(try await waitFor(20) { d.sessions.existing(id)?.startedUp == true })
        #expect(
            try started().suffix(2) == ["broken", "a"].map { "start --model \($0) --resume \(name)" })
        #expect(try d.store.session(id)?.status != .exited)

        // A working agent is left alone.
        _ = try await c.call(SessionHook(id: id, event: "working", transcript: chat))
        await #expect(throws: RPCError.self) { try await c.call(SessionTune(id: id, model: "b")) }
        #expect(try started().count == 5)
    }

    /// One that asks something as it starts again says so, though the chat has words, till it's answered.
    @Test(.timeLimit(minutes: 1)) func aReopenedChatSaysItsAgentAsksFirst() async throws {
        let folder = tmp(), command = folder.appendingPathComponent("qwen").path
        let script = """
            #!/bin/sh
            case "$*" in *asks*) echo 'Do you trust this folder?' ;; *) echo ready ;; esac
            read -r line; clear; exec sleep 60
            """
        try script.write(toFile: command, atomically: true, encoding: .utf8)
        chmod(command, 0o755)
        let chat = folder.appendingPathComponent("projects/-p/chats/0d6fd9b5-2f0c-4a53-9f05-3c1f0b8f5c11.jsonl")
        try Paths.ensure(chat.deletingLastPathComponent())
        let line = #"{"type":"user","timestamp":"2026-12-24T15:42:16.711Z","message":{"parts":[{"text":"Fix it"}]}}"#
        try Data((line + "\n").utf8).write(to: chat)
        let (d, c, _) = try daemon(agents: [
            AgentManifest(id: "qwen", name: "Qwen", command: command, modelFlag: "--model")
        ])
        defer { d.stop() }
        let id = try await c.call(SessionCreate(cwd: folder.path, agent: "qwen")).id
        #expect(try await waitFor(20) { d.sessions.existing(id)?.startedUp == true })
        for event in ["working", "done"] {
            _ = try await c.call(SessionHook(id: id, event: event, transcript: chat.path))
        }
        #expect(try await c.call(SessionTune(id: id, model: "asks")))
        #expect(try await c.call(SessionConversation(id: id))?.asksFirst == true)
        _ = try await c.call(SessionWrite(id: id, base64: Data("\r".utf8).base64EncodedString()))
        #expect(
            try await waitFor(10) {
                let read = try await c.call(SessionConversation(id: id))
                return read?.asksFirst == nil && read?.turns.map(\.text) == ["Fix it"] && read?.setup?.model == "asks"
            })
    }

    @Test func whatOtherAgentsOfferIsRead() {
        let codex = """
            {"models":[{"slug":"gpt-5","visibility":"hide","upgrade":{"model":"gpt-6"}},
            {"slug":"gpt-6-luna","visibility":"list","supported_reasoning_levels":[{"effort":"low"},{"effort":"high"}]}]}
            """
        #expect(
            AgentsModels.codex(Data(codex.utf8)) == [
                .init(id: "gpt-6-luna", name: "gpt-6-luna", efforts: ["low", "high"])
            ])
        #expect(AgentsModels.newer(than: "gpt-5", Data(codex.utf8)) == "gpt-6")
        #expect(AgentsModels.newer(than: "gpt-6-luna", Data(codex.utf8)) == nil)
        let copilot = """
              `mouse`: whether it takes the mouse
                - "on"
              `model`: AI model to use for Copilot CLI
                - "claude-sonnet-5.5"
                - "gpt-6-luna"
              `modelProviderId`: Provider owning the selected model.
                - "x"
            """
        #expect(AgentsModels.copilot(Data(copilot.utf8)) == ["claude-sonnet-5.5", "gpt-6-luna"])
        #expect(AgentsModels.copilot(Data("no such topic".utf8)) == [])
        let antigravity = """
            ID\tNAME
            gemini-helium-high\tGemini Helium (High)
            gemini-helium-xhigh\tGemini Helium (XHigh)
            gemini-helium-low\tGemini Helium (Low)
            claude-opus\tClaude Opus (Thinking)
            """
        #expect(
            AgentsModels.antigravity(Data(antigravity.utf8)) == [
                .init(id: "gemini-helium", name: "Gemini Helium", efforts: ["low", "high", "xhigh"])
            ])
    }
}
