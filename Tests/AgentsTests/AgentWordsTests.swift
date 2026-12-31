import Core
import Foundation
import JavaScriptCore
import Testing

@testable import Agents

/// How agents read off the screen word their questions today (Gemini CLI 0.73, Cursor Agent 2026.12.10, Aider 0.86).
@Test(arguments: [
    ("gemini", "Apply this change?\n\n● 1. Allow once\n  2. Allow for this session\n  3. No, suggest changes (esc)"),
    ("gemini", "Ready to start implementation?\n\n● 1. Yes, automatically accept edits\n  2. Yes, manually accept"),
    ("cursor", "Run this command?\n → Run (once) (y)\n   Skip & tell the agent what to do instead (esc or n)"),
    ("cursor", "Write to this file?\n → Proceed (y)\n   Reject & propose changes (esc or n or p)"),
    ("cursor", "Delete this file?\n → Delete (y)\n   Keep (n)"),
    ("aider", "Run shell command? (Y)es/(N)o/(D)on't ask again [Yes]: ")
])
func aQuestionOnScreenIsWaiting(agent: String, screen: String) throws {
    let t0 = Date(timeIntervalSinceReferenceDate: 1000)
    var d = StatusDetector(manifest: try #require(AgentManifest.presets.first { $0.id == agent }))
    d.input(at: t0.addingTimeInterval(-10))
    d.output(screen, at: t0)
    #expect(d.tick(at: t0.addingTimeInterval(4)) == .waiting)
}

/// Each end of an OpenCode 2 turn, as Kelp's plugin tells it: a failed one is no finished one, nor is one the person
/// stopped or answered with a no.
@Test(arguments: [
    ("succeeded", "", "done"), ("interrupted", "user", "done,interrupted"), ("interrupted", "shutdown", "done"),
    ("failed", "", "error")
])
func openCodesTurnEndsAsItSays(event: String, reason: String, hook: String) throws {
    let js = try #require(JSContext())
    js.evaluateScript(
        """
        var said = [], named = [], listener, process = { env: { KELP_SESSION: "s" } };
        function spawn(_, args) { said.push(args[1]);
          return { on: (event, done) => event === "exit" && done(), stdin: { on() {}, end: (json) => {
            const { transcript_path, notification_type } = JSON.parse(json);
            named.push(transcript_path);
            if (notification_type) said.push(notification_type);
          } } }; }
        """)
    js.evaluateScript(
        Hooks.tuiPluginJS.replacing(/import .*;/, with: "").replacing("export default", with: "var plugin ="))
    js.evaluateScript(
        """
        plugin.setup({
          ui: { router: { current: () => ({ type: "session", sessionID: "a" }) } },
          data: { listen: (heard) => { listener = heard; }, session: { root: (id) => id } },
        });
        for (const type of ["started", "\(event)"])
          listener({ details: { type: "session.execution." + type, data: { sessionID: "a", reason: "\(reason)" } } });
        """)
    #expect(js.exception == nil)
    #expect(js.evaluateScript("said.join()").toString() == "working,\(hook)")
    #expect(js.evaluateScript("named.join()").toString() == "a,a")   // the chat it shows
}

/// Kelp's plugin in Kilo and OpenCode 1 names the chat each turn is in, and not a subagent's. Kilo without a network
/// goes on by itself once there is one: it asks nothing meanwhile.
@Test func kilosTurnNamesItsChat() throws {
    let js = try #require(JSContext())
    js.evaluateScript(
        """
        var said = [], process = { env: { KELP_SESSION: "s" } };
        function setTimeout() {}
        function spawn(_, args) { return { on: (event, done) => event === "exit" && done(),
          stdin: { on() {}, end: (json) => said.push(args[1] + " " + JSON.parse(json).transcript_path) } }; }
        """)
    js.evaluateScript(
        Hooks.pluginJS.replacing(/import .*;/, with: "").replacing("export const", with: "var"))
    js.evaluateScript(
        """
        const status = (id, type) => ({ type: "session.status", properties: { sessionID: id, status: { type } } });
        KelpStatus().then(async (plugin) => {
          const child = { type: "session.created", properties: { info: { id: "child", parentID: "a" } } };
          for (const event of [status("a", "busy"), child, status("child", "busy"), status("child", "idle"),
            status("a", "offline"), status("a", "idle"), { type: "session.idle", properties: { sessionID: "a" } },
            status("b", "busy")])
            await plugin.event({ event });
        });
        """)
    #expect(js.exception == nil)
    #expect(
        js.evaluateScript("said.filter((one) => !one.startsWith('subagent')).join()").toString()
            == "working a,done a,working b")
}

