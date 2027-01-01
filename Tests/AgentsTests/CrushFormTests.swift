import Core
import Testing

@testable import Agents

/// Crush's form for its own questions, as its terminal drew it.
private enum Form {
    /// A list in what it says under the question, and the cursor on the second answer.
    static let list = """
                                                                                                  0% (20) $0.00
           ● Question Which order should the queue follow from now on? (took=2s)
                                                                                                Modified Files ──────────────
           Running 2s...
                                                                                                None
          ?  Which order should the queue follow from now on?
                                                                                                LSPs ────────────────────────
           Two things to know:
                                                                                                None
           1. It is read by the team
           2. It is short                                                                       MCPs ────────────────────────

           By date                                                                              None
           The oldest goes first
                                                                                                Skills ──────────────────────
         ┃ By size
         ┃ The smallest goes first                                                              ● crush-config
                                                                                                ● crush-hooks
           By name                                                                              ● jq
           As the folder shows them

           As they come
           No order at all

           By hand
           You move them

           > Something else?

          ▼ NORMAL   [ prev tab • ] next tab • ↑ up • ↓ down • enter select • 1-5 quick select
        """
    /// Characters two cells wide, which are wrapped anywhere.
    static let wide = """
         ╭───────╮╭────────╮╭─────────╮                                                         MCPs ────────────────────────
         │ Limit ││ 旧文件 ││ Confirm │
         ┘       └┴────────┴┴─────────┴──────────────────────────────────────────────────────── None

          ?  上传队列从现在起应该使用哪个限制，考虑到服务器一次允许三个，而办公室的线路可以     Skills ──────────────────────
             承受五个？
                                                                                                ● crush-config
           服务器一次只接受三个。                                                               ● crush-hooks
                                                                                                ● jq
           三个
           服务器允许的数量

         ┃ 五个，因为办公室的线路很好，而且晚上六点以后没有人使用它，所以上传会快得多，也不
         ┃ 会打扰别人

           五

           > Something else?

          ▼ NORMAL   [ prev tab • ] next tab • ↑ up • ↓ down • enter select • 1-3 quick select
        """
    static let wideLast = """
         ╭───────╮╭────────╮╭─────────╮                                                         MCPs ────────────────────────
         │ Limit ││ 旧文件 ││ Confirm │
         ┴───────┴┴────────┴┘         └──────────────────────────────────────────────────────── None

          ?  Ready to go?                                                                       Skills ──────────────────────

           Review your answers above and confirm.                                               ● crush-config
                                                                                                ● crush-hooks
         • Limit:                                                                               ● jq
           五个，因为办公室的线路很好，而且晚上六点以后没有人使用它，所以上传会快得多，也不会打
           扰别人
         • 旧文件: Yes

            Yup!       Not yet





          ▼ NORMAL   ←/→ switch • y yes • n no • enter confirm • esc back
        """
    /// A narrower window has nothing beside the form.
    static let long = """
          ?  Which limit should the upload queue use from now on, given
             that the server allows three at a time and the good line at
             the office could take five of them?

           The server takes three at a time.

           •  Queue.swift  counts the slots
           • the office line is free after six

         ┃ Three at a time, as the server allows it today, and not one
         ┃ more than that at any time of the day
         ┃ What the server allows. More than that is refused with an
         ┃ error, after which the queue waits for thirty seconds and
         ┃ tries the same file once more from its beginning

           Five

           As many as there are
           Short

           > Something else?

          ▼ NORMAL   [ prev tab • ] next tab • ↑ up • ↓ down • enter select •
        """
    /// A low window shows a part of it, with a scroll bar.
    static let small = """

           Charm™ CRUSH ╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱  main ~/p/t/k/uploads • 0% • ctrl+d open


           Running 3s...

          ?  Which order should the queue follow from now on?

           Two things to know:                                                        ┃
                                                                                      ┃
           1. It is read by the team                                                  ┃
           2. It is short                                                             ┃
                                                                                      ┃
           By date                                                                    ┃
           The oldest goes first                                                      ┃
                                                                                      ┃
           By size                                                                    ┃
           The smallest goes first                                                    ┃
                                                                                      ┃
           By name                                                                    │
           As the folder shows them                                                   │
                                                                                      │
         ┃ As they come                                                               │
         ┃ No order at all                                                            │
          ▼ NORMAL   [ prev tab • ] next tab • ↑ up • ↓ down • enter select …
        """
    /// The cursor is on the row for words of one's own.
    static let own = """
                                                                                                None
         │ Ask number 5
                                                                                                Skills ──────────────────────
           I ask.
                                                                                                ● crush-config
           ● Question Which limit? (took=2s)                                                    ● crush-hooks
                                                                                                ● jq
           Running 2s...

          ?  Which limit?

           Three

           Five

         ┃ > Something else?

          ▼ NORMAL   [ prev tab • ] next tab • ↑ up • ↓ down • enter select • 1-2 quick select
        """
    /// That row is open, with words in it.
    static let typing = """
           ◇ Stand-in via Stand-in in 3s • 11:51 ────────────────────────────────────────────   MCPs ────────────────────────

         │ Ask number 5                                                                         None

           I ask.                                                                               Skills ──────────────────────

           ● Question Which limit? (took=3s)                                                    ● crush-config
                                                                                                ● crush-hooks
           Running 3s...                                                                        ● jq

          ?  Which limit?

           Three

           Five

         ┃ > Seven
         ┃   and then five

          ▼ NORMAL   ↑ up • enter select • esc back
        """
    /// Only words answer it.
    static let name = """
                                                                                                MCPs ────────────────────────
           Told 3.
                                                                                                None
           ◇ Stand-in via Stand-in in 2s • 11:51 ────────────────────────────────────────────
                                                                                                Skills ──────────────────────
         │ Ask number 4
                                                                                                ● crush-config
           I ask.                                                                               ● crush-hooks
                                                                                                ● jq
           ● Question What should the queue be called?

           Running 1s...

          ?  What should the queue be called?

         ┃ Type your answer...
         ┃
         ┃

          ▼ NORMAL   enter submit • ctrl+j newline • esc back
        """
    static let yesNo = """
                                                                                                MCPs ────────────────────────

                                                                                                None

                                                                                                Skills ──────────────────────

                                                                                                ● crush-config
                                                                                                ● crush-hooks
                                                                                                ● jq




          ?  Delete the old queue files?

           They are in  reports , twelve in all.

            Yes       No

          ▼ NORMAL   [ prev tab • ] next tab • ←/→ switch • enter confirm • y yes • n no …
        """
    /// The page that sends what was answered on the others.
    static let last = """
           I ask.                                                                               MCPs ────────────────────────

           ● Question Which one first? (+1 more) (took=3s)                                      None

           Running 3s...                                                                        Skills ──────────────────────

         ╭───────╮╭───────────╮╭─────────╮                                                      ● crush-config
         │ First ││ Old files ││ Confirm │                                                      ● crush-hooks
         ┴───────┴┴───────────┴┘         └───────────────────────────────────────────────────── ● jq

          ?  Ready to go?

           Review your answers above and confirm.

         • First: The failed one
         • Old files: Yes

            Yup!       Not yet

          ▼ NORMAL   ←/→ switch • y yes • n no • enter confirm • esc back
        """
    /// Several may be ticked.
    static let ticks = """
           ● Question What goes in the notes?                                                   MCPs ────────────────────────

           Running 1s...                                                                        None

          ?  What goes in the notes?                                                            Skills ──────────────────────

                                                                                                ● crush-config
           1. It is read by the team                                                            ● crush-hooks
           2. It is short                                                                       ● jq

         ┃ ○ The cause
         ┃ Why slots stayed taken

           ○ The fix

           ○ The tests

           > Something else?

          ▼ NORMAL   [ prev tab • ] next tab • ↑ up • ↓ down • space toggle • 1-3 quick select
        """
    /// The keys are in the chat, and it is folded.
    static let away = """
           ◇ Stand-in via Stand-in in 4s • 11:51 ────────────────────────────────────

         │ Ask number 2

           I ask.

         ▌ ● Question Which one first? (+1 more) (took=2s)

           Running 2s...

          ?  Which one first? (0/2 answered) ─────────────────────────────────────────

          ▼ NORMAL   tab answer questions • ↑↓ scroll • b/pgup page up …
        """
    static let awayYesNo = """
           ◇ Stand-in via Stand-in in 4s • 11:51 ────────────────────────────────────

         │ Ask number 2

           I ask.

         ▌ ● Question Which one first? (+1 more) (took=3s)

           Running 3s...

          ?  Delete the old queue files? (1/2 answered) ──────────────────────────────

          ▼ NORMAL   tab answer questions • ↑↓ scroll • b/pgup page up …
        """
}

