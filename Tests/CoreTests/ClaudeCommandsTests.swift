import Core
import Testing

@Test(arguments: [
    ("/model", "model", ""), ("/goal ship it", "goal", "ship it"), ("/a:b-c  x", "a:b-c", "x"),
    ("/goal\nship", "goal", "ship")
])
func aCommandIsItsNameAndTheRest(text: String, name: String, rest: String) throws {
    let command = try #require(ClaudeCommands.parse(text))
    #expect(command.name == name && command.rest == rest)
}

@Test(arguments: ["/Users/me/a.txt look", "/", "/ model", "see /model", ""])
func wordsAndPathsAreNoCommand(text: String) { #expect(ClaudeCommands.parse(text) == nil) }

/// Only a name that is near a known one, and none itself, is a slip: a command Kelp hasn't heard of goes through.
@Test(
    arguments: [
        ("modle", "model"), ("Context", "context"), ("premissions", "permissions"), ("context", nil), ("exit", nil),
        ("stats", nil), ("frobnicate", nil)
    ] as [(String, String?)])
func aSlipIsPutRight(name: String, meant: String?) {
    #expect(ClaudeCommands.meant(by: name, offered: ["context", "init", "compact"]) == meant)
}
