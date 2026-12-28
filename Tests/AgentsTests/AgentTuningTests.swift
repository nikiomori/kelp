import Core
import Foundation
import Testing

@testable import Agents

private typealias Change = AgentTuning.Change

// What a chat's agent is started again with to change its model, effort or mode.

@Test(arguments: [
    (
        "codex", "codex --no-daemon -c check_for_update_on_startup=false resume --last", Change(model: "gpt-6-luna"),
        "codex --no-daemon -c check_for_update_on_startup=false --model gpt-6-luna resume ID"
    ),
    (
        "codex", "codex -m a -c model_reasoning_effort=low -c b=c", Change(effort: "high"),
        "codex -m a -c b=c -c model_reasoning_effort=high resume ID"
    ),
    ("codex", "codex -s read-only -a never resume OLD", Change(mode: .auto), "codex --approve-for-me resume ID"),
    (
        "codex", "codex --approve-for-me resume ID", Change(mode: .manual),
        "codex --sandbox workspace-write --ask-for-approval on-request resume ID"
    ),
    ("grok", "grok --session-id ID --model a", Change(model: "b"), "grok --model b --resume ID"),
    (
        "grok", "grok --always-approve --resume ID", Change(mode: .acceptEdits),
        "grok --permission-mode acceptEdits --resume ID"
    ),
    (
        "antigravity", "agy --continue --mode plan", Change(mode: .auto), "agy --mode auto --conversation ID"
    ),
    ("copilot", "copilot --plan --continue", Change(mode: .auto), "copilot --mode autopilot --resume ID"),
    ("pi", "pi --skill /k --session-id OLD", Change(effort: "off"), "pi --skill /k --thinking off --session ID"),
    ("omp", "omp --model=a -c", Change(model: "b/c"), "omp --model b/c --resume ID"),
    ("qwen", "qwen --resume OLD -m a -- fix it", Change(model: "b"), "qwen --model b --resume ID"),
    ("cursor", "cursor-agent resume --model a", Change(model: "b"), "cursor-agent --model b --resume ID")
])
func aChatIsOpenedAgainWithTheChange(
    agent: String, argv: String, change: AgentTuning.Change, becomes: String
) throws {
    let tuning = try #require(AgentTuning(agent: agent)), words = argv.split(separator: " ").map(String.init)
    let again = tuning.argv(words, conversation: "ID", change)
    #expect(again.joined(separator: " ") == becomes)
    // It is known by its argv from then on: what it runs with, and that a wake goes on in that conversation.
    let now = tuning.chosen(in: again)
    #expect(change.model == nil || now.model == change.model)
    #expect(change.effort == nil || now.effort == change.effort)
    #expect(change.mode == nil || now.mode == change.mode)
    let manifest = try #require(AgentManifest.presets.first { $0.id == agent })
    #expect(manifest.resuming(again) == again)
}

/// Claude Code is opened again with the effort its chat has, which it forgets, and with a model it hasn't answered with
/// yet. The one it was started with goes when the chat was changed from it.
@Test(
    arguments: [
        ("--resume ID", ["claude-opus-5-6", "medium"], 5, nil, "--resume ID --effort medium"),
        (
            "--resume ID", ["claude-opus-5-6", "medium"], 5, "high",
            "--resume ID --model claude-sonnet-5-6 --effort high"
        ),
        ("--resume ID", ["claude-haiku-5-5", "low"], 15, "high", "--resume ID --effort low"),   // changed again since
        ("--session-id ID", [nil, nil], nil, "max", "--session-id ID --model claude-sonnet-5-6 --effort max"),
        (
            "--model opus --effort low --resume ID", ["claude-sonnet-5-6", "high"], 15, "high",
            "--resume ID --effort high"
        ),
        ("--model opus --resume ID", ["claude-opus-5-6", nil], 5, nil, "--model opus --resume ID"),
        ("--model claude-opus-5-5 --resume ID", ["Opus 5.6", nil], 5, nil, "--resume ID"),
        ("--model opusplan --resume ID", ["claude-sonnet-5-6", nil], 5, nil, "--model opusplan --resume ID"),
        ("--model opus[1m] --resume ID", ["claude-opus-5-6", "auto"], 5, nil, "--model opus[1m] --resume ID")
    ] as [(String, [String?], Double?, String?, String)])
func claudeCodeIsOpenedAgainAsItRan(
    argv: String, read: [String?], asked: Double?, chosen: String?, becomes: String
) throws {
    let claude = try #require(AgentManifest.presets.first { $0.id == "claude" })
    var setup = ChatSetup(model: read[0], effort: read[1])
    setup.asked = asked.map(Date.init(timeIntervalSince1970:))
    let choice = chosen.map { ChatChoice(model: "claude-sonnet-5-6", effort: $0, at: Date(timeIntervalSince1970: 10)) }
    let again = claude.keeping(setup, chosen: choice, argv.split(separator: " ").map(String.init))
    #expect(again.joined(separator: " ") == becomes)
}

/// Codex asks about a newer model as it starts with an old one, which was just picked: it's told it did.
@Test func codexDoesNotAskAboutAModelJustPicked() {
    var change = Change(model: "a")
    change.newer = "b"
    let once = AgentTuning.codex.argv(["codex"], conversation: "ID", change)
    #expect(once == ["codex", "--model", "a", "-c", #"notice.model_migrations={"a"="b"}"#, "resume", "ID"])
    let then = AgentTuning.codex.argv(once, conversation: "ID", Change(model: "c"))
    #expect(then == ["codex", "--model", "c", "resume", "ID"])
}

/// Every mode in a menu is one its agent can be started in, and none that never asks is offered.
@Test func noMenuOffersAModeThatNeverAsks() {
    for tuning in AgentTuning.allCases {
        #expect(!tuning.modes.contains(.bypassPermissions) && !tuning.modes.contains(.dontAsk))
        for mode in tuning.modes {
            #expect(tuning.chosen(in: tuning.argv(["x"], conversation: "ID", .init(mode: mode))).mode == mode)
        }
    }
}

/// A chat's menus say what its file does, and what it was started with once it was opened again since its last turn.
@Test(arguments: [
    ("codex", "codex --model b resume ID", false, ChatSetup(model: "a", effort: "low", mode: .manual)),
    ("codex", "codex --model b resume ID", true, ChatSetup(model: "b", effort: "low", mode: .manual)),
    ("codex", "codex --approve-for-me resume ID", true, ChatSetup(model: "a", effort: "low", mode: .auto)),
    ("grok", "grok --resume ID", false, ChatSetup(model: "a", effort: "low", mode: .manual)),
    ("grok", "grok --permission-mode auto --resume ID", false, ChatSetup(model: "a", effort: "low", mode: .auto)),
    ("antigravity", "agy", true, ChatSetup(model: "a", effort: "low", mode: .auto)),
    ("qwen", "qwen", true, ChatSetup(model: "a", effort: "low"))
])
func whatAChatRunsWithIsKnown(agent: String, argv: String, startedSince: Bool, shows: ChatSetup) throws {
    let tuning = try #require(AgentTuning(agent: agent))
    let read = ChatSetup(model: "a", effort: "low", mode: agent == "codex" ? .manual : nil)
    let argv = argv.split(separator: " ").map(String.init)
    #expect(tuning.setup(read, argv: argv, startedSince: startedSince) == shows)
}