/// A turn of Kilo's or OpenCode 1's that failed says why, once, and one the person stopped that it was cut short.
@Test(arguments: [
    ("APIError", "hook done StopFailure No balance"), ("MessageAbortedError", "hook done Stop interrupted")
])
func kilosFailedTurnSaysWhy(error: String, told: String) throws {
    let js = try hookedJS(Hooks.pluginJS)
    js.evaluateScript(
        """
        exported().then((plugin) => {
          const send = (type, more) => plugin.event({ event: { type, properties: { sessionID: "a", ...more } } });
          send("session.status", { status: { type: "busy" } });
          send("session.error", { error: { name: "\(error)", data: { message: "No balance" } } });
          send("session.status", { status: { type: "idle" } });
          send("session.idle");
        });
        """)
    let said = js.evaluateScript(
        """
        hooks.map(({ args, said }) =>
          [args, said.hook_event_name, said.last_assistant_message, said.notification_type].filter(Boolean).join(" "))
        """)
    #expect(js.exception == nil)
    #expect(said?.toArray() as? [String] == ["hook working", told])
}

/// Stand-ins for what a plugin runs `kelp` with: `said` has what each run was told, which ends when `runs` is called.
private func heardWords() throws -> JSContext {
    let js = try #require(JSContext())
    js.evaluateScript(
        """
        var said = [], runs = [], waits = [], listener, process = { env: { KELP_SESSION: "s" } };
        function setTimeout(then) { waits.push(then); }
        function spawn(_, args) { return { on: (event, done) => event === "exit" && runs.push(done),
          stdin: { on() {}, end: (json) => { const m = JSON.parse(json);
            said.push([args[1], m.hook_event_name, m.transcript_path ?? m.message_id, m.index, m.delta]
              .concat(m.over ? "over" : []).join(" "));
          } } }; }
        """)
    return js
}

/// The extension of pi and oh-my-pi passes on the words of the chat's own answers, message by message, and tells when a
/// turn begins, so that what was said before it goes, and in which file: /new goes on in another.
@Test func piPassesOnTheWordsOfAnAnswer() async throws {
    let js = try heardWords()
    js.evaluateScript(
        Hooks.extensionJS.replacing(/import .*;/, with: "").replacing("export default", with: "var extension ="))
    js.evaluateScript(
        """
        const heard = {};
        extension({ on: (event, then) => { heard[event] = then; } });
        const of = (kind) => ({ agent: { kind }, sessionManager: { getSessionFile: () => "/" + kind + ".jsonl" } });
        const main = of("main"), sub = of("sub");
        const piece = (type, delta, ctx, contentIndex = 0) =>
          heard.message_update({ assistantMessageEvent: { type, delta, contentIndex } }, ctx);
        heard.agent_start({}, main);
        heard.agent_start({}, sub); heard.message_start({}, sub); piece("text_delta", "Its", sub);
        heard.message_start({}, main);
        piece("thinking_delta", "Hm", main); piece("thinking_end", undefined, main);
        piece("text_delta", "One ", main, 1); piece("text_delta", "two", main, 1);
        """)
    for next in ["runs", "runs", "runs", "waits", "waits", "runs"] { js.evaluateScript("\(next).shift()()") }
    js.evaluateScript(#"heard.message_start({}, {}); piece("text_delta", "Next", {});"#)   // pi names no agent
    for next in ["runs", "waits", "waits"] { js.evaluateScript("\(next).shift()()") }
    #expect(js.exception == nil)
    let said = js.evaluateScript("said").toArray() as? [String]
    #expect(
        said == [
            "saying UserPromptSubmit /main.jsonl  ", "saying ThoughtDisplay 1 0 0 Hm",
            "saying MessageDisplay 1 1 0 One ", "saying ThoughtDisplay 1 0 1  over",
            "saying MessageDisplay 1 1 1 two", "saying MessageDisplay 2 0 0 Next"
        ])
}

