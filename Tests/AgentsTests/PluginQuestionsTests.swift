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
                var heard, calls = {}, fails = false;
                const answered = (words, value) => {
                  log.push(words + " " + JSON.stringify(value));
                  return fails ? Promise.reject(new Error("gone")) : Promise.resolve();
                };
                exported.setup({
                  ui: { router: { current: () => ({ type: "session", sessionID: "a" }) } },
                  data: { listen: (then) => { heard = then; }, session: {
                    root: (id) => id === "child" ? "a" : id,
                    message: { get: (_, id) =>
                      ({ content: [{ type: "text" }, { id: "call", state: { input: calls[id] } }] }) },
                    permission: { reply: ({ sessionID, requestID, decision }) =>
                      answered([sessionID, requestID].join(" "), decision) },
                    form: { reply: ({ formID, answer }, place) => answered(formID + " " + place, answer),
                      cancel: ({ formID }, place) => answered(formID + " " + place, "cancelled") },
                  } },
                });
                const event = (type, data) => heard({ details: { type, data } });
                const permission = (id, action, input, resources, sessionID = "a") => {
                  calls["m" + id] = input;
                  const source = { messageID: "m" + id, id: "call" };
                  event("permission.asked", { id, sessionID, action, resources, source });
                };
                const asks = (id, title, fields, kind = "question") => event("form.created", {
                  form: { id, sessionID: "a", title, fields, metadata: { kind }, location: "here" } });
                const closed = (id, sessionID = "a") => event("permission.replied", { sessionID, requestID: id });
                const works = () => event("session.execution.started", { sessionID: "a" });
                const ends = () => event("session.execution.interrupted", { sessionID: "a" });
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
                const works = () => event("session.status", { sessionID: "a", status: { type: "busy" } });
                const ends = () => event("session.status", { sessionID: "a", status: { type: "idle" } });
                """)
    }

    func run(_ script: String) { js.evaluateScript(script) }
    func value(_ script: String) -> String? { js.evaluateScript(script).toString() }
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

    /// An answer the agent doesn't take leaves its dialog to the terminal.
    @Test(arguments: [true, false]) func anAnswerItDoesNotTakeIsTheTerminals(openCode2: Bool) throws {
        let plugin = try Plugin(openCode2: openCode2)
        plugin.run(#"fails = true; permission("p", "bash", { command: "ls" }, [])"#)
        try plugin.answer("allow")
        plugin.run(#"closed("p")"#)
        #expect(
            plugin.value("hooks.slice(1).map((one) => one.args).join()") == "hook command,hook waiting,hook working")
    }
}
