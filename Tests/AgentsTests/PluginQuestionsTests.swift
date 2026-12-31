import Core
import Foundation
import JavaScriptCore
import Testing

@testable import Agents

// What OpenCode and Kilo Code ask, as Kelp's plugins in them tell it, and Kelp's answer on its way back.

/// One of the two plugins with stand-ins for its agent: `log` is what the agent is answered, and `asks` and `said` are
/// its events.
private struct Plugin {
    let js: JSContext, openCode2: Bool

    init(openCode2: Bool) throws {
        self.openCode2 = openCode2
        js = try hookedJS(openCode2 ? Hooks.tuiPluginJS : Hooks.pluginJS)
        js.evaluateScript(
            openCode2
                ? """
                var heard, calls = {}, fails = false, onScreen = [], isNew = false;
                const answered = (words, value) => {
                  log.push(words + " " + JSON.stringify(value));
                  return fails ? Promise.reject(new Error("gone")) : Promise.resolve();
                };
                var stop;
                exported.setup({
                  ui: { router: { current: () => ({ type: "session", sessionID: "a" }) } },
                  client: { session: { interrupt: ({ sessionID }) => answered("interrupt", sessionID) } },
                  keymap: { layer: (make) => { stop = make().commands[0]; } },
                  data: { listen: (then) => { heard = then; }, session: {
                    root: (id) => id === "child" ? "a" : id, get: () => undefined,
                    message: { get: (_, id) =>
                      ({ content: [{ type: "text" }, { id: "call", state: { input: calls[id] } }] }) },
                    permission: { reply: ({ sessionID, requestID, decision }) =>
                      answered([sessionID, requestID].join(" "), decision),
                      list: () => onScreen, invalidate: () => { isNew = true; },
                      sync: (id) => answered("reads again", isNew && id) },
                    form: { reply: ({ formID, answer }, place) => answered(formID + " " + place, answer),
                      cancel: ({ formID }, place) => answered(formID + " " + place, "cancelled") },
                  } },
                });
                const event = (type, data) => heard({ details: { type, data } });
                const permission = (id, action, input, resources, sessionID = "a", more = {}) => {
                  calls["m" + id] = input;
                  const source = { messageID: "m" + id, id: "call" };
                  event("permission.asked", { id, sessionID, action, resources, source, ...more });
                };
                const asks = (id, title, fields, kind = "question") => event("form.created", {
                  form: { id, sessionID: "a", title, fields, metadata: { kind }, location: "here" } });
                const closed = (id, sessionID = "a") => event("permission.replied", { sessionID, requestID: id });
                const works = (sessionID = "a") => event("session.execution.started", { sessionID });
                const ends = (sessionID = "a") => event("session.execution.interrupted", { sessionID });
                const made = (sessionID, title, parentID = "a") =>
                  event("session.created", { sessionID, parentID, title, agent: "general" });
                const says = (delta) =>
                  event("session.text.delta", { sessionID: "a", assistantMessageID: delta, ordinal: 0, delta });
                const next = (sessionID, childID) => event("session.inbox.enqueued", { sessionID, item: childID
                  ? { type: "synthetic", payload: { text: "", metadata: { childID } } } : { type: "user", payload: {} } });
                const goal = (text, sessionID = "a") => event("session.inbox.enqueued", { sessionID, item: {
                  type: "synthetic", payload: { text, metadata: { source: "goal", goalID: "g" } } } });
                """
                : """
                var plugin, fails = false;
                const answered = (words, value) => {
                  log.push(words + " " + JSON.stringify(value));
                  return Promise.resolve(fails ? { error: { name: "NotFound" } } : { data: true });
                };
                exported({ client: {
                  postSessionIdPermissionsPermissionId: ({ path: { id, permissionID }, body: { response } }) =>
                    answered([id, permissionID].join(" "), response),
                  _client: { post: ({ url, path: { requestID }, body }) =>
                    answered(url.replace("{requestID}", requestID), body?.answers) },
                } }).then((made) => { plugin = made; });
                const event = (type, properties) => plugin.event({ event: { type, properties } });
                const permission = (id, permission, metadata, patterns, sessionID = "a", more = {}) =>
                  event("permission.asked", { id, sessionID, permission, metadata, patterns, ...more });
                const asks = (id, _, questions) => event("question.asked", { id, sessionID: "a", questions });
                const closed = (id, sessionID = "a") => event("permission.replied", { sessionID, requestID: id });
                const status = (type) => (sessionID = "a") => event("session.status", { sessionID, status: { type } });
                const works = status("busy"), ends = status("idle");
                const made = (id, title, parentID = "a") => event("session.created",
                  { sessionID: id, info: { id, parentID, title: title + " (@general subagent)", agent: "general" } });
                const says = (delta) => {
                  event("message.part.updated", { sessionID: "a", part: { type: "text", id: delta } });
                  event("message.part.delta", { sessionID: "a", partID: delta, field: "text", delta });
                };
                """)
    }

