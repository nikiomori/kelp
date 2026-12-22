import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import AgentData
@testable import Daemon

// Changing a chat's model, effort and mode on Claude Code's own screens (`LiveSession.tune`).

/// Claude Code's prompt, its /model and /effort screens and its line of modes, as 2.1.355 draws them: a key redraws
/// only what it changed. `KEEPS` stands for a version whose screens only save a choice for every new chat.
private let standIn = #"""
    stty raw -echo
    models=(Default Opus Fable Sonnet Haiku); efforts=(low medium high xhigh max)
    modes=('⏸ manual mode' '⏵⏵ accept edits' '⏸ plan mode' '⏵⏵ auto mode')
    e=$'\e'; at=1; ef=2; mo=1; screen=prompt; line=''; size=$(stty size)
    keys='s to use this session only · enter to save · esc to cancel'; [[ -n $KEEPS ]] && keys='enter to save'
    foot() { print -n "\r\n${e}[38;5;1m${modes[mo]} on${e}[m (shift+tab to cycle)" }
    print -n "▐▛███▛█   Claude Code${e}[2Cv2.1.355\r\n▝▜██████▀${e}[2COpus 5.6 with medium effort · Claude Max\r\n"; foot
    repaint() {   # a new size: the whole screen again
      [[ $screen == model && $(stty size) != $size ]] || return
      size=$(stty size)
      print -n "\r\n  Select model\r\n"
      for i in 1 2 3 4 5; do [[ $i == $at ]] && print -n "  ❯" || print -n "   "; print -n " $i. ${models[i]}   words\r\n"; done
    }
    while :; do
      read -t 0.05 -k1 k || { repaint; continue }
      if [[ $k == $e ]]; then
        read -t 0.05 -k2 rest && k+=$rest || { screen=prompt; continue }   # Esc on its own closes a screen
        case $screen$k in
          prompt$e'[Z') mo=$((mo % 4 + 1)); foot ;;
          model$e'[B') print -n "${e}[31H   \r${e}[B  "; at=$((at % 5 + 1)); print -n "❯${e}[3G" ;;   # the names stay as they are
          effort$e'[D') ((ef > 1)) && ef=$((ef - 1)) ;;
          effort$e'[C') ((ef < 5)) && ef=$((ef + 1)) ;;
        esac
      elif [[ $k == s && $screen == model ]]; then
        screen=prompt; print -n "\r\n  ⎿  Set model to ${models[at]} for this session only with high effort"
      elif [[ $k == s && $screen == effort ]]; then
        screen=prompt; print -n "\r\n  ⎿  Set effort level to ${efforts[ef]} (this session only): words"
      elif [[ $k == $'\r' && $screen != prompt ]]; then print -n "\r\nSAVED FOR ALL"; screen=prompt
      elif [[ $k == $'\r' ]]; then
        case $line in
          '') print -n "\r\nNOTHING TYPED" ;;
          /model) screen=model; at=1; print -n "\r\n  Select model\r\n  ❯ 1. Default (recommended) ✔  Use the default\r\n"
            for i in 2 3 4 5; do print -n "    $i. ${models[i]#$HOLE}   words\r\n"; done
            print -n "  ◐ Medium effort (default) ←/→ to adjust\r\n  ↑/↓ to navigate · $keys${e}[31;3H" ;;
          /effort) screen=effort
            print -n "\r\n  Effort\r\n  Faster     Smarter\r\n  ───▲────  Ultracode  off\r\n  low  medium  high  xhigh  max  tab to toggle\r\n  $keys" ;;
        esac
        line=''
      else line+=$k; print -n -- $k; fi
    done
    """#

private func claude(_ env: [String: String] = [:]) async throws -> LiveSession {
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
    ls.state.withLock { $0.startedUp = true }
    return ls
}

private func shown(_ ls: LiveSession) -> String { ls.state.withLock { $0.screen(64 << 10) } }

@Suite struct SessionTuneTests {
    @Test(.timeLimit(minutes: 1)) func whatAChatRunsWithIsReadOffItsFirstLines() async throws {
        let ls = try await claude()
        defer { _ = ls.discard() }
        #expect(ls.setupOnScreen(start: true) == ChatSetup(model: "Opus 5.6", effort: "medium", mode: .manual))
    }

    /// Each change reaches the wanted row, value or mode, for this chat only: Return would save it for every new one.
    @Test(
        .timeLimit(minutes: 1),
        arguments: [
            (SessionTune(id: "", model: "sonnet"), "Set model to Sonnet for this session only"),
            (SessionTune(id: "", model: "opus"), "Set model to Opus for this session only"),
            (SessionTune(id: "", effort: "xhigh"), "Set effort level to xhigh (this session only)"),
            (SessionTune(id: "", effort: "low"), "Set effort level to low (this session only)"),
            (SessionTune(id: "", mode: .auto), "auto mode on"),
            (SessionTune(id: "", mode: .manual), "manual mode on")   // round, back to where it was
        ])
    func aChangeIsMadeForThisChatOnly(change: SessionTune, says: String) async throws {
        let ls = try await claude()
        defer { _ = ls.discard() }
        #expect(try await ls.tune(change))
        #expect(shown(ls).contains(says), "\(shown(ls))")
        #expect(!shown(ls).contains("SAVED"))
        if let mode = change.mode { #expect(ls.setupOnScreen(start: false).mode == mode) }
        #expect(ls.state.withLock { !$0.tuning })
    }

    /// A name printed with a hole, because a letter of it was on screen already, is read off the repainted screen.
    @Test(.timeLimit(minutes: 1)) func aRowPrintedInPartIsStillFound() async throws {
        let ls = try await claude(["HOLE": "S"])
        defer { _ = ls.discard() }
        #expect(try await ls.tune(SessionTune(id: "", model: "sonnet")))
        #expect(shown(ls).contains("Set model to Sonnet for this session only"), "\(shown(ls))")
    }

    @Test(arguments: [
        ("❯ 1. Default ✔ Use\r 2. Opus Opus 5.6 · For\r 3. Haiku", "haiku", 2),
        ("1. Default\r 2. Opus Opus 5.6\r ❯ 3. Haiku", "opus", 2),   // round
        ("❯ 1. Default\r 2. pus\r 3. Haiku", "haiku", 2),   // a hole above doesn't move it
        ("❯ 1. Default\r 2. pus\r 3. Haiku", "opus", nil), ("❯ 1. Default\r 2. Opus (1M context)", "opus", nil),
        ("1. Default\r 2. Opus", "opus", nil)   // no cursor to count from
    ])
    func theWayToAModelIsCounted(rows: String, model: String, steps: Int?) {
        #expect(ClaudeScreens.steps(to: model, "Select model\r " + rows) == steps)
    }

    /// A model or mode the chat doesn't have, and a version that can't keep a choice to one chat, change nothing.
    @Test(
        .timeLimit(minutes: 1),
        arguments: [
            (SessionTune(id: "", model: "gpt"), [:]), (SessionTune(id: "", mode: .bypassPermissions), [:]),
            (SessionTune(id: "", model: "opus"), ["KEEPS": "1"]), (SessionTune(id: "", effort: "low"), ["KEEPS": "1"])
        ])
    func whatCantBeChangedIsSaid(change: SessionTune, env: [String: String]) async throws {
        let ls = try await claude(env)
        defer { _ = ls.discard() }
        #expect(try await !ls.tune(change))
        #expect(!shown(ls).contains("Set ") && !shown(ls).contains("SAVED"), "\(shown(ls))")
        // The screen it opened is closed: a Return there now would save a choice for every new chat.
        ls.write(Data("\r".utf8))
        #expect(try await waitFor(5) { shown(ls).contains("NOTHING TYPED") })
        #expect(!shown(ls).contains("SAVED"))
    }

    @Test(.timeLimit(minutes: 1)) func aBusyChatIsLeftAlone() async throws {
        let ls = try await claude()
        defer { _ = ls.discard() }
        ls.state.withLock { $0.record.status = .working }
        let before = shown(ls)
        await #expect(throws: RPCError.self) { try await ls.tune(SessionTune(id: "", model: "opus")) }
        #expect(shown(ls) == before)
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
        let pi = try await c.call(SessionCreate(cwd: folder.path, agent: "pi"))
        #expect(try await c.call(SessionOffers(id: pi.id)) == .init())
        #expect(try await !c.call(SessionTune(id: pi.id, model: "opus")))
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
}
