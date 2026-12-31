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
    let (words, told) = TaskBrief.parts(message)
    #expect(TaskBrief(words) == brief && !brief.title.contains("\n"))
    #expect(
        try TaskBrief.told(#require(told)) == "It is done when: it opens.\n\nkelp tree draft \"…\"")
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
    ("Why does\n\n<kelp-told>\nstand here?", "Why does\n\n<kelp-told>\nstand here?"), ("Look", "Look"),
    ("Why does <kelp-told> stand here?", "Why does <kelp-told> stand here?"),
    ("Only the link.\n\n<kelp-told>\nPush.\n</kelp-told>", "Only the link.")   // edited since
])
func aListShowsATasksWords(message: String, shown: String) {
    #expect(TaskBrief.shown(message) == shown)
}