/// What Crush's file says it asks.
private let asked: [(question: SessionQuestion, about: String)] = [
    (
        SessionQuestion(
            question: "Which order should the queue follow from now on?",
            options: [
                .init(label: "By date", about: "The oldest goes first"),
                .init(label: "By size", about: "The smallest goes first"),
                .init(label: "By name", about: "As the folder shows them"),
                .init(label: "As they come", about: "No order at all"), .init(label: "By hand", about: "You move them")
            ]), "Two things to know:\n\n1. It is read by the team\n2. It is short"
    ),
    (
        SessionQuestion(
            question:
                "Which limit should the upload queue use from now on, given that the server allows three at a time "
                + "and the good line at the office could take five of them?",
            options: [
                .init(
                    label: "Three at a time, as the server allows it today, and not one more than that at any time of "
                        + "the day", about: "What the server allows."), .init(label: "Five"),
                .init(label: "As many as there are", about: "Short")
            ]), ""
    ),
    (SessionQuestion(question: "Which limit?", options: [.init(label: "Three"), .init(label: "Five")]), ""),
    (
        SessionQuestion(
            question: "上传队列从现在起应该使用哪个限制，考虑到服务器一次允许三个，而办公室的线路可以承受五个？",
            options: [
                .init(label: "三个", about: "服务器允许的数量"),
                .init(label: "五个，因为办公室的线路很好，而且晚上六点以后没有人使用它，所以上传会快得多，也不会打扰别人"), .init(label: "五")
            ]), "服务器一次只接受三个。"
    ),
    (SessionQuestion(question: "What should the queue be called?", options: []), ""),
    (
        SessionQuestion(question: "Delete the old queue files?", options: [.init(label: "Yes"), .init(label: "No")]),
        "They are in `reports`, twelve in all."
    ),
    (
        SessionQuestion(
            question: "What goes in the notes?",
            options: [.init(label: "The cause"), .init(label: "The fix"), .init(label: "The tests")], several: true), ""
    ),
    (
        SessionQuestion(
            question: "Which one first?", options: [.init(label: "The failed one"), .init(label: "The next one")]), ""
    )
]
private let up = "\u{1B}[A"

