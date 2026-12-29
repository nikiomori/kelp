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
    // What the user typed after the command stays there, but for the prompt.
    (
        "codex", "codex -c a=b resume --last --yolo -m a -c b=c go-on", Change(model: "b"),
        "codex -c a=b --model b resume ID --yolo -c b=c"
    ),
    (
        "codex", "codex resume OLD --sandbox=read-only -c model_reasoning_effort=low --new x", Change(effort: "high"),
        "codex -c model_reasoning_effort=high resume ID --sandbox=read-only"
    ),
    (
        "codex", "codex resume ID --yolo --search", Change(mode: .manual),
        "codex --sandbox workspace-write --ask-for-approval on-request resume ID --search"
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

/// Where no conversation is known, a chat opens what it did: the newest here, or a new one.
@Test(arguments: [
    ("codex", "codex -m a resume --last", "codex --model b resume --last"), ("codex", "codex", "codex --model b"),
    ("codex", "codex resume --last -m a", "codex --model b resume --last"),
    ("qwen", "qwen --continue -m a -- fix it", "qwen --continue --model b"),
    ("cursor", "cursor-agent resume", "cursor-agent resume --model b")
])
func aChatWithNoConversationOpensWhatItDid(agent: String, argv: String, becomes: String) throws {
    let tuning = try #require(AgentTuning(agent: agent)), words = argv.split(separator: " ").map(String.init)
    #expect(tuning.argv(words, conversation: nil, Change(model: "b")).joined(separator: " ") == becomes)
}

/// Before a new chat has a file, its agent's own screen says what it runs with: these lines are from Codex 0.180,
/// Grok's and Antigravity's of December 2026, Copilot 1.0.129, Pi 1.12.0, oh-my-pi 19.8.15 and Qwen Code 0.32.0.
@Test(
    arguments: [
        (
            "codex", "› Ask Codex to do anything\n───\n  GPT-6 Luna high · ~/proj\n  ← for agents", "GPT-6 Luna",
            "high", nil
        ),
        ("codex", "\n  ~/proj · gpt-6-luna xhigh · main\n", "gpt-6-luna", "xhigh", nil),
        (
            "codex", "\n  GPT-6 Luna medium fast · ~/proj\n  ← for agents        Plan mode (⇧tab to cycle)\n",
            "GPT-6 Luna", "medium", .plan
        ),
        ("grok", "  ╰───╯\n  ╭───╮\n  │ ❯ │\n  ╰──── Grok 4.7 (high) · plan ─╯\n", "Grok 4.7", "high", .plan),
        ("grok", "  ╰──── Grok 4.7 · plan · auto-review ─╯", "Grok 4.7", nil, .plan),
        ("grok", "  ╰──── Grok 4.7 (high) · plan approval · auto-review ─╯", "Grok 4.7", "high", .plan),
        ("grok", "  ╰──── Grok 4.7 · auto-review ─╯", "Grok 4.7", nil, .auto),
        ("grok", "  ╰──── Grok 4.7 · always-approve ─╯", "Grok 4.7", nil, .bypassPermissions),
        ("grok", "  ╰──── Grok 4.7 ─╯", "Grok 4.7", nil, .manual),
        ("antigravity", "\n? for shortcuts      auto · Gemini Hydrogen · medium", "Gemini Hydrogen", "medium", .auto),
        (
            "copilot", "❯\n───\n ← open sidebar · Plan · Manual Approval · / commands · ? help      gpt-6-luna\n",
            "gpt-6-luna", nil, .plan
        ),
        (
            "copilot", "\n ← open sidebar · Interactive · Manual Approval · / commands      gpt-6-luna · Medium\n",
            "gpt-6-luna", "medium", .manual
        ),
        ("pi", "~/proj (main)\n0.0%/128k (auto)        (openai) gpt-6-luna • high\n", "gpt-6-luna", "high", nil),
        ("pi", "~/proj (main)\n0.0%/128k (auto)        gpt-6-luna • thinking off\n", "gpt-6-luna", "off", nil),
        ("omp", " π > ◒ GPT-6 Luna > …/proj > ⑂ main ?2 ▶───9%──128K─\n", "GPT-6 Luna", "high", nil),
        ("omp", " π > ◔ GPT-6 Luna > …/proj\n", "GPT-6 Luna", "low", nil),
        ("omp", " π > ⟳ GPT-6 Luna > …/proj\n", "GPT-6 Luna", nil, nil),   // it picks the effort itself
        (   // in Kelp's terminal, with a Nerd Font's signs
            "omp", "\u{E0B6} \u{F0D57} \u{E0B1} \u{F0AA3} GPT-6 Luna \u{E0B1} \u{F014} up \u{E0B1} \u{F126} main\n",
            "GPT-6 Luna", "high", nil
        ),
        ("omp", "\u{E0B1} \u{EC19} Stand-in \u{E0B1} \u{F014} up\n", "Stand-in", nil, nil),
        ("qwen", "│ API Key | qwen4-coder-plus (/model to change) │", "qwen4-coder-plus", nil, nil)
    ] as [(String, String, String, String?, ChatSetup.Mode?)])
func aNewChatsScreenSaysWhatItRunsWith(
    agent: String, screen: String, model: String, effort: String?, mode: ChatSetup.Mode?
) throws {
    let tuning = try #require(AgentTuning(agent: agent))
    #expect(tuning.shown(on: screen) == ChatSetup(model: model, effort: effort, mode: mode))
    for says in [
        "Do you trust the files in this folder?\n › 1. Yes\n   2. No", "\n0.0%/0 (auto)        unknown\n",
        "  ╰──── Grok 4.7 · commenting L1 · auto-review ─╯"
    ] {   // a question, a Pi that is signed out, and a comment written to Grok's plan
        #expect(tuning.shown(on: says) == nil)
    }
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

/// Codex and Grok go on planning whatever they are opened again with, so another mode needs ⇧⇥ first. An agent whose
/// menu has the plan mode leaves it by the option of another, and the choice of a model leaves any in it.
@Test(arguments: [
    ("codex", ChatSetup.Mode.auto, true), ("grok", .manual, true), ("copilot", .manual, false),
    ("antigravity", .auto, false), ("codex", nil, false)
])
func anotherModeMayNotEndAPlanMode(agent: String, mode: ChatSetup.Mode?, keeps: Bool) throws {
    let choice = ChatChoice(model: mode == nil ? "a" : nil, effort: nil, mode: mode)
    #expect(try #require(AgentTuning(agent: agent)).keepsPlanning(choice) == keeps)
}

/// A chat's menus say what its file does, which is what it answered with last. Till it answers again, one opened again
/// runs with what it was started with, and what its screen says.
@Test(
    arguments: [
        ("codex --model b resume ID", true, "a low manual", nil, "a low manual"),
        ("codex --model b resume ID", false, "a low manual", nil, "b low manual"),
        ("codex --approve-for-me resume ID", false, "a low manual", "a low -", "a low auto"),
        ("codex --approve-for-me resume ID", false, "a low plan", nil, "a low plan"),
        ("codex", false, nil, "c high plan", "c high plan"), ("codex", false, nil, nil, nil),
        ("copilot --resume ID", false, "a low plan", "a - manual", "a low manual"),   // it starts so
        ("copilot --mode plan --resume ID", false, "a low manual", nil, "a low plan"),
        ("copilot --mode plan --resume ID", false, "a low manual", "a - auto", "a low auto"),
        ("copilot --mode plan --resume ID", true, "a low auto", "a - plan", "a low auto"),
        // Only their screens say their modes. Grok's has no word for the one that accepts edits.
        ("grok --resume ID", true, "a low -", "a low auto", "a low auto"),
        ("grok --permission-mode auto --resume ID", true, "a low -", "a low manual", "a low manual"),
        ("grok --permission-mode acceptEdits", true, "a low -", "a low manual", "a low acceptEdits"),
        ("grok --permission-mode auto", true, "a low -", nil, "a low auto"),
        ("grok", true, "a low -", nil, "a low manual"), ("grok", false, "a low -", nil, "a low -"),
        // Its file says that it plans, also of one started again since that doesn't.
        ("grok --permission-mode auto", true, "a low plan", nil, "a low plan"),
        ("grok --permission-mode auto", true, "a low -", "a low plan", "a low plan"),
        ("grok --permission-mode auto --resume ID", true, "a low plan", "a low auto", "a low auto"),
        ("antigravity", true, "a low -", nil, "a low auto"),
        // oh-my-pi's file has no effort from the option, only one set in its terminal (`asked`: at 10 or 30).
        ("omp --thinking low --resume F", true, "a high - 10", nil, "a low -"),
        ("omp --thinking low --resume F", true, "a high - 30", nil, "a high -"),
        ("omp --resume F", true, "a high - 10", nil, "a high -"),
        ("pi --thinking low --session ID", true, "a high - 10", nil, "a high -")
    ] as [(String, Bool, String?, String?, String?)])
func whatAChatRunsWithIsKnown(argv: String, answered: Bool, file: String?, screen: String?, shows: String?) throws {
    func setup(_ words: String?) -> ChatSetup? {
        guard let words = words?.split(separator: " ").map(String.init) else { return nil }
        var setup = ChatSetup(
            model: words[0], effort: words[1] == "-" ? nil : words[1], mode: ChatSetup.Mode(rawValue: words[2]))
        setup.asked = words.dropFirst(3).first.flatMap(Double.init).map(Date.init(timeIntervalSince1970:))
        return setup
    }
    let argv = argv.split(separator: " ").map(String.init), started = Date(timeIntervalSince1970: 20)
    var known = try #require(AgentTuning(agent: argv[0])).setup(
        setup(file), argv: argv, started: started, answered: answered, shown: setup(screen))
    known?.asked = nil
    #expect(known == setup(shows))
}
