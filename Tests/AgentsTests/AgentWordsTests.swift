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
