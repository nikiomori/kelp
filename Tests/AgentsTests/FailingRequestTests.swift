import Agents
import Core
import Foundation
import Testing

/// Lines as the agents drew them on 2026-12-29 for a server that answers each request with an error.
private let claudes = "✻ 429 You have reached your limit for this model. It resets at 5 PM. · retrying"
private let limit = "429 You have reached your limit for this model. It resets at 5 PM."
private let narrow =
    "* 429 You have reached your\nlimit for this model. It resets at 5 PM. · retrying in\n9s · attempt 7/10"
private let subagents = "● Task\n  ⎿  ✻ 529 Overloaded · retrying in 24s · attempt 7/10\n\n✻ Thinking…"
private let grok = "    ⠼ Server error (500) | Retrying (attempt"
private let kilos = "  ╹▀▀▀\n   ⬝⬝⬝■■■■■ The server had an error. [retrying", hint = "          esc interrupt"
private let error = "The server had an error."
private let opencodes = "     ⚠ Retrying in 12s · attempt"
private let hermes = "⏳ Provider temporarily unavailable — retrying automatically in 35s (cycle 2/5); press Esc to stop"
private let hermesWaits = "⏳ waiting on provider — retrying in", hermesField = " ─── Upload queue ─\n☤ ❯ type to"
private let codexs = " (3s • esc to interrupt)\n  └ Stream disconnected: it was closed\n    too early\n\n\n› Ask Codex"

@Test(
    arguments: [
        ("claude", "❯ Hi\n\n\(claudes) in 39s · attempt 7/10\n\n────\n❯", (limit, 7, 39)),
        ("claude", "\(claudes)… · attempt 3/10\n\n────\n❯", (limit, 3, nil)),   // it is on its way
        ("claude", "✻ 500 A · B · retrying in 1h 2m 3s · attempt 5/10", ("500 A · B", 5, 3723)),
        ("claude", narrow, (limit, 7, 9)), ("claude", subagents, nil),
        ("claude", "✻ API error · retrying in 1s · attempt 2/10", nil),
        ("claude", "✻ 529 Overloaded · retrying in 1s · attempt 1/10", nil),   // the next try mostly gets through
        ("claude", "● It says “retrying in 5s · attempt 3/10”.", nil),
        ("grok", grok + " 5)… 10s                    43s ⇣20 [stop]\n\n  ╭──", ("Server error (500)", 5, nil)),
        ("grok", grok + " 1)… 0.0s                   0.1s ⇣20 [stop]", nil),
        ("kilo", "\(kilos) in 25s attempt #5]\(hint)", (error, 5, 25)),
        ("kilo", "\(kilos) attempt #2]\(hint)", (error, 2, nil)), ("kilo", "\(kilos) attempt #1]\(hint)", nil),
        ("kilo", "  ╹▀▀▀\n   ⬝⬝⬝⬝■■■■ Host not found [waiting for network] esc", ("Host not found", nil, nil)),
        ("opencode", "\(kilos) in 25s attempt #5]\(hint)", (error, 5, 25)),
        // Version 2 counts the try to come. Beside the line is its sidebar.
        ("opencode", "\(opencodes) 8 · \(error)      Context 20 (0%)\n\n  Build", (error, 7, 12)),
        ("opencode", "\(opencodes) 8 · The server\n     had an error.\n\n     Build", (error, 7, 12)),
        ("opencode", "\(opencodes) 2 · \(error)", nil),
        ("copilot", "────\n ○ Rate limited, retrying · 47s ctrl+c interrupt      model", ("Rate limited", nil, nil)),
        ("copilot", "╹▀▀▀\n ● Rate limited, retrying · 1m ctrl+c interrupt", ("Rate limited", nil, nil)),
        ("copilot", "────\n ● Rate limited, retrying · 1s ctrl+c interrupt       model", nil),
        ("copilot", "────\n ● Retrying model request · 12s ctrl+c interrupt", nil),   // no reason
        ("codex", "• Reconnecting... 2/5\(codexs)", ("Stream disconnected: it was closed too early", 2, nil)),
        ("codex", "• Reconnecting... 1/5\(codexs)", nil),
        (
            "codex", "• Reconnecting... waiting for network (30s • esc to interrupt)\n  └ Connection failed\n\n› Ask",
            ("Connection failed", nil, nil)
        ),
        // Hermes also prints one of them, which stays.
        ("hermes", "\(hermes)\n── ⠧ \(hermes) · 41s ─\n☤ ❯", ("Provider temporarily unavailable", nil, 35)),
        ("hermes", "\(hermes)\n──────── Upload queue ─\n☤ ❯ type to redirect", nil),
        ("hermes", "── ⠧ \(hermesWaits) 6s (attempt 2/3) · 2s\(hermesField)", ("waiting on provider", 2, 6)),
        ("hermes", "── ⠧ \(hermesWaits) 2s (attempt 1/3) · 2s\(hermesField)", nil),
        (
            "hermes", "  ⏳ rate limited — resets in 3h 2m, retrying in 31s (attempt 2/3)\n❯",
            ("rate limited — resets in 3h 2m", 2, 31)
        ),
        ("hermes", "── ⠹ \(hermesWaits) 2s (attempt...\n☤ ❯ type", ("waiting on provider", nil, 2)),
        ("hermes", "── ⠹ \(hermes.prefix(52))...\n☤ ❯", ("Provider temporarily unavailable", nil, nil)),
        ("pi", "\(claudes) in 39s · attempt 7/10", nil)
    ] as [(String, String, (why: String, times: Int?, wait: Double?)?)])