/// The words of an answer go on to the chat as they come: numbered within their message, and those that come while a
/// run is on its way together in the next. A thought's go as such. A subagent's and those of another chat stay out,
/// and those of the summary that the conversation goes on from.
@Test(arguments: [true, false])
func aPluginPassesOnTheWordsOfAnAnswer(openCode2: Bool) throws {
    let js = try heardWords()
    if openCode2 {
        js.evaluateScript(
            Hooks.tuiPluginJS.replacing(/import .*;/, with: "").replacing("export default", with: "var plugin ="))
        js.evaluateScript(
            """
            plugin.setup({
              ui: { router: { current: () => ({ type: "session", sessionID: "a" }) } },
              data: { listen: (heard) => { listener = heard; },
                session: { root: (id) => id === "child" ? "a" : id } },
            });
            const piece = (type) => (sessionID, id, delta) => listener({ details: {
              type: "session." + type + ".delta", data: { sessionID, assistantMessageID: id, ordinal: 0, delta } } });
            var text = piece("text"), thought = piece("reasoning");
            """)
    } else {
        js.evaluateScript(
            Hooks.pluginJS.replacing(/import .*;/, with: "").replacing("export const", with: "var"))
        js.evaluateScript(
            """
            KelpStatus().then((plugin) => {
              const send = (type, properties) => plugin.event({ event: { type, properties } });
              send("session.created", { info: { id: "child", parentID: "a" } });
              const piece = (type) => (sessionID, id, delta) => {
                send("message.part.updated", { sessionID, part: { id: id + " 0", messageID: id, type } });
                send("message.part.delta", { sessionID, partID: id + " 0", field: "text", delta });
              };
              text = piece("text"); thought = piece("reasoning");
              send("message.updated", { sessionID: "a", info: { id: "s", role: "assistant", summary: true } });
              text("a", "s", "It was about");
            });
            var text, thought;
            """)
    }
    js.evaluateScript(
        #"thought("child", "u", "Its"); thought("a", "t", "Hm")"#)
    js.evaluateScript(
        #"text("child", "c", "Its"); text("a", "m", "One "); text("a", "m", "two ")"#
    )
    js.evaluateScript(#"text("a", "m", "three")"#)
    // Of a thought that isn't over there is no more.
    for next in ["runs", "waits"] { js.evaluateScript("\(next).shift()()") }
    #expect(
        js.evaluateScript("said.splice(0).join()").toString()
            == "saying ThoughtDisplay t 0 0 Hm,saying MessageDisplay m 0 0 One ")
    js.evaluateScript("runs.shift()()")
    js.evaluateScript("waits.shift()()")
    js.evaluateScript("runs.shift()()")
    js.evaluateScript("waits.shift()()")   // nothing more to say
    js.evaluateScript(#"text("a", "n", "Next")"#)
    #expect(js.exception == nil)
    #expect(
        js.evaluateScript("said.join()").toString()
            == "saying MessageDisplay m 0 1 two three,saying MessageDisplay n 0 0 Next")
}

/// One of Kelp's scripts (`exported`) with stand-ins for what it runs in: `hooks` are the `kelp hook`s it started,
/// which end at once unless they are `held`, and `log` is what it did.
func hookedJS(_ script: String, in around: String = "") throws -> JSContext {
    let js = try #require(JSContext())
    js.evaluateScript(
        """
        var log = [], hooks = [], process = { env: { KELP_SESSION: "s" }, cwd: () => "/p" }, waits = [], held = false;
        function setTimeout(then) { waits.push(then); }
        function spawn(_, args) {
          const hook = { args: args.join(" "),
            on: (event, then) => { hook[event] = then; if (event === "exit" && !held) then(); },
            kill: () => log.push("killed " + hooks.indexOf(hook)), stdout: { on: (_, then) => { hook.data = then; } },
            stdin: { on() {}, end: (json) => { hook.said = JSON.parse(json); } } };
          hooks.push(hook);
          return hook;
        }
        """)
    js.evaluateScript(around)
    // In a block, as in a module: its names are its own.
    js.evaluateScript(
        "{"
            + script.replacing(/import .*;/, with: "").replacing(
                /export (default|const KelpStatus =)/, with: "var exported =") + "}")
    return js
}

/// oh-my-pi's dialogs go to Kelp one at a time, in the order its terminal shows them, and what Kelp answers goes back
/// to the one it is for. One answered in the terminal ends its hook.
@Test func ohMyPisDialogsAreToldAndAnswered() throws {
    let js = try hookedJS(Hooks.extensionJS)
    js.evaluateScript(
        """
        const heard = {}, main = { resolveToolApproval: (id, answer) => { log.push(id + " " + answer); } };
        exported({ on: (event, then) => { heard[event] = then; },
          sendUserMessage: (words, { deliverAs }) => log.push(deliverAs + " " + words) });
        const approve = (approvalId, toolName, full, more = {}) => heard.tool_approval_requested(
          { approvalId, toolName, answerable: true, prompt: { full, ...more } }, main);
        const answer = (hook, decision) => {
          hook.data(JSON.stringify({ hookSpecificOutput: { decision } }));
          hook.close(0);
        };
        approve("a", "bash", "Allow tool: bash\\nCommand: ls", { shellCommand: "ls", session: "s" })
          .then(() => log.push("opens"));
        approve("b", "edit", "Allow tool: edit\\nFile: x\\nFile: y");
        """)
    func value(_ script: String) -> String? { js.evaluateScript(script).toString() }
    #expect(value("hooks.length + log.join()") == "1")   // the terminal waits for Kelp to know
    js.evaluateScript(#"hooks[0].data("\n")"#)
    #expect(value("log.join()") == "opens")
    #expect(value("hooks[0].args") == "hook waiting --told")
    #expect(value("JSON.stringify([hooks[0].said.tool_name, hooks[0].said.tool_input.command])") == #"["Bash","ls"]"#)
    #expect(value("hooks[0].said.permission_suggestions[0].rules[0].toolName") == "bash")

    // Kelp hears of the next before this one is answered, as it opens at that moment.
    js.evaluateScript(#"answer(hooks[0], { behavior: "allow" })"#)
    #expect(value("log.join()") == "opens" && value("hooks[1].said.tool_input.file_path") == "x, y")
    js.evaluateScript(#"hooks[1].data("\n")"#)
    #expect(value("log.join()") == "opens,a once")
    js.evaluateScript(#"heard.tool_approval_resolved({ approvalId: "a" })"#)
    #expect(value("hooks.length") == "2")

    // A subagent's too, whose words stay out of the chat, and No says no.
    js.evaluateScript(
        """
        heard.tool_approval_requested({ approvalId: "c", toolName: "eval", answerable: true,
          prompt: { full: "Allow tool: eval\\nLanguage: python" } }, { ...main, agent: { kind: "sub" } });
        heard.tool_approval_requested({ approvalId: "d", toolName: "bash", answerable: false, prompt: {} }, main);
        """)
    js.evaluateScript(#"answer(hooks[1], { behavior: "deny" })"#)
    #expect(value("hooks[2].said.tool_name + hooks[2].said.tool_input.details") == "evalLanguage: python")
    js.evaluateScript(#"hooks[2].data("\n")"#)
    #expect(value("log.at(-1) + hooks.length") == "b deny3")

    // Answered in the terminal.
    js.evaluateScript(#"["b", "c"].forEach((approvalId) => heard.tool_approval_resolved({ approvalId }))"#)
    #expect(value("log.slice(4).join()") == "killed 1,killed 2")
    #expect(value("hooks[3].args + hooks[3].said.hook_event_name") == "hook commandPostToolBatch")

    // A form's answers go in as a message; one that nobody answered in time is told again.
    js.evaluateScript(
        """
        log = [];
        heard.tool_execution_start({ toolName: "ask", toolCallId: "q", args: { html: "<form>" } });
        """)
    js.evaluateScript(#"hooks[4].data("\n"); hooks[4].close(0)"#)
    js.evaluateScript("waits.at(-1)()")
    #expect(value("hooks[5].said.tool_input.html") == "<form>")
    js.evaluateScript(
        """
        const updatedInput = { questions: [{ question: "Which?" }, { question: "How?" }],
          answers: { "How?": "slowly", "Which?": "One (Recommended)" } };
        answer(hooks[5], { behavior: "allow", updatedInput });
        """)
    #expect(value("log.join()") == "steer Which?\nOne\n\nHow?\nslowly")

    // A prompt that names no file or command is told in its own words.
    js.evaluateScript(
        """
        heard.tool_execution_end({ toolCallId: "q" });
        approve("e", "edit", "Allow tool: edit\\nEvery file in docs");
        """)
    #expect(
        value(#"hooks.find(({ said }) => said.tool_name === "edit")?.said.tool_input.details"#) == "Every file in docs")
    #expect(js.exception == nil)
}

/// The message with a form's answer would refuse a tool that oh-my-pi asks for at the same time: it waits for that
/// answer. A form that is closed by then has no use for it.
@Test(arguments: [false, true]) func aFormsAnswerWaitsForThePermissionBesideIt(isClosed: Bool) throws {
    let js = try hookedJS(Hooks.extensionJS)
    js.evaluateScript(
        """
        const heard = {}, main = { resolveToolApproval: (id, answer) => { log.push(id + " " + answer); } };
        exported({ on: (event, then) => { heard[event] = then; }, sendUserMessage: (words) => log.push(words) });
        const answer = (hook, decision) => {
          hook.data(JSON.stringify({ hookSpecificOutput: { decision } }));
          hook.close(0);
        };
        const later = () => waits.splice(0).forEach((then) => then());
        heard.tool_execution_start({ toolName: "ask", toolCallId: "q", args: { html: "<form>" } });
        heard.tool_approval_requested(
          { approvalId: "a", toolName: "bash", answerable: true, prompt: { full: "", shellCommand: "ls" } }, main);
        const updatedInput = { questions: [{ question: "Which?" }], answers: { "Which?": "One" } };
        """)
    js.evaluateScript(#"answer(hooks[0], { behavior: "allow", updatedInput })"#)
    for step in [#"hooks[1].data("\n")"#, "later()", "later()"] { js.evaluateScript(step) }
    #expect(js.evaluateScript("log.join() + hooks[1].said.tool_name").toString() == "Bash")   // which is asked now
    js.evaluateScript(#"answer(hooks[1], { behavior: "allow" })"#)
    // A stop ends both, the form a moment later.
    js.evaluateScript(#"heard.tool_approval_resolved({ approvalId: "a" }); later()"#)
    if isClosed { js.evaluateScript(#"heard.tool_execution_end({ toolCallId: "q" })"#) }
    for _ in 0..<2 { js.evaluateScript("later()") }
    #expect(js.exception == nil)
    #expect(
        js.evaluateScript(#"log.filter((one) => !one.startsWith("killed")).join()"#).toString()
            == (isClosed ? "a once" : "a once,One"))
}

/// oh-my-pi's plan is asked as Claude Code's is. Yes keeps the conversation, or shortens one too long to keep; a no is
/// Kelp's to give, with Esc.
@Test(arguments: [
    ("allow", false, "p keep"), ("allow", true, "p compact"), ("deny", false, "")
])
func ohMyPisPlanIsAsked(answer: String, full: Bool, log: String) throws {
    let js = try hookedJS(Hooks.extensionJS)
    js.evaluateScript(
        """
        const heard = {};
        exported({ on: (event, then) => { heard[event] = then; } });
        heard.plan_review_requested(
          { reviewId: "p", options: [{ id: "execute" }, { id: "compact" }, { id: "keep", disabled: \(full) }] },
          { resolvePlanReview: (id, choice) => { log.push(id + " " + choice); return true; } });
        """)
    js.evaluateScript(
        """
        hooks[0].data(JSON.stringify({ hookSpecificOutput: { decision: { behavior: "\(answer)" } } }));
        hooks[0].close(0);
        """)
    #expect(js.evaluateScript("hooks[0].said.tool_name").toString() == PlanAsk.tool)
    #expect(js.evaluateScript("log.join()").toString() == log)
    js.evaluateScript(#"heard.plan_review_resolved({ reviewId: "p" })"#)
    #expect(js.evaluateScript("hooks[1].said.hook_event_name").toString() == "PostToolBatch")
}
