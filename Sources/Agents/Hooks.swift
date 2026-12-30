import Core
import Foundation

// Hooks are the settings and plugin that make an agent report its status to Kelp. This file also reads what a hook
// sends.

public enum Hooks {
    /// One of Claude Code's hooks that Kelp listens to. `here` is what `kelp hook` reports for it in a local session,
    /// and `host` is the command it runs in tmux on a remote project's host. Either is nil where that side doesn't
    /// listen. `wait` is how long the agent waits for the hook locally.
    struct Listen {
        var hook: String
        var matcher: String?
        var here: String?
        var host: String?
        var wait: Int?
        /// The agent goes on without waiting for this hook.
        var aside = false
    }

    /// The hooks Kelp listens to. In a local session, Stop means done, and Notification means waiting (`kelp hook`
    /// drops the notifications that ask nothing). AskUserQuestion, an MCP server's question and a permission dialog
    /// mean waiting until answered (by Kelp's Allow or Deny, `session.permissionWait`, for up to ten minutes). Kelp
    /// also hears each tool as it starts, the end of the tools it acts on (`endsActedOn`), and each batch of tools.
    /// These go to `command`, which uses a Bash call for the command list (`AgentCommand`) and any tool for what it
    /// says of the turn (`State.tool`). Kelp also hears each subagent as it starts and ends, and each compaction.
    /// On a host, each hook writes its own report (`hostSettingsJSON`). The order matters, because within one hook the
    /// first entry that matches comes first.
    static let listens: [Listen] = [
        .init(hook: "Stop", here: "done", host: hostReport("state=done", unless: hostStopUnless, conv: true)),
        .init(hook: "Notification", here: "waiting"),
        .init(hook: "UserPromptSubmit", here: "working", host: hostReport("state=working", conv: true)),
        .init(hook: "StopFailure", here: "done", host: hostReport("state=error", payload: true)),
        .init(
            hook: "PreToolUse", matcher: "AskUserQuestion", here: "waiting",
            host: hostReport("state=blocked:kind=question", payload: true)),
        .init(hook: "PreToolUse", here: "command"),
        .init(hook: "PostToolUse", matcher: "AskUserQuestion", here: "working", host: hostReport("state=working")),
        .init(hook: "PostToolUse", matcher: endsActedOn, here: "command"),
        .init(hook: "PostToolUseFailure", matcher: commandTools, here: "command"),
        // A tool's end isn't the end of a dialog, because another tool in its batch may still be asking, or the tool
        // that ended was a subagent's.
        .init(hook: "PostToolBatch", here: "command", host: hostReport("state=working", unless: hostSubagentsOwn)),
        .init(
            hook: "PermissionRequest", here: "waiting",
            host: hostReport("state=blocked:kind=permission", payload: true),
            wait: 610),
        .init(hook: "Elicitation", here: "waiting", host: hostReport("state=blocked:kind=question")),
        .init(hook: "ElicitationResult", here: "working", host: hostReport("state=working")),
        .init(
            hook: "SubagentStart", here: "subagent",
            host: hostSubagent(
                #""state=working:id=$(f agent_id):title=$(printf %s "$(f agent_type)"|base64|tr -d '\n')""#)),
        .init(hook: "SubagentStop", here: "subagent", host: hostSubagent(#""state=clear:id=$(f agent_id)""#)),
        // Each few lines of an answer as they are shown, for the chat view: the agent's file has them only once the
        // message is over, and at times once the command after it is.
        .init(hook: "MessageDisplay", here: "saying", aside: true),
        .init(hook: "PreCompact", here: "compacting"),
        .init(hook: "SessionStart", matcher: "compact", here: "compacted")
    ]

    /// The tools whose end `kelp hook command` acts on: a command, for the command list (`AgentCommand`: Bash, Droid's
    /// Execute); a changed file (`SessionHook.edited`); a published page (`Artifacts.published`); and a worktree
    /// entered or left (the hook's `cwd`). The end of any other tool (Read, Grep, WebFetch, a subagent's Task) told
    /// Kelp nothing it uses, and each one cost a shell and a `kelp` run. The pattern is anchored, because Claude Code
    /// treats a matcher with more than names and `|` as a regex.
    static let endsActedOn =
        "^(Bash|Execute|Edit|Write|MultiEdit|NotebookEdit|EnterWorktree|ExitWorktree)$|^mcp__.*("
        + (Artifacts.publishers + ["claude-artifacts__upload_asset"]).joined(separator: "|") + ")$|^("
        + Artifacts.codexPublishers.keys.sorted().joined(separator: "|") + ")$"
    /// The end of a failed tool is read only for a command (`AgentCommand`).
    static let commandTools = "^(Bash|Execute)$"

    /// Returns a Claude-style settings file with the local side of `listens`, or of `toldOnly`. `kelp` must be on PATH
    /// in the session.
    public static func settingsJSON(menuFollows: Bool = false) throws -> String {
        try settings(
            (menuFollows ? toldOnly : listens).compactMap { l in l.here.map { (l, "kelp hook \($0)", l.wait) } })
    }

    /// Builds `{"hooks": {<hook>: [{"matcher", "hooks": [{"type": "command", "command", "timeout"}]}]}}`, in the order
    /// of `listens`.
    private static func settings(_ commands: [(Listen, String, Int?)]) throws -> String {
        var hooks: [String: JSONValue] = [:]
        for (listen, command, wait) in commands {
            var run: [String: JSONValue] = ["type": "command", "command": .string(command)]
            if let wait { run["timeout"] = .int(wait) }
            if listen.aside { run["async"] = .bool(true) }
            var entry: [String: JSONValue] = ["hooks": .array([.object(run)])]
            if let matcher = listen.matcher { entry["matcher"] = .string(matcher) }
            hooks[listen.hook] = .array((hooks[listen.hook]?.array ?? []) + [.object(entry)])
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(JSONValue.object(["hooks": .object(hooks)])), as: UTF8.self)
    }

    /// Builds a hook's command on a host (`hostSettingsJSON`, `CodexHooks.hostEvents`). The command writes the report
    /// into the tmux session's option and, through tmux, to the agent's tty. `unless` is shell code that exits first
    /// when the report doesn't apply, and code that reads the payload keeps it in `p`. With `payload`, the hook's input
    /// goes along too (`hook=`, its JSON in base64), so Kelp can say what a dialog asks or why a turn failed, as a
    /// local hook does. When the input is too long for one report, only the tool and its file go. With `conv`, the
    /// report names the hook's conversation (`conv=`), which /clear or /resume changes.
    public static func hostReport(_ report: String, unless: String = "", payload: Bool = false, conv: Bool = false)
        -> String
    {
        guard payload || conv else {
            return hostStart + unless + "r='\(report)';tmux set-option -q \(RemoteHost.statusOption) \"$r\";" + hostSend
        }
        var script = hostStart + (unless.contains("p=$(") ? unless : unless + "p=$(cat);") + hostField
        var fields = report
        if payload {
            script +=
                #"h=$(printf %s "$p"|base64|tr -d '\n');[ ${#h} -le 2700 ]||h=$(printf '{"tool_name":"%s","tool_input":"#
                + #"{"file_path":"%s"}}' "$(f tool_name)" "$(f file_path)"|base64|tr -d '\n');"#
            fields += ":hook=$h"
        }
        if conv { fields += ":conv=$(f session_id)" }
        return script + "r=\"\(fields)\";tmux set-option -q \(RemoteHost.statusOption) \"$r\";" + hostSend
    }
    /// Defines `f key`, which prints a string field of the payload in `p`.
    static let hostField = #"f(){ printf %s "$p"|sed -n "s/.*\"$1\": *\"\([^\"]*\)\".*/\1/p";};"#
    static let hostStart = #"[ -n "$TMUX" ]||exit 0;"#
    static let hostSend = #"printf '\033Ptmux;\033\033]7501;%s\007\033\\' "$r">/dev/$(ps -o tty= -p $PPID|tr -d ' ')"#
    /// A Stop while work that will wake the agent is still going isn't the end of the turn (`TurnEnd`). JSON escapes
    /// the quotes in a reply, so a reply that quotes these patterns can't pass for them.
    static let hostStopUnless =
        #"p=$(tr -d ' ');case "$p" in *'"type":"subagent"'*|*'"type":"workflow"'*|*'"type":"teammate"'*)exit;;esac;"#
    /// A subagent's tools don't act for the main agent, so their hooks report nothing for it.
    static let hostSubagentsOwn = #"p=$(cat);case "$p" in *'"agent_id"'*)exit;;esac;"#

    /// Builds a subagent's report, which goes on a line of its own. Its title is `agent_type`, the one thing the hook
    /// knows about the subagent.
    static func hostSubagent(_ report: String) -> String {
        hostStart + "p=$(cat);" + hostField + "r=\(report);" + hostSend
    }

    /// Claude-style settings for an agent in tmux on a remote project's host, passed on its command line. They hold the
    /// host side of `listens`. There's no `kelp` on the host, and tmux swallows the OSC 7501 that an agent writes. So
    /// each hook writes the report itself, wrapped so that tmux lets it through, to the tty of the agent that ran it,
    /// because a hook has no tty of its own. A report also stays in a tmux option for whichever connection comes next
    /// (`RemoteHost.command(_:inTmux:)`). Outside tmux the hooks do nothing, because there the agent answers the
    /// terminal's probe and reports for itself.
    public static func hostSettingsJSON() throws -> String {
        try settings(listens.compactMap { l in l.host.map { (l, $0, nil) } })
    }

    /// The host's hooks for an agent in a project's dev container (`DevContainer`). There is no tmux there, so each
    /// hook writes its report straight to the agent's terminal, which `docker exec -t` passes through to Kelp. The hook
    /// finds the agent's tty in /proc, because a slim image may have no ps.
    public static func containerSettingsJSON() throws -> String {
        try settings(listens.compactMap { l in l.host.map { (l, inContainer($0), nil) } })
    }
    static func inContainer(_ host: String) -> String {
        host.replacingOccurrences(of: hostStart, with: "")
            .replacingOccurrences(of: "tmux set-option -q \(RemoteHost.statusOption) \"$r\";", with: "")
            .replacingOccurrences(of: hostSend, with: containerSend)
    }
    static let containerSend =
        #"t=$(readlink /proc/$PPID/fd/0 2>/dev/null)||t=/dev/$(ps -o tty= -p $PPID|tr -d ' ');"#
        + #"printf '\033]7501;%s\007' "$r">"$t""#

    /// Notifications that ask the user nothing, by Claude Code's `notification_type`. They are the "waiting for your
    /// input" that it repeats a minute after a turn ends (Qwen Code too), a login that went through, a background agent
    /// that finished, a push Claude sent, computer use starting or ending, a resume after a plan limit, a refusal
    /// fallback, a keychain that failed, a plugin's notification, and an MCP server's question that was answered or
    /// declined. Any other type, or none, is a permission or a question.
    static let informational: Set<String> = [
        "idle_prompt", "auth_success", "agent_completed", "push_notification", "computer_use_enter",
        "computer_use_exit",
        "quota_auto_resume_fired", "quota_auto_resume_stale", "quota_auto_resume_disabled", "model_refusal_fallback",
        "auth_storage_failure", "plugin_notification", "elicitation_complete", "elicitation_response"
    ]
    public static func isInformational(_ payload: JSONValue) -> Bool {
        payload["notification_type"]?.string.map(informational.contains) == true || atPrompt(payload)
    }

    /// The agent says it has been sitting at its prompt.
    public static func atPrompt(_ payload: JSONValue) -> Bool {
        payload["notification_type"]?.string == "idle_prompt"
            || payload["message"]?.string?.hasPrefix("Claude is waiting for your input") == true
    }

    /// Returns what a StopFailure says ended the turn (an overloaded API, a lost login). It becomes the row's error,
    /// unless it's a plan limit. Qwen Code has it in brackets. Claude Code's stays as its conversation has it.
    public static func failure(_ payload: JSONValue) -> String? {
        guard payload["notification_type"]?.string == "stop_failure" else { return nil }
        let words = payload["message"]?.string ?? ""
        return words.hasPrefix("[") ? ProviderError.words(words) : words
    }

    /// Whether a StopFailure passes by itself: the API overloaded or failing, or a dropped connection. A login, a bill
    /// or a request the API refused doesn't pass, and a "continue" only repeats it. The agent has already retried for a
    /// while by then.
    public static func passes(_ payload: JSONValue) -> Bool {
        guard payload["notification_type"]?.string == "stop_failure" else { return false }
        switch payload["error"]?.string {
        case "overloaded", "server_error", "rate_limit": return true
        case "unknown":
            let text = payload["message"]?.string?.lowercased() ?? ""
            return text.contains("connection") || text.contains("timed out")
        default: return false
        }
    }

    /// Returns the plan limit that a StopFailure says ended the turn. Only a StopFailure counts, because the same words
    /// in a reply or a file stop nothing.
    public static func limitHit(_ payload: JSONValue) -> LimitScreens.Reading? {
        guard payload["notification_type"]?.string == "stop_failure", let text = payload["message"]?.string else {
            return nil
        }
        return LimitScreens.parse(text).first { $0.percent >= 100 }
    }

    /// The Kilo Code and OpenCode plugin (`HookTransport.pluginDir`): busy means working, and idle means done. Kilo's
    /// "offline" is still work: it goes on by itself once there is a network (`FailingRequest` tells it). What it asks
    /// goes to Kelp whole, and Kelp's answer back (`questions`). A subagent's session (one with a parent) says nothing
    /// of the turn: it is one of the `helpers`, and asks in the chat's terminal. The `kelp hook` runs happen one after
    /// another, so they arrive in order.
    /// Limit: Kelp's Stop doesn't end Kilo's agents in the background, which only its own list of them does.
    public static let pluginJS = """
        // Kelp's status hooks, for Kelp's sessions only (written by Kelp; changes are overwritten).
        import { spawn } from "node:child_process";
        import { readFileSync, writeFileSync } from "node:fs";
        let refused = false;   // the person's no, which ends the turn with an idle like any other
        const children = new Map(), texts = new Set();
        \(reporter(skip: "state === last && chat === lastChat"))
        \(asking)
        \(questions)
        \(helpers)
        \(tuning(.kilo))
        \(tuningMessages)
        // A turn that failed is over in its error's words, and the idle after it says no more.
        const failed = (error) => {
          if (!error || error.name === "MessageAbortedError") return report("done", error && cutShort);
          [last, lastChat] = ["done", chat];
          run("done", { transcript_path: chat, hook_event_name: "StopFailure",
            last_assistant_message: error.data?.message ?? error.name });
        };
        // Kilo takes the answer to some only from its own dialog: a command out of its sandbox, a skill's.
        const own = ({ permission, metadata, approval }) => permission === "sandbox_escalation" ||
          metadata?.skillShell || metadata?.sandboxEscalation || approval?.capabilities?.automatic === false;
        export const KelpStatus = async ({ client } = {}) => ({
          ...tunes(client),
          event: async ({ event }) => {
            if (!process.env.KELP_SESSION) return;
            const p = event?.properties ?? {}, id = p.id, sessionID = p.sessionID;
            switch (event?.type) {
              case "permission.asked":
                if (own(p)) return report("waiting");
                return permit(id, sessionID, p.permission, p.metadata ?? {}, p.patterns ?? [], (response) =>
                  client.postSessionIdPermissionsPermissionId(
                    { path: { id: sessionID, permissionID: id }, body: { response } }));
              case "question.asked": {
                const several = p.questions.map((one) => ({ ...one, multiSelect: !!one.multiple }));
                const answer = (how, body) => client._client.post({
                  url: `/question/{requestID}/${how}`, path: { requestID: id }, body,
                  headers: { "Content-Type": "application/json" },
                });
                return question(
                  id, sessionID, several, (answers) => answer("reply", { answers }), () => answer("reject"));
              }
              case "permission.replied": case "question.replied": case "question.rejected":
                refused = p.reply === "reject" || event.type === "question.rejected";
                return asked.has(p.requestID) ? over(p.requestID) : report("working");
            }
            if (event?.type === "session.error" || p.status?.type === "idle") ended(sessionID);
            if (p.info?.parentID) children.set(p.info.id, p.info);
            const child = children.get(p.sessionID ?? p.info?.id);
            if (child) {
              // Its title is "Look at the tests (@general subagent)".
              const task = child.title?.replace(/ \\(@\\S+ subagent\\)$/, "");
              if (p.status?.type === "busy") started(child.id, child.agent, task);
              if (p.status?.type === "idle") stopped(child.id);
              return;
            }
            if (p.sessionID && event?.type?.startsWith("session.")) chat = p.sessionID;
            switch (event?.type) {
              case "session.status":
                if (p.status?.type === "busy") { refused = false; report("working"); }
                if (p.status?.type === "idle") report("done", refused && cutShort);   // newer versions send only this
                break;
              case "session.idle": report("done", refused && cutShort); break;
              case "session.error": failed(p.error); break;
              // A thought's pieces come the same way, so the parts that are words are kept by their id.
              case "message.part.updated": if (p.part?.type === "text") texts.add(p.part.id); break;
              case "message.part.delta": if (texts.has(p.partID) && p.field === "text") say(p.partID, p.delta); break;
            }
          },
        });

        """

    /// OpenCode 2's hooks, as a plugin of its terminal UI, because the UI's process belongs to the session. Its server
    /// may be shared by every terminal and started with the first terminal's environment. Only the session the terminal
    /// shows counts, and the agents it started (`helpers`), because the server sends every terminal's events. Their
    /// runs go on after its own, which the end of each starts again. A no ends its turn as a stop does, by the "user".
    public static let tuiPluginJS = """
        // Kelp's status hooks, for Kelp's sessions only (written by Kelp; changes are overwritten).
        import { spawn } from "node:child_process";
        import { readFileSync, watch, writeFileSync } from "node:fs";
        \(reporter(skip: "state === last && chat === lastChat"))
        \(asking)
        \(questions)
        \(helpers)
        \(tuning(.opencode))
        \(tuningTUI)
        // The call that needs the permission says what it would do, as in OpenCode's own dialog.
        const permission = ({ session }, { id: requestID, sessionID, action, resources = [], source }) => {
          const call = session.message.get(sessionID, source?.messageID)?.content?.find((one) => one.id === source.id);
          return permit(requestID, sessionID, action, call?.state?.input ?? {}, resources, (decision) =>
            session.permission.reply({ sessionID, requestID, decision }));
        };
        const form = ({ session }, { id: formID, sessionID, fields = [], metadata, location }) => {
          const known = fields.every(({ type, when }) => ["string", "multiselect"].includes(type) && !when);
          if (metadata?.kind !== "question" || !known) return report("waiting");
          const label = (one) => one.label ?? one.value;
          return question(formID, sessionID, fields.map(({ key, title, description, type, options = [] }) => ({
            question: description ?? title ?? key, header: title, multiSelect: type === "multiselect",
            options: options.map((one) => ({ label: label(one), description: one.description })),
          })), (answers) => session.form.reply({ sessionID, formID, answer: Object.fromEntries(
            fields.map(({ key, type, options = [] }, index) => {
              const all = answers[index].map((said) => options.find((one) => label(one) === said)?.value ?? said);
              return [key, type === "multiselect" ? all : all[0]];
            })) }, location), () => session.form.cancel({ sessionID, formID }, location));
        };
        export default {
          id: "kelp.status",
          setup(api) {
            if (!process.env.KELP_SESSION) return;
            const offers = tunes(api);
            const made = new Map();   // the subagents' sessions, which its own list has only later
            const root = (id) => made.has(id) ? root(made.get(id).parentID) : api.data.session.root(id);
            // Esc ends only the turn, so this key of Kelp's Stop ends the agents at work too. The end of each starts
            // the one that sent it all the same, which is ended as it starts.
            const cut = new Set(), woken = new Set();
            const interrupt = (sessionID) => api.client.session.interrupt({ sessionID }).catch(() => {});
            api.keymap?.layer?.(() => ({ mode: "global", commands: [{
              id: "kelp.stop", title: "Stop the subagents", bind: "f20",
              run: () => { for (const id of helpers) { cut.add(id); interrupt(id); } },
            }] }));
            return api.data.listen(({ details: event }) => {
              if (/^(model|agent)\\.updated$/.test(event?.type)) offers();
              const route = api.ui.router.current(), d = event?.data ?? {}, answered = d.requestID ?? d.id;
              if (/\\.(replied|rejected|cancelled)$/.test(event?.type) && asked.has(answered)) return over(answered);
              if (event?.type === "session.created" && d.parentID) made.set(d.sessionID, d);
              if (/^session\\.execution\\.(succeeded|interrupted|failed)$/.test(event?.type)) {
                ended(d.sessionID);
                stopped(d.sessionID);
              }
              const id = d.form?.sessionID ?? d.sessionID;
              if (route?.type !== "session" || !id) return;
              const shown = root(route.sessionID), own = id === shown;
              if (!own && root(id) !== shown) return;
              chat = shown;
              switch (event.type) {
                case "session.inbox.enqueued":   // what it goes on for next
                  if (cut.has(d.item?.payload?.metadata?.childID)) {
                    woken.add(id);
                  } else {
                    woken.delete(id);
                    cut.delete(id);
                  }
                  break;
                case "session.execution.started": {
                  if (woken.delete(id)) return interrupt(id);
                  if (own) return report("working");
                  const { agent, title } = made.get(id) ?? api.data.session.get(id) ?? {};
                  return started(id, agent, title);
                }
                case "session.execution.succeeded": if (own) report("done"); break;
                case "session.execution.interrupted": if (own) report("done", d.reason === "user" && cutShort); break;
                case "session.execution.failed": if (own) report("error"); break;
                case "permission.asked": permission(api.data, d); break;
                case "form.created": form(api.data, d.form); break;
                case "permission.replied": case "permission.rejected": case "form.replied": case "form.cancelled":
                  report("working"); break;
                case "session.text.delta": if (own) say(`${d.assistantMessageID} ${d.ordinal}`, d.delta); break;
              }
            });
          },
        };

        """

    /// Writes the config dir for `HookTransport.pluginDir`: the plugin, and OpenCode 2's plugin in `tuiPlugin(in:)`.
    public static func writePlugin(dir: URL) throws {
        let plugin = plugin(in: dir), tui = tuiPlugin(in: dir)
        try Paths.ensure(plugin.deletingLastPathComponent())
        try Paths.ensure(tui)
        try pluginJS.write(to: plugin, atomically: true, encoding: .utf8)
        try tuiPluginJS.write(to: tui.appendingPathComponent("tui.js"), atomically: true, encoding: .utf8)
    }
    public static func plugin(in dir: URL) -> URL { dir.appendingPathComponent("plugin/kelp.js") }

    /// OpenCode 2 loads a folder's `tui.js` as a plugin of its terminal UI (not `index.js` or `server.js`, which would
    /// be its server's).
    public static func tuiPlugin(in dir: URL) -> URL { dir.appendingPathComponent("tui") }
}