func aFailingRequestIsReadOffTheScreen(
    agent: String, screen: String, says: (why: String, times: Int?, wait: Double?)?
) {
    let now = Date(timeIntervalSince1970: 1_000_000)
    let failing = says.map { ConversationEvent.Failing(why: $0.why, times: $0.times, again: $0.wait.map { now + $0 }) }
    #expect(FailingRequest.read(screen, of: agent, now: now) == failing)
}

/// An agent writes about it, too: it shows a log of such a screen, or this file. What it says and what a tool prints
/// stand in other places than its own line, which has the field beside it. `margins`: of a message, of what a tool
/// printed.
@Test(arguments: [
    ("claude", "\(claudes) in 39s · attempt 7/10\n\n────\n❯", ["● ", "  ⎿  "], "✻ Thinking…\n\n────\n❯"),
    ("codex", "• Reconnecting... 2/5\(codexs)", ["• ", "  └ "], "• Working (3s • esc to interrupt)\n\n› Ask Codex"),
    ("grok", "\(grok) 5)… 10s\n\n  ╭──\n  │ ❯", ["     ", "  ┃  "], "    ⠼ Responding… 1.0s\n\n  ╭──\n  │ ❯"),
    ("kilo", "\(kilos) in 25s attempt #5]\(hint)", ["     ", "  ┃  "], "  ╹▀▀▀\n   ⬝⬝⬝■■■■■\(hint)"),
    ("opencode", "\(opencodes) 8 · \(error)\n\n     Build", ["     ", "  ┃  "], "     Build\n\n  ┃\n  ╹▀▀▀"),
    ("opencode", "\(kilos) in 25s attempt #5]\(hint)", ["     ", "  ┃  "], "  ╹▀▀▀\n   ⬝⬝⬝■■■■■\(hint)"),
    (
        "hermes", "── ⠧ \(hermesWaits) 6s (attempt 2/3) · 2s\(hermesField)", ["", "│ "],
        "── ⠙ Working… · 2s\(hermesField)"
    ),
    (
        "copilot", "────\n ○ Rate limited, retrying · 47s ctrl+c interrupt", [" ● ", " │ "],
        "────\n❯\n────\n ● Working ctrl+c interrupt"
    )
])
func wordsAboutAFailingRequestArentOne(agent: String, screen: String, margins: [String], end: String) throws {
    #expect(FailingRequest.read(screen, of: agent) != nil)
    for text in [screen, try String(contentsOfFile: #filePath, encoding: .utf8)] {
        for margin in margins {
            let next = String(margin.map { "●•⎿└".contains($0) ? " " : $0 })
            let shown = margin + text.replacing("\n", with: "\n" + next) + "\n\n" + end
            #expect(FailingRequest.mayStand(in: Data(shown.utf8), of: agent))
            #expect(FailingRequest.read(shown, of: agent) == nil, "after “\(margin)”")
        }
    }
}

/// Claude Code draws only the letters that differ from what stood there. Pi's screen isn't read for it.
@Test(arguments: [
    ("claude", "·\u{1B}[15Gretrying in 1s · \u{1B}[33Gttempt\u{1B}[40G1/10", true), ("claude", "Thinking…", false),
    ("claude", "ret\u{1B}[19Gying in 4s · attempt 2/10", true),
    ("kilo", "\u{1B}[18;13HConnection refused [waiting for network]\u{1B}[18;54Hesc", true),
    ("codex", "\u{1B}[31;3H\u{1B}[2mReconnecting... 2/5\u{1B}[31;23H(3s ", true),
    ("hermes", "\u{1B}[C\u{1B}[0m⏳ waiting on prov\u{1B}[Cder — retrying in 2s (attempt 1/3)\u{1B}[0;38m · 2s", true),
    ("pi", "I stopped retrying after the third attempt.", false)
])
func aLookIsWorthItOnceItsWordsArePrinted(agent: String, printed: String, worth: Bool) {
    #expect(FailingRequest.mayStand(in: Data(printed.utf8), of: agent) == worth)
}
