import Agents
import Testing

/// What is typed of a message. The name at its end keeps it in the agent's field unless a space follows, and a command
/// that the agent runs from its list goes to the model as words if one does.
@Test(
    arguments: [
        ("codex", "Clean up with $tidy", "Clean up with $tidy "),
        ("codex", "$tidy", "$tidy "),
        ("codex", "/compact", "/compact"),
        ("copilot", "Look at @README.md", "Look at @README.md "),
        ("copilot", "/tidy", "/tidy"),
        ("cursor", "/tidy", "/tidy "),
        ("cursor", "Clean up with /tidy", "Clean up with /tidy "),
        ("cursor", "/summarize", "/summarize"),
        ("grok", "Look at /tmp", "Look at /tmp "),
        ("grok", "/tidy", "/tidy"),
        ("kilo", "/tidy", "/tidy "),
        ("kilo", "/team/tidy now", "/team/tidy now"),
        ("kilo", "/summarize", "/summarize"),
        ("muse", "/logo.png is too dark", "@/logo.png is too dark"),
        ("muse", #"/tmp/A\ shot.PNG"#, #" @/tmp/A\ shot.PNG"#), ("muse", "/tmp/a.png", " @/tmp/a.png "),
        ("muse", #" "/tmp/A shot.png" is dark"#, #"@"/tmp/A shot.png" is dark"#),
        ("muse", "https://kelp.dev/a.jpg?w=8 is dark", "@https://kelp.dev/a.jpg?w=8 is dark"),
        ("muse", "/etc/hosts isn't a.png", " /etc/hosts isn't a.png"),
        ("muse", "See /logo.png", "See /logo.png "),
        ("muse", "/init", "/init"),
        ("omp", "Clean up with /skill:tidy", "Clean up with /skill:tidy "),
        ("omp", "Look at ./README.md", "Look at ./README.md "),
        ("omp", "See #12", "See #12 "),
        ("omp", "/compact", "/compact"),
        ("opencode", "/review", "/review "),
        ("opencode", "/team/tidy", "/team/tidy "),
        ("opencode", "/etc/hosts is long", "/etc/hosts is long"),
        ("opencode", "/compact", "/compact"),
        ("pi", "Look at @README.md", "Look at @README.md "),
        ("pi", "/skill:tidy", "/skill:tidy"),
        ("qwen", "Clean up\nas /tidy", "Clean up\nas /tidy "),
        ("qwen", "/git:commit", "/git:commit"),
        ("qwen", "/etc/hosts", " /etc/hosts "),
        ("qwen", "Look at @README.md ", "Look at @README.md "),
        ("claude", "Look at @README.md", "Look at @README.md"),
        ("claude", "/etc/hosts is long", " /etc/hosts is long"),
        ("claude", "", "")
    ])
func aMessageThatEndsInANameIsSent(agent: String, words: String, typed: String) throws {
    let agent = try #require(AgentManifest.presets.first { $0.id == agent })
    #expect(agent.spaced(words) == typed)
}

/// After a picture nothing is a command: the field isn't empty.
@Test func aNameAfterAPictureIsSent() throws {
    let codex = try #require(AgentManifest.presets.first { $0.id == "codex" })
    #expect(codex.spaced("/tidy", afterPicture: true) == " /tidy ")
    #expect(codex.spaced("", afterPicture: true).isEmpty)
}