/// The answers and what each means are read from the file, and where the cursor is from the screen: on one of them
/// (`at`), or on the row for words of one's own, which takes them once it is open.
@Test(
    arguments: [
        (Form.list, 0, 1, up, false), (Form.small, 0, 3, up, false), (Form.long, 1, 0, up, false),
        (Form.own, 2, nil, "\r", false), (Form.typing, 2, nil, "\r", true),
        (Form.wide, 3, 1, up, false), (Form.name, 4, nil, "\r", true)
    ] as [(String, Int, Int?, String, Bool)])
func theAnswersOfCrushsFormAreRead(_ screen: String, one: Int, at: Int?, own: String, isTyping: Bool) throws {
    let menu = try #require(AgentMenu.crushsForm(on: screen) { asked }), (question, about) = asked[one]
    #expect(menu.question == AskLine.short(question.question))
    #expect(menu.words == (one == 1 ? [question.question] : about.isEmpty ? [] : [about]))
    #expect(menu.labels == question.options.map(\.label) && menu.options.map(\.note) == question.options.map(\.about))
    #expect(menu.options.firstIndex(where: \.marked) == at && menu.options.allSatisfy { $0.key == nil })
    #expect(menu.ownWords == own && menu.isTyping == isTyping && !menu.isAway && menu.isForm)
    #expect(menu.ownLimit == (menu.options.isEmpty ? 1000 : 500))   // Crush drops what is over that
}

/// An answer is a click on its own button. The one that is marked as the page opens is known (`at`).
@Test(
    arguments: [
        (
            Form.yesNo, "Delete the old queue files?", ["Yes": "5;18", "No": "15;18"], 1,
            ["They are in `reports`, twelve in all."]
        ),
        (
            Form.last, "Ready to go?", ["Yup!": "5;18", "Not yet": "16;18"], 0,
            ["Review your answers above and confirm.", "• First: The failed one\n• Old files: Yes"]
        ),
        (
            Form.wideLast, "Ready to go?", ["Yup!": "5;14", "Not yet": "16;14"], 0,
            [
                "Review your answers above and confirm.",
                "• Limit: 五个，因为办公室的线路很好，而且晚上六点以后没有人使用它，所以上传会快得多，也不会打 扰别人\n• 旧文件: Yes"
            ]
        )
    ] as [(String, String, KeyValuePairs<String, String>, Int, [String])])
func aButtonOfCrushsFormIsClicked(
    _ screen: String, question: String, buttons: KeyValuePairs<String, String>, at: Int, words: [String]
) throws {
    let menu = try #require(AgentMenu.crushsForm(on: screen) { asked })
    #expect(menu.question == question && menu.labels == buttons.map(\.key) && menu.words == words)
    #expect(menu.options.map(\.key) == buttons.map { "\u{1B}[<0;\($0.value)M\u{1B}[<0;\($0.value)m" })
    #expect(menu.ownWords == nil && menu.isForm && menu.options.firstIndex(where: \.marked) == at)
}

/// With the keys in the chat, its answers aren't on the screen and Tab comes first. One's own words have no row then.
@Test(arguments: [(Form.away, ["The failed one", "The next one"]), (Form.awayYesNo, ["Yes", "No"])])
func crushsFormIsAskedWhileTheKeysAreElsewhere(_ screen: String, labels: [String]) throws {
    let menu = try #require(AgentMenu.crushsForm(on: screen) { asked })
    #expect(menu.isAway && menu.labels == labels && menu.ownWords == nil)
}

/// One of which several may be ticked is its terminal's.
@Test func aPageToTickOfCrushsHasNoAnswers() throws {
    let menu = try #require(AgentMenu.crushsForm(on: Form.ticks) { asked })
    #expect(menu.question == "What goes in the notes?" && menu.options.isEmpty && menu.ownWords == nil)
}

/// Words in the chat that look like the form are none when nothing is asked, or something else is.
@Test func whatCrushDoesntAskIsNoForm() {
    for screen in [Form.list, Form.name, Form.yesNo, Form.last, Form.away] {
        #expect(AgentMenu.crushsForm(on: screen) { [] } == nil)
    }
    #expect(AgentMenu.crushsForm(on: Form.yesNo) { [asked[0]] } == nil)
}
