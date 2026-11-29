import Core
import Testing

@testable import KelpKit

/// Settings › Profiles' Edit… sheet: one NAME=value a line, in order, the last line of a name winning, and a line that
/// names no variable left out.
@MainActor @Test func theVariablesSheetReadsOneVariableALine() {
    let rows: [(typed: String, read: [String], why: String)] = [
        ("", [], "nothing typed"),
        ("API_KEY=abc", ["API_KEY=abc"], "one"),
        ("A=1\nB=2", ["A=1", "B=2"], "in order"),
        ("A=1\nA=2", ["A=2"], "the last of a name wins"),
        (" A =x=y", ["A=x=y"], "the name trimmed, the value kept whole past its first ="),
        ("B=", ["B="], "an empty value, kept as typed"),
        ("no equals\n1A=x\n=x\nA-B=x", [], "no variable's name")
    ]
    for row in rows {
        #expect(ProfilesSettings.variables(row.typed).map { "\($0.name)=\($0.value)" } == row.read, "\(row.why)")
    }
}

/// The GitHub row says who gh is signed in as for the profile, or why no one is, and its button what it does: switch
/// the account, log in, or nothing to do until gh is installed, whose install command is in code face.
@MainActor @Test func theGitHubRowSaysWhoIsSignedIn() {
    let rows: [(status: GitHubStatus.Result?, said: String, button: String?)] = [
        (nil, "", "Log In…"),
        (.init(installed: false, user: nil), "Needs the GitHub CLI: brew install gh", nil),
        (.init(installed: true, user: nil), "Not signed in", "Log In…"),
        (.init(installed: true, user: "ada"), "Signed in as ada", "Switch Account…")
    ]
    for row in rows {
        let shown = ProfilesSettings.gitHubRow(row.status)
        #expect(
            String(shown.said.characters) == row.said && shown.button == row.button, "\(String(describing: row.status))"
        )
    }
    let needs = ProfilesSettings.gitHubRow(.init(installed: false, user: nil)).said
    let code = needs.runs.filter { $0.inlinePresentationIntent == .code }.map { String(needs[$0.range].characters) }
    #expect(code == ["brew install gh"])
}
