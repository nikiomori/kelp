import Foundation
import Testing

@testable import Agents

// An agent with no account, or no provider, says so on its first screen.

private let droid = """
    ╭────────────────────────╮
    │ Welcome to Factory CLI │
    ╰────────────────────────╯
    Please login with your Factory account to continue.

    > Login
      Exit
    """
private let kilo = """
      ┃   Connect a provider                        esc
      ┃
      ┃   Search
    """
private let pi = """
     Warning: No models available. Use /login to log into a provider via OAuth or API key.
    ────────────────────────────────────────
    ────────────────────────────────────────
    0.0%/0 (auto)                    unknown
    """

/// Its words are read off the screen, for as long as they are there. Where the agent has a prompt all the same they
/// stay, and the first key typed there ends it.
@Test(arguments: [
    ("droid", droid, false), ("kilo", kilo, false), ("pi", pi, true),
    ("codex", "  Choose how you want to use Codex.\n\n> 1. Sign in with ChatGPT\n  2. Sign in another way", false),
    ("copilot", "Please use /login to sign in to use Copilot\n\n ❯", true),
    ("crush", " To start, let's choose a provider and model.\n\n > Find your fave", false),
    ("cursor", "          v2026.12.23\n\n          Press any key to log in...", false),
    ("fx", "┃\n────────\n   Welcome to fx\n\n   Get started\n   › Sign in with Vercel", false),
    ("hermes", "It looks like Hermes isn't configured yet -- no API keys.\n\n  Run:  hermes setup", false),
    ("omp", "    Setup step 1 of 6\n    Sign in to your providers", false),
    ("opencode", "      Connect an integration              esc\n\n      Search", false)
])
func aSignInIsReadOffTheFirstScreen(agent: String, screen: String, hasPrompt: Bool) {
    #expect(StartupQuestion.saysSignIn(Data(screen.utf8), agent: agent))
    let menu = StartupQuestion.signIn(on: screen, agent: agent, typed: false)
    #expect(menu?.isSignIn == true && menu?.question == StartupQuestion.notSignedIn && menu?.options.isEmpty == true)
    #expect((StartupQuestion.signIn(on: screen, agent: agent, typed: true) == nil) == hasPrompt)
}

/// In a wide terminal Codex moves the cursor to each word.
@Test func aSignInWrittenWordByWordIsFound() {
    let words = ["3HChoose", "10Hhow", "14Hyou", "18Hwant", "23Hto", "26Huse", "30HCodex."]
    let wide = words.map { "\u{1B}[25;" + $0 }.joined()
    #expect(StartupQuestion.saysSignIn(Data(wide.utf8), agent: "codex"))
}

/// Another agent's words, and a line that only has them in it, are no sign-in.
@Test(arguments: [
    ("pi", droid), ("claude", droid), ("droid", "  Droid says: Please login with your Factory account to continue."),
    ("kilo", "  Run /connect to connect a provider.")
])
func whatOnlyMentionsASignInIsNone(agent: String, screen: String) {
    #expect(StartupQuestion.signIn(on: screen, agent: agent, typed: false) == nil)
}
