import Core
import Testing

@testable import Agents

/// A chat starts in the mode it is given, in the place of the one in the user's own options: Codex and Grok don't start
/// with an option given twice. One that asks for nothing isn't given, and an agent without the mode starts without it.
@Test(arguments: [
    ("claude", ["--verbose"], ChatSetup.Mode.manual, ["--verbose", "--permission-mode", "default"]),
    ("claude", ["--permission-mode", "auto"], .plan, ["--permission-mode", "plan"]),
    ("claude", ["--dangerously-skip-permissions"], .acceptEdits, ["--permission-mode", "acceptEdits"]),
    ("claude", [], .bypassPermissions, []),
    ("codex", ["--sandbox", "read-only", "--search"], .auto, ["--search", "--approve-for-me"]),
    ("grok", ["--permission-mode", "auto"], .manual, ["--permission-mode", "default"]),
    ("grok", [], .plan, []), ("crush", ["--debug"], .plan, ["--debug"])
])
func aChatStartsInItsMode(agent: String, own: [String], mode: ChatSetup.Mode, argv: [String]) throws {
    var manifest = try #require(AgentManifest.presets.first { $0.id == agent })
    manifest.args = own
    #expect(manifest.argv(mode: mode) == [manifest.command] + argv)
}

/// The model it starts with goes in the place of the one in the user's options, and an effort also to an agent whose
/// preset has no options for it.
@Test(arguments: [
    ("codex", ["-m", "old"], "low", ["-m", "new", "-c", "model_reasoning_effort=low"]),
    ("copilot", [], "high", ["--model", "new", "--reasoning-effort", "high"]),
    ("copilot", [], "ultra", ["--model", "new"])
])
func aChatStartsWithItsModelAndEffort(agent: String, own: [String], effort: String, argv: [String]) throws {
    var manifest = try #require(AgentManifest.presets.first { $0.id == agent })
    manifest.args = own
    #expect(manifest.argv(model: "new", effort: effort) == [manifest.command] + argv)
}