    func run(_ script: String) { js.evaluateScript(script) }
    func value(_ script: String) -> String? { js.evaluateScript(script).toString() }
    /// The hooks from the one at `index` on that say something of a turn or of an agent it started, each as its
    /// event, who it is about, and the turn's last words.
    func told(from index: Int = 0) -> String? {
        value(
            """
            hooks.slice(\(index)).filter((one) => one.args !== "hook saying").map(({ args, said }) =>
              [args.slice(5), said.agent_id, said.agent_type, said.agent_task, said.last_assistant_message,
                said.open_goal].filter(Boolean).join(" ")).join("; ")
            """)
    }
    /// What the hook at `index` asks, as Kelp reads it.
    func asked(_ index: Int = 0) throws -> JSONValue {
        let said = try #require(value("JSON.stringify(hooks[\(index)].said)"))
        return try #require(SessionHook.notification(of: JSONDecoder().decode(JSONValue.self, from: Data(said.utf8))))
    }
    /// Kelp's answer, as `kelp hook` prints it.
    func answer(_ answer: String, to index: Int = 0) throws {
        let decision = try SessionPermissionWait.decision(answer, offers: nil, input: asked(index)["tool_input"])
        run(
            """
            hooks[\(index)].data("\\n");
            hooks[\(index)].data(JSON.stringify({ hookSpecificOutput: { decision: \(decision) } }));
            hooks[\(index)].close(0);
            """)
    }
}

