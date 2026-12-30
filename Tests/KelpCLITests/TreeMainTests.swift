import Testing

@testable import kelp

/// Whether the tests passed: a failure counts wherever in the line it was, also before a pipe that cuts the output.
@Test(
    arguments: [
        ("true", true), ("false", false), ("exit 3", false), ("echo ok | tail -1", true), ("false | tail -1", false),
        ("no-such-command-here 2>/dev/null", false)
    ])
func aFailureBeforeAPipeCounts(command: String, passes: Bool) {
    #expect(Main.passes(command) == passes)
}
