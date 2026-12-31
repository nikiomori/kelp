import Core
import Testing

private let share = TaskBrief(
    title: "Share a station", words: "Send it to a friend.\n\nAs a link.", wrote: "let’s share\n\nthem")

/// The task and the user's words come back out of the message as they went in, and everything else is the agent's.
@Test(arguments: [
    share, .init(title: "Two\nlines", words: "One.", wrote: "He said “yes”"), .init(title: "Typo", words: "", wrote: "")
])
func aTasksMessageComesApartAgain(brief: TaskBrief) throws {
    let message = brief.message(telling: "It is done when: it opens.\n\nkelp tree draft \"…\"")
    let told = try #require(message.range(of: "\n\n" + TaskBrief.opens))
    #expect(TaskBrief(String(message[..<told.lowerBound])) == brief && !brief.title.contains("\n"))
    #expect(
        TaskBrief.told(String(message[told.lowerBound...])) == "It is done when: it opens.\n\nkelp tree draft \"…\"")
    #expect(!TaskBrief.shown(message).contains("kelp"))
}

/// A list shows a task's message without the agent's part, also one cut off in it, and any other message as it is.
@Test(arguments: [
    (share.message(telling: "Push."), "Share a station\n\nSend it to a friend.\n\nAs a link.\n\n“let’s share\n\nthem”"),
    (
        String(share.message(telling: "Push.").dropLast(12)) + "…",
        "Share a station\n\nSend it to a friend.\n\nAs a link.\n\n“let’s share\n\nthem”"
    ),
    ("Fix it.\n\nThe user wrote: “x”", "Fix it.\n\nThe user wrote: “x”"),
    ("Why does\n\n<kelp-told>\nstand here?", "Why does\n\n<kelp-told>\nstand here?"), ("Look", "Look")
])
func aListShowsATasksWords(message: String, shown: String) {
    #expect(TaskBrief.shown(message) == shown)
}
