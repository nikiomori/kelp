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

/// The GitHub row says who gh is signed in as for the profile, or why no one is.
@MainActor @Test func theGitHubRowSaysWhoIsSignedIn() {
    let rows: [(status: GitHubStatus.Result?, said: String)] = [
        (nil, ""),
        (.init(installed: false, user: nil), "GitHub CLI isn’t installed"),
        (.init(installed: true, user: nil), "Not signed in"),
        (.init(installed: true, user: "ada"), "Signed in as ada")
    ]
    for row in rows { #expect(ProfilesSettings.said(row.status) == row.said) }
}
