import Foundation
import Testing

@testable import Core

/// What a terminal's command shows on its tab: nothing while it is short, working once it ran 10 s, then done or failed
/// by its exit code, and nothing when you stopped it (⌃C, ⌃Z).
@Test(arguments: [
    (false, nil, nil, AgentStatus?.none),
    (false, 0, 1, nil),   // ended before 10 s
    (true, nil, nil, .working),
    (true, 0, 0, .done),
    (true, 0, nil, .done),   // the shell didn't say
    (true, 0, 2, .error),
    (true, 0, 127, .error),
    (true, 0, 130, nil),   // ⌃C
    (true, 0, 146, nil)   // ⌃Z
])
func aCommandShowsHowItRan(long: Bool, ended: Int?, exit: Int?, mark: AgentStatus?) {
    let start = Date(timeIntervalSince1970: 0)
    let command = ShellCommand(
        line: "make test", started: start, long: long ? true : nil,
        ended: ended.map { start + 12 + Double($0) }, exit: exit)
    #expect(command.mark == mark)
}
