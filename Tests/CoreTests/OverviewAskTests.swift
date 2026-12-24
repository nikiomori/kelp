import Core
import Testing

/// Each question Agents Overview's row asks reads back as what was asked, whatever a title holds, and no other
/// permission is taken for one.
@Test(arguments: [
    (
        OverviewAsk.rerun(project: "web shop", what: "#8 Order emails · unit tests, build (macos)"),
        "Allow re-running the failed checks of web shop #8 Order emails · unit tests, build (macos)?"
    ),
    (.stop(project: "docs", chat: "API pages", turn: nil), "Allow stopping a chat in docs: API pages?"),
    (
        .stop(project: "docs", chat: "API pages", turn: .init(minutes: 25, added: 210, removed: 4)),
        "Allow stopping a chat in docs in the middle of its turn: API pages · 25 min · +210 −4?"
    ),
    (
        .stop(project: "docs", chat: "Wait: 3 min · 9 min?", turn: .init(minutes: 0, added: 0, removed: 0)),
        "Allow stopping a chat in docs in the middle of its turn: Wait: 3 min · 9 min? · 0 min?"
    ),
    (
        .archive(project: "webshop", branch: "emails · 7 chats", chats: 1),
        "Allow archiving a workspace in webshop: emails · 7 chats · 1 chat?"
    ),
    (
        .archive(project: "webshop", branch: "emails", chats: 0),
        "Allow archiving a workspace in webshop: emails · 0 chats?"
    )
])
func whatOverviewAsksReadsBack(ask: OverviewAsk, question: String) {
    #expect(ask.question == question)
    #expect(OverviewAsk(question) == ask)
}

@Test func otherQuestionsAreNotOverviews() {
    let merge = "Allow merging webshop #8 Order emails → main (squash, 6 of 6 checks passed)?"
    #expect(OverviewAsk(merge)?.question == merge && OverviewAsk(merge)?.run == MergeAsk.run(merge))
    #expect(OverviewAsk(merge)?.project == "webshop")
    for other in ["Allow npm test?", "Allow stopping?", "Allow archiving old.zip?", "Stop this chat?", ""] {
        #expect(OverviewAsk(other) == nil, "\(other)")
    }
    // A title keeps to one line, and a Deny for a chat holds as its turn goes on.
    let one = OverviewAsk.stop(project: "docs", chat: "API\n pages", turn: nil)
    let later = OverviewAsk.stop(project: "docs", chat: "API pages", turn: .init(minutes: 9, added: 1, removed: 0))
    #expect(one.question == "Allow stopping a chat in docs: API pages?" && one.run == later.run)
}
