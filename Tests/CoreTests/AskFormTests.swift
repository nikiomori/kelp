import Foundation
import Testing

@testable import Core

/// oh-my-pi's questions come as one HTML form. Each group of options and each field is a question, asked by its label
/// or by the words before it, and what the form picks by itself is what the agent recommends.
@Test(arguments: [
    (   // a legend asks; an option's label is around it, or names it
        """
        <form><p>The queue never frees a slot — <b>why</b>?</p>
          <fieldset><legend>Which file goes first?</legend>
            <label><input type="radio" name="order" value="failed" checked> The <code>failed</code> one</label>
            <input type=radio name=order value=next id=n><label for=n>Следующий &amp; next</label>
          </fieldset></form>
        """, ["Which file goes first?: The failed one (Recommended) | Следующий & next"]
    ),
    (   // several boxes of one name are one question with several answers, and one box alone is a yes or no
        """
        <form><p>What should the tests cover?</p>
          <ul><li><label><input type="checkbox" name="cover" value="a" checked>A lost connection</label></li>
          <li><label><input type="checkbox" name="cover" value="b">A full disk</label></li></ul>
          <label><input type="checkbox" name="push"> Push when done</label></form>
        """,
        ["What should the tests cover? +: A lost connection (Recommended) | A full disk", "Push when done: Yes | No"]
    ),
    (   // lists, and fields for words of the user's own
        """
        <form><label>Store <select name="s"><option value="">Pick one</option><option selected>SQLite</option>
          <option>Redis</option></select></label>
          <label>Days <select name="d" multiple><option>Mon</option><option selected>Tue</option></select></label>
          <p>How many tries?</p><input type="number" name="tries" value="3">
          <label>Say it <textarea name="w">Upload failed</textarea></label>
          <input type="hidden" name="h" value="1"><input type="submit" name="ok"></form>
        """,
        [
            "Store: SQLite (Recommended) | Redis", "Days +: Mon | Tue (Recommended)",
            "How many tries?: 3 (Recommended)", "Say it: "
        ]
    ),
    (   // a deck of cards, each a yes or no by its own words
        """
        <form><p>Which should I fix?</p><booldeck yes="Fix" no="Ignore"><card name="a"><p>The slot stays taken</p>
          <p>Queue.swift</p></card><card name="b" no="Later"><h2>Out of order</h2></card></booldeck></form>
        """, ["The slot stays taken: Fix | Ignore", "Out of order: Fix | Later"]
    ),
    (   // two groups with no words between them go by their names
        """
        <form><input type=radio name=a value=1><input type=radio name=a value=2>
          <input type=radio name=b value=3></form>
        """,
        ["a: 1 | 2", "b: 3"]
    )
])
func aFormsFieldsAreItsQuestions(html: String, asks: [String]) {
    let questions = AskForm(html: html)?.questions ?? []
    #expect(
        questions.map {
            $0.question + ($0.several ? " +: " : ": ") + $0.options.map(\.label).joined(separator: " | ")
        } == asks)
}

/// What a form explains goes to the chat as Markdown, without the words that ask.
@Test(arguments: [
    (   // a legend asks for its one group; what stands between them explains it
        """
        <form><p>The queue <b>never</b> frees a slot: see <code>Queue.swift</code>,
          line 42.</p><fieldset><legend>Which goes first?</legend><p>The failed one keeps the order.</p>
          <label><input type=radio name=a value=1>Failed</label><label><input type=radio name=a value=2>Next</label>
        </fieldset></form>
        """, "Which goes first?",
        "The queue **never** frees a slot: see `Queue.swift`, line 42.\n\nThe failed one keeps the order."
    ),
    (   // over several groups it is a heading, and a list, a table, code or a picture doesn't ask
        """
        <form><fieldset><legend>Retry</legend><p>Pick a design:</p><ul><li>A: <i>simple</i></li><li>B: fast<ol>
          <li>one</li></ol></li></ul><label><input type=radio name=a value=1>A</label>
          <table><tr><th>Case</th><th>Time</th></tr><tr><td>a|b</td><td>2 s</td></tr></table>
          <pre><code class="language-swift">let a = 1
          let b = 2</code></pre><img src="shots/a b.png" alt="Badge"><input type=text name=b></fieldset></form>
        """, "Pick a design:",
        """
        **Retry**

        - A: *simple*
        - B: fast
           1. one

        | Case | Time |
        | --- | --- |
        | a\\|b | 2 s |

        ```swift
        let a = 1
          let b = 2
        ```

        ![Badge](<shots/a%20b.png>)
        """
    ),
    ("<form>Pick <b>one</b> of them: <label><input type=radio name=a>One</label></form>", "Pick one of them:", "")
])
func whatAFormExplainsIsSaidBesideItsQuestions(html: String, asks: String, about: String) {
    let form = AskForm(html: html)
    #expect(form?.questions.first?.question == asks)
    #expect(form?.about == about)
}

/// A form with a picture that isn't in a file, or with nothing to answer, is the terminal's.
@Test(arguments: [
    "", "Which one?", "<form><p>Which one?</p></form>", "<form><input type=hidden name=a value=1></form>",
    "<form><p>Which?</p><svg><path d=''/></svg><input type=radio name=a value=1></form>",
    "<form><p>Which?</p><img src='data:image/png;base64,AA'><input type=radio name=a value=1></form>"
])
func aFormTheChatCantShowIsLeftToTheTerminal(html: String) {
    #expect(AskForm(html: html) == nil)
    let asked = JSONValue.obj(["tool_name": "ask", "tool_input": .obj(["html": .string(html)])])
    #expect(AskForm.translated(asked) == nil)
}

/// Its question goes on as Claude Code's does; any other hook stays as it came.
@Test func aFormGoesOnAsClaudeCodesQuestions() throws {
    let html = "<form><p>Which?</p><label><input type=radio name=a>One</label></form>"
    let asked = JSONValue.obj([
        "hook_event_name": "PermissionRequest", "tool_name": "ask", "tool_input": .obj(["html": .string(html)])
    ])
    #expect(
        AskForm.translated(asked)
            == .obj([
                "hook_event_name": "PermissionRequest", "tool_name": "AskUserQuestion",
                "tool_input": .obj([
                    "questions": .array([
                        .obj([
                            "question": "Which?", "multiSelect": .bool(false),
                            "options": .array([.obj(["label": "One"])])
                        ])
                    ])
                ])
            ]))
    let command = JSONValue.obj(["tool_name": "Bash", "tool_input": .obj(["command": "ls"])])
    #expect(AskForm.translated(command) == command)
}
