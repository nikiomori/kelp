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

/// Each end of an OpenCode 2 turn, as Kelp's plugin tells it: a failed one is no finished one.
@Test(arguments: [("succeeded", "done"), ("interrupted", "done"), ("failed", "error")])
func openCodesTurnEndsAsItSays(event: String, hook: String) throws {
    let js = try #require(JSContext())
    js.evaluateScript(
        """
        var said = [], named = [], listener, process = { env: { KELP_SESSION: "s" } };
        function spawn(_, args) { said.push(args[1]);
          return { on: (event, done) => event === "exit" && done(), stdin: { on() {}, end: (json) => named.push(JSON.parse(json).transcript_path) } }; }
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
          listener({ details: { type: "session.execution." + type, data: { sessionID: "a" } } });
        """)
    #expect(js.exception == nil)
    #expect(js.evaluateScript("said.join()").toString() == "working,\(hook)")
    #expect(js.evaluateScript("named.join()").toString() == "a,a")   // the chat it shows
}

/// Kelp's plugin in Kilo and OpenCode 1 names the chat each turn is in, and not a subagent's.
@Test func kilosTurnNamesItsChat() throws {
    let js = try #require(JSContext())
    js.evaluateScript(
        """
        var said = [], process = { env: { KELP_SESSION: "s" } };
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
            status("a", "idle"), { type: "session.idle", properties: { sessionID: "a" } }, status("b", "busy")])
            await plugin.event({ event });
        });
        """)
    #expect(js.exception == nil)
    #expect(js.evaluateScript("said.join()").toString() == "working a,done a,working b")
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
            said.push([args[1], m.hook_event_name, m.message_id, m.index, m.delta].join(" ")); } } }; }
        """)
    return js
}

/// The extension of pi and oh-my-pi passes on the words of the chat's own answers, message by message, and tells when a
/// turn begins, so that what was said before it goes.
@Test func piPassesOnTheWordsOfAnAnswer() async throws {
    let js = try heardWords()
    js.evaluateScript(
        Hooks.extensionJS.replacing(/import .*;/, with: "").replacing("export default", with: "var extension ="))
    js.evaluateScript(
        """
        const heard = {};
        extension({ on: (event, then) => { heard[event] = then; } });
        const main = { agent: { kind: "main" } }, sub = { agent: { kind: "sub" } };
        const piece = (type, delta, ctx, contentIndex = 0) =>
          heard.message_update({ assistantMessageEvent: { type, delta, contentIndex } }, ctx);
        heard.agent_start({}, main);
        heard.agent_start({}, sub); heard.message_start({}, sub); piece("text_delta", "Its", sub);
        heard.message_start({}, main);
        piece("thinking_delta", "Hm", main); piece("text_delta", "One ", main, 1); piece("text_delta", "two", main, 1);
        """)
    for next in ["runs", "runs", "waits"] { js.evaluateScript("\(next).shift()()") }
    js.evaluateScript(#"heard.message_start({}, {}); piece("text_delta", "Next", {});"#)   // pi names no agent
    for next in ["runs", "waits"] { js.evaluateScript("\(next).shift()()") }
    #expect(js.exception == nil)
    let said = js.evaluateScript("said").toArray() as? [String]
    #expect(
        said == [
            "saying UserPromptSubmit   ", "saying MessageDisplay 1 1 0 One ", "saying MessageDisplay 1 1 1 two",
            "saying MessageDisplay 2 0 0 Next"
        ])
}

/// The words of an answer go on to the chat as they come: numbered within their message, and those that come while a
/// run is on its way together in the next. A thought's, a subagent's and those of another chat stay out.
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
                send("message.part.updated", { sessionID, part: { id: id + " 0", type } });
                send("message.part.delta", { sessionID, partID: id + " 0", field: "text", delta });
              };
              text = piece("text"); thought = piece("reasoning");
            });
            var text, thought;
            """)
    }
    js.evaluateScript(
        #"thought("a", "t", "Hm"); text("child", "c", "Its"); text("a", "m", "One "); text("a", "m", "two ")"#)
    js.evaluateScript(#"text("a", "m", "three")"#)
    #expect(js.evaluateScript("said.join()").toString() == "saying MessageDisplay m 0 0 One ")
    js.evaluateScript("runs.shift()()")
    js.evaluateScript("waits.shift()()")
    js.evaluateScript("runs.shift()()")
    js.evaluateScript("waits.shift()()")   // nothing more to say
    js.evaluateScript(#"text("a", "n", "Next")"#)
    #expect(js.exception == nil)
    #expect(
        js.evaluateScript("said.slice(1).join()").toString()
            == "saying MessageDisplay m 0 1 two three,saying MessageDisplay n 0 0 Next")
}
