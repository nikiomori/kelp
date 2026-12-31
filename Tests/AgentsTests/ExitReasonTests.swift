import Agents
import Testing

/// Why a program ended with an error is read off its last screen. One that failed as it started printed little else. In
/// one that worked only the last line counts, because those above belong to the conversation.
@Test(arguments: [
    (
        "error: unexpected argument '--foo' found\n\nUsage: tide [OPTIONS]", false,
        "error: unexpected argument '--foo' found"
    ),
    (
        "/bin/x.js:12\n  throw new Error('no')\n  ^\n\nTypeError: no\n  at x.js:12\n\nNode.js v24", false,
        "TypeError: no"
    ),
    ("──────\n  No session found for current directory  \n──────", false, "No session found for current directory"),
    ("thread 'main' panicked at src/main.rs:4", false, "thread 'main' panicked at src/main.rs:4"),
    ("Tide 1.2\n✗ Fatal error: the disk is full", false, "✗ Fatal error: the disk is full"),
    (
        "Welcome to Tide 1.2\n....\n Unable to connect to its services\n\n Failed to connect to tide.dev: EPERM", false,
        "Unable to connect to its services"
    ),
    ("Error: of a tool\n› Look at the queue\nBye", true, nil),
    ("› Look at the queue\nError: lost the connection\n\n", true, "Error: lost the connection"),
    ("\n  \n---\n", false, nil)
])
func whyAProgramEndedIsReadOffItsScreen(screen: String, startedUp: Bool, reason: String?) {
    #expect(ExitReason.line(on: screen, startedUp: startedUp) == reason)
}