@Suite struct PluginQuestionsTests {
    /// A permission says what it would do in the words of every other agent's, and Allow and Deny go back.
    @Test(
        arguments: [
            ("bash", #"{ command: "npm test > out.txt" }"#, #"["npm test"]"#, "Allow npm test > out.txt?"),
            ("edit", #"{ filepath: "/p/src/App.swift" }"#, #"["src/App.swift"]"#, "Allow editing src/App.swift?"),
            ("read", "{}", #"["/p/.env"]"#, "Allow reading .env?"),
            ("webfetch", #"{ url: "https://kelp.dev/a" }"#, #"["https://kelp.dev/a"]"#, "Allow fetching kelp.dev?"),
            ("websearch", #"{ query: "kelp" }"#, #"["kelp"]"#, "Allow searching the web for “kelp”?"),
            ("external_directory", "{}", #"["/tmp/*"]"#, "Allow access outside the project: /tmp/*?"),
            ("doom_loop", "{}", #"["bash"]"#, "Allow going on after repeated failures: bash?"),
            ("github_create_issue", "{}", #"["*"]"#, "Allow github_create_issue?")
        ], [true, false])
    func aPermissionIsToldAndAnswered(
        what: (kind: String, input: String, about: String, asks: String), openCode2: Bool
    ) throws {
        let plugin = try Plugin(openCode2: openCode2)
        plugin.run(#"permission("p", "\#(what.kind)", \#(what.input), \#(what.about))"#)
        #expect(plugin.value("hooks[0].args") == "hook waiting --told")
        #expect(Hooks.permissionAsk(try plugin.asked()) == what.asks)
        try plugin.answer("allow")
        plugin.run(#"closed("p"); permission("q", "\#(what.kind)", \#(what.input), \#(what.about))"#)
        #expect(plugin.value("hooks[1].args + hooks[1].said.hook_event_name") == "hook commandPostToolBatch")
        try plugin.answer("deny", to: 2)
        #expect(plugin.value("log.filter((one) => !one.startsWith('killed')).join()") == #"a p "once",a q "reject""#)
        #expect(plugin.js.exception == nil)
    }

    /// Both call it an edit when an agent makes a file or deletes one. What is asked says which it does, from what each
    /// tells of the files.
    @Test(arguments: [
        (true, #"{ path: "/p/new.txt" }"#, #"[{ file: "new.txt", patch: made, status: "added" }]"#, "writing new.txt"),
        (
            true, #"{ path: "/q/a.txt" }"#, #"[{ file: "../q/a.txt", patch: changed, status: "modified" }]"#,
            "editing /q/a.txt"
        ),
        (
            true, #"{ patchText: "" }"#,
            """
            [{ file: "new.txt", patch: made, status: "added" }, { file: "a.txt", patch: changed, status: "modified" },
              { file: "b.txt", patch: gone, status: "deleted" }]
            """, "deleting b.txt, editing a.txt, writing new.txt"
        ),
        (false, #"{ filepath: "/p/new.txt", diff: made }"#, "", "writing new.txt"),
        (false, #"{ filepath: "/p/a.txt", diff: changed }"#, "", "editing a.txt"),
        (false, #"{ filepath: "/p/a.txt", diff: gone }"#, "", "editing a.txt"),   // it is empty then
        (
            false, #"{ filepath: "q/b.txt", files: [{ filePath: "/p/b.txt", patch: gone, type: "delete" }] }"#, "",
            "deleting b.txt"
        ),
        (
            false,
            """
            { filepath: "p/new.txt, p/b.txt", diff: made + gone, files: [
              { filePath: "/p/new.txt", patch: made, type: "add" },
              { filePath: "/p/b.txt", patch: gone, type: "delete" }] }
            """, "", "deleting b.txt, writing new.txt"
        )
    ])
    func anEditSaysWhatItDoesToEachFile(openCode2: Bool, input: String, files: String, asks: String) throws {
        let plugin = try Plugin(openCode2: openCode2), more = openCode2 ? "{ metadata: { files: \(files) } }" : "{}"
        plugin.run(
            """
            {
              const made = "+++ a\\n@@ -0,0 +1,1 @@\\n+one\\n", gone = "+++ b\\n@@ -1,1 +0,0 @@\\n-one\\n",
                changed = "+++ a\\n@@ -1,2 +1,2 @@\\n-one\\n+two\\n";
              permission("p", "edit", \(input), ["a.txt"], "a", \(more));
            }
            """)
        #expect(Hooks.permissionAsk(try plugin.asked()) == "Allow \(asks)?")
        #expect(plugin.js.exception == nil)
    }

    /// A command OpenCode doesn't say whole, and what Kilo lets only its own dialog answer, wait for the terminal.
    @Test(arguments: [
        ("bash", "undefined", "{}", true), ("bash", "{}", "{}", false),
        ("sandbox_escalation", #"{ command: "ls" }"#, "{}", false),
        ("bash", #"{ command: "ls", skillShell: {} }"#, "{}", false),
        ("bash", #"{ command: "ls" }"#, "{ approval: { capabilities: { automatic: false } } }", false)
    ])
    func whatOnlyItsTerminalCanAnswerWaitsThere(kind: String, input: String, more: String, openCode2: Bool) throws {
        let plugin = try Plugin(openCode2: openCode2)
        plugin.run(#"permission("p", "\#(kind)", \#(input), ["ls"], "a", \#(more)); closed("p")"#)
        #expect(plugin.value("hooks.map((one) => one.args).join()") == "hook waiting,hook working")
        #expect(plugin.js.exception == nil)
    }

    /// The agent's own questions are answered in Kelp: one answer, several with a comma in one of them, or the user's
    /// own words.
    @Test(arguments: [true, false]) func itsQuestionsAreAnswered(openCode2: Bool) throws {
        let plugin = try Plugin(openCode2: openCode2)
        let options =
            #"[{ label: "Fast", value: "f" }, { label: "Fast, small", value: "s" }, { label: "Old", value: "o" }]"#
        plugin.run(
            openCode2
                ? """
                asks("q", "Questions", [
                  { key: "q0", title: "Limit", description: "Which limit?", type: "string",
                    options: [{ label: "Three", value: "3" }] },
                  { key: "q1", title: "How?", type: "multiselect", options: \(options) },
                  { key: "Why?", type: "string" }])
                """
                : """
                asks("q", "", [
                  { question: "Which limit?", header: "Limit", options: [{ label: "Three", description: "As now" }] },
                  { question: "How?", options: \(options), multiple: true }, { question: "Why?", options: [] }])
                """)
        let questions = try #require(Hooks.questions(try plugin.asked()))
        #expect(
            questions.map(\.question) == ["Which limit?", "How?", "Why?"]
                && questions.map(\.several) == [false, true, false])
        #expect(questions[1].options.map(\.label) == ["Fast", "Fast, small", "Old"])
        try plugin.answer(
            SessionPermissionWait.encoded([
                "Which limit?": ["Three"], "How?": ["Fast, small", "Old", "by hand"], "Why?": ["It fails, often"]
            ]))
        #expect(
            plugin.value("log.join()")
                == (openCode2
                    ? #"q here {"q0":"3","q1":["s","o","by hand"],"Why?":"It fails, often"}"#
                    : #"/question/q/reply [["Three"],["Fast, small","Old","by hand"],["It fails, often"]]"#))

        plugin.run(
            openCode2 ? #"event("form.replied", { id: "q" })"# : #"event("question.replied", { requestID: "q" })"#)
        plugin.run(
            #"asks("r", "", [{ key: "k", type: "string", question: "Go on?", description: "Go on?", options: [] }])"#)
        try plugin.answer("deny", to: 2)
        #expect(plugin.value("log.at(-1)") == (openCode2 ? #"r here "cancelled""# : "/question/r/reject undefined"))
        #expect(plugin.js.exception == nil)
    }

    /// A form of OpenCode 2's that is no question, or that Kelp's card has no field for, waits for the terminal.
    @Test(arguments: [("[{ key: 'k', type: 'number' }]", "question"), ("[{ key: 'k', type: 'string' }]", "auth")])
    func anotherFormWaitsForTheTerminal(fields: String, kind: String) throws {
        let plugin = try Plugin(openCode2: true)
        plugin.run(#"asks("f", "", \#(fields), "\#(kind)")"#)
        #expect(plugin.value("hooks.map((one) => one.args).join()") == "hook waiting")
    }

    /// Dialogs are told one at a time, a subagent's too, after what was said before them. One answered in the terminal,
    /// or left open by a turn that was stopped, is over.
    @Test(arguments: [true, false]) func aDialogEndsWithItsAnswerOrItsTurn(openCode2: Bool) throws {
        let plugin = try Plugin(openCode2: openCode2)
        plugin.run(#"held = true; works(); permission("p", "bash", { command: "ls" }, [])"#)
        #expect(plugin.value("hooks.map((one) => one.args).join()") == "hook working")
        plugin.run(#"held = false; hooks[0].exit()"#)
        plugin.run(#"event("session.created", { info: { id: "child", parentID: "a" } })"#)
        plugin.run(#"permission("c", "edit", { filepath: "/p/a", path: "/p/a" }, ["a"], "child")"#)
        #expect(plugin.value("hooks.length") == "2")
        plugin.run(#"closed("p")"#)
        #expect(plugin.value("log.join()") == "killed 1")
        #expect(Hooks.permissionAsk(try plugin.asked(2)) == "Allow editing a?")
        plugin.run(#"closed("c", "child"); permission("d", "bash", { command: "pwd" }, [])"#)
        plugin.run("ends()")
        #expect(
            plugin.value("hooks.slice(3).map((one) => one.args).join()")
                == "hook command,hook waiting --told,hook command,hook done")
        #expect(plugin.value("log.join()") == "killed 1,killed 2,killed 4")
        #expect(plugin.js.exception == nil)
    }

    /// A "No" to one of two dialogs ends OpenCode 2's turn, which leaves the other on its screen, in the way of the
    /// next message: it has to ask its server which are open. With none left there is nothing to ask.
    @Test func whatATurnLeavesAskedGoesOffItsScreen() throws {
        let plugin = try Plugin(openCode2: true)
        plugin.run(#"works(); for (const id of ["p", "q"]) permission(id, "bash", { command: id }, [])"#)
        try plugin.answer("deny", to: 1)
        plugin.run(#"closed("p"); log = []; onScreen = ["q"]; ends()"#)
        #expect(plugin.value("log.filter((one) => !one.startsWith('killed')).join()") == #"reads again "a""#)
        plugin.run("log = []; onScreen = []; works(); ends()")
        #expect(plugin.value("log.join()") == "")
        #expect(plugin.js.exception == nil)
    }

    /// A no ends Kilo's turn with nothing but its idle, and that is a stop, unless the agent goes on after it.
    @Test(arguments: [
        ("permission.replied", "reject", "ends()", true), ("permission.replied", "once", "ends()", false),
        ("permission.replied", "reject", #"event("session.idle", { sessionID: "a" })"#, true),   // an older Kilo
        ("question.rejected", "", "ends()", true), ("question.rejected", "", "works(); ends()", false)
    ])
    func aNoEndsKilosTurn(answer: String, reply: String, then: String, isCut: Bool) throws {
        let plugin = try Plugin(openCode2: false)
        plugin.run(#"works(); event("\#(answer)", { sessionID: "a", requestID: "p", reply: "\#(reply)" }); \#(then)"#)
        #expect(plugin.told() == "working; done")
        let said = try JSONDecoder().decode(
            JSONValue.self, from: Data(try #require(plugin.value("JSON.stringify(hooks.at(-1).said)")).utf8))
        #expect((SessionHook.notification(of: said).map(Hooks.cutShort) ?? false) == isCut)
        #expect(plugin.js.exception == nil)
    }

    /// An answer the agent doesn't take leaves its dialog to the terminal.
    @Test(arguments: [true, false]) func anAnswerItDoesNotTakeIsTheTerminals(openCode2: Bool) throws {
        let plugin = try Plugin(openCode2: openCode2)
        plugin.run(#"fails = true; permission("p", "bash", { command: "ls" }, [])"#)
        try plugin.answer("allow")
        plugin.run(#"closed("p")"#)
        #expect(
            plugin.value("hooks.slice(1).map((one) => one.args).join()") == "hook command,hook waiting,hook working")
    }

    /// The agents it starts are named while they work. OpenCode 2 ends its own turn at once, as Kilo does for those in
    /// the background, and the end of each starts it again.
    @Test(arguments: [true, false]) func theAgentsItStartsAreNamedWhileTheyWork(openCode2: Bool) throws {
        let plugin = try Plugin(openCode2: openCode2)
        plugin.run(#"works(); made("b", "Look at the tests"); works("b"); made("c", "Look deeper", "b"); works("c")"#)
        plugin.run(#"made("other", "Elsewhere", "else")"#)
        if openCode2 { plugin.run(#"works("other")"#) }   // a chat of another terminal's
        plugin.run(#"says("Both are at work."); ends()"#)
        #expect(
            plugin.told() == """
                working; subagent b general Look at the tests; subagent c general Look deeper; done Both are at work.
                """)
        plugin.run(#"ends("c"); works(); ends(); ends("b"); works(); says("They pass."); ends()"#)
        #expect(plugin.told(from: 5) == "subagent c; working; done; subagent b; working; done They pass.")
        #expect(plugin.value("hooks[4].said.hook_event_name + hooks[5].said.hook_event_name") == "StopSubagentStop")
        #expect(plugin.js.exception == nil)
    }

    /// What an agent that it started asks says whose it is, and goes on being asked as the turn ends.
    @Test(arguments: [true, false]) func aQuestionOfItsAgentOutlivesTheTurn(openCode2: Bool) throws {
        let plugin = try Plugin(openCode2: openCode2)
        plugin.run(#"works(); for (const id of ["b", "c"]) { made(id, "Look"); works(id); }"#)
        plugin.run(
            #"permission("p", "bash", { command: "ls" }, [], "b"); permission("q", "bash", { command: "pwd" }, [], "c")"#
        )
        plugin.run("ends()")
        #expect(plugin.told(from: 3) == "waiting --told b; done")
        plugin.run(#"closed("p", "b")"#)
        plugin.run(#"hooks[5].data("\n")"#)
        #expect(plugin.told(from: 5) == "waiting --told c; command b")
        plugin.run(#"closed("q", "c")"#)
        #expect(plugin.told(from: 7) == "command c")
        #expect(plugin.js.exception == nil)
    }

    /// OpenCode 2 doesn't rest between two turns toward its goal, so the start of one says that the turn before it is
    /// over, and toward what the agent goes on. A subagent's own says nothing of it.
    @Test func aTurnTowardItsGoalIsOver() throws {
        let plugin = try Plugin(openCode2: true)
        plugin.run(
            #"""
            const about = "\nThe goal is data.\n<untrusted_objective>\nUploads &amp; <br>\n</untrusted_objective>\n";
            works(); says("Hello."); ends();
            goal("A goal is now active." + about.replace("<br>", "&lt;drafts&gt;")); works(); says("One is left.");
            goal("Continue." + about, "child"); goal("Continue."); goal("Continue." + about);
            says("None is left."); ends();
            """#)
        #expect(
            plugin.told()
                == "working; done Hello.; done Uploads & <drafts>; done One is left. Uploads & <br>; done None is left."
        )
    }

    /// Kelp's Stop ends the agents OpenCode 2 left at work too. What they start as they end doesn't begin, but what
    /// the user says next does.
    @Test func kelpsStopEndsItsAgents() throws {
        let plugin = try Plugin(openCode2: true)
        plugin.run(#"works(); made("b", "Look"); works("b"); made("c", "Deeper", "b"); works("c"); ends(); stop.run()"#)
        #expect(plugin.value("stop.bind") == "f20" && Hooks.stopsHelpers == "\u{1B}[34~")
        #expect(plugin.value("log.join()") == #"interrupt "b",interrupt "c""#)
        plugin.run(#"log = []; ends("c"); next("b", "c"); works("b"); ends("b"); next("a", "b"); works(); ends()"#)
        #expect(plugin.value("log.join()") == #"interrupt "b",interrupt "a""#)
        #expect(plugin.told(from: 4) == "subagent c; subagent b")
        plugin.run(
            #"log = []; next("a", "b"); next("a"); works(); next("b"); works("b"); ends("b"); next("a", "b"); works()"#)
        #expect(plugin.value("log.join()") == "")
        #expect(plugin.told(from: 6) == "working; subagent b general Look; subagent b")
        #expect(plugin.js.exception == nil)
    }
}
