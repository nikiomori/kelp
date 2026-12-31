import Core
import Testing

// What a task's agent says with `kelp tree draft` and `prove`, and Kelp's own question about a server.

/// The pictures belong to the options and then to the views; one alone is the draft itself. A path is made whole.
@Test func aDraftIsReadFromItsWords() throws {
    let whole = { "/there/" + $0 }
    let words = [
        "Where does Share go?", "--option", "At the top: people look there", "--picture", "top.png", "--option",
        "In the menu", "--picture", "menu.png", "--view", "With a long name", "--picture", "long.png", "--part",
        "Also as a picture", "--part-off", "Copy as text", "--page", "share.html"
    ]
    let draft = try TreeFlags.draft(words, path: whole)
    #expect(draft.words == "Where does Share go?" && draft.page == "/there/share.html")
    #expect(draft.options.map(\.name) == ["At the top", "In the menu"])
    #expect(draft.options.map(\.why) == ["people look there", nil])
    #expect(draft.options.map(\.picture) == ["/there/top.png", "/there/menu.png"])
    #expect(draft.views.map(\.picture) == ["/there/long.png"])
    #expect(
        draft.parts.map(\.name) == ["Also as a picture", "Copy as text"] && draft.parts.map(\.isOn) == [true, false])
    let one = try TreeFlags.draft(["This?", "--picture", "a.png"], path: whole)
    #expect(one.options.isEmpty && one.views.map(\.picture) == ["/there/a.png"])
    for wrong in [[], ["--picture", "a.png"], ["This?", "--option", "A", "--option", "B", "--picture", "a.png"]] {
        #expect(throws: BrowserWords.Wrong.self) { try TreeFlags.draft(wrong, path: whole) }
    }
    let proof = TreeFlags.proof(["--after", "after.png", "--video", "v.mp4"], path: whole)
    #expect(proof.before == nil && proof.after == "/there/after.png" && proof.video == "/there/v.mp4")
}

/// One question does for all that waits for a server. A yes lets it start, and any other answer puts it back to what
/// the user hasn't said OK to, however it is given.
@Test(arguments: [(TaskTree.connect, true), (TaskTree.notNow, false), ("Use the project on this Mac", false)])
func theAnswerAboutAServerDecidesWhatStarts(words: String, starts: Bool) throws {
    var tree = TaskTree(repoId: "r", words: "Rename the stations")
    for id in ["api", "docs", "site"] { try tree.add(.init(id: id, title: id, words: "Do it.", done: "It is.")) }
    try tree.allow(seen: tree.revision)
    try tree.askToConnect("harbour", for: ["api"])
    try tree.askToConnect("harbour", for: ["api", "docs"])
    #expect(tree.openQuestions.map(\.holds) == [["api", "docs"]] && tree.startable.map(\.id) == ["site"])
    var other = tree
    other.connected("harbour")
    #expect(other.questions.isEmpty && other.startable.map(\.id) == ["api", "docs", "site"])
    var all = tree
    try tree.answer(1, words)
    try all.allow(seen: all.revision, answers: [1: words])
    for tree in [tree, all] {
        #expect(tree.startable.map(\.id) == (starts ? ["api", "docs", "site"] : ["site"]))
        #expect(tree.asksOK == !starts)
    }
}
