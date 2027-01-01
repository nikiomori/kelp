import Core
import Foundation
import Testing

private let started = Date(timeIntervalSince1970: 1_000)

private func ended(
    _ line: String, cut: Bool = true, status: AgentStatus = .exited, agent: String = Session.shellAgent,
    resume: [String]? = nil, at: Date = started + 5
) -> Session {
    var s = Session(cwd: "/p", command: "zsh", agent: agent)
    s.status = status
    s.shellCommand = ShellCommand(line: line, started: started, cut: cut ? started + 60 : nil)
    s.resume = resume.map { ResumeCommand(argv: $0, pid: 9, at: at) }
    return s
}

/// Only a terminal that Kelp's going down ended while a command ran gets Run Again: the program's own way back when it
/// said one while that command ran, or else the line. Never one that runs as someone else.
@Test(
    arguments: [
        (ended("npm run dev"), RunAgain.line("npm run dev")),
        (ended("npm run dev", cut: false), nil),
        (ended("npm run dev", status: .idle), nil),
        (ended("npm run dev", agent: Session.claudeAgent), nil),
        (ended("sudo rm -rf build"), nil),
        (ended("FOO=1 /usr/bin/sudo make install"), nil),
        (ended("doas ls"), nil),
        (
            ended("nvim", resume: ["nvim", "-S", "/s"]),
            .argv(ResumeCommand(argv: ["nvim", "-S", "/s"], pid: 9, at: started + 5))
        ),
        (ended("nvim", resume: ["nvim", "-S", "/s"], at: started - 5), .line("nvim")),   // said while another command ran
        (ended("x", resume: ["/usr/bin/sudo", "x"]), nil)
    ] as [(Session, RunAgain?)])
func whatRunsAgain(session: Session, again: RunAgain?) {
    #expect(session.runAgain == again)
}

/// The bar shows what runs: arguments with spaces in quotes, and characters that would change how it reads as codes.
@Test(arguments: [
    (RunAgain.line("npm run dev"), "npm run dev"),
    (.line("echo \u{202E}txt.exe"), "echo \\u{202E}txt.exe"),
    (.argv(ResumeCommand(argv: ["nvim", "a b", "", "it's"], pid: 1, at: started)), "nvim 'a b' '' 'it's'")
])
func theBarShowsWhatRuns(again: RunAgain, shown: String) {
    #expect(again.shown == shown)
}
