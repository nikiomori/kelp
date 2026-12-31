import Core
import Foundation

extension Hooks {
    /// The extension of pi and oh-my-pi, which report their state themselves (OSC 7501). It brings the words of an
    /// answer, and oh-my-pi's questions, approvals and plans with their answers, which Kelp may give back through the
    /// hook that waits (`SessionPermissionWait`). A subagent of oh-my-pi's runs in the same process: its words are no
    /// part of the chat, but its tools are approved in the chat's terminal.
    public static let extensionJS = """
        // Brings the words of an answer, and what the agent asks, to Kelp (written by Kelp; changes are overwritten).
        import { spawn } from "node:child_process";
        \(reporter(skip: "true"))
        \(asking)
        const kinds = { bash: "Bash", edit: "Edit", write: "Write", read: "Read" };
        export default (pi) => {
          let count = 0;
          const own = (ctx) => ctx?.agent?.kind !== "sub";
          // /new goes on in another file, which is there once something was said.
          pi.on("agent_start", (_, ctx) => {
            const transcript_path = ctx?.sessionManager?.getSessionFile?.();
            if (own(ctx)) run("saying", { hook_event_name: "UserPromptSubmit", transcript_path });
          });
          pi.on("message_start", (_, ctx) => { if (own(ctx)) count++; });
          pi.on("message_update", ({ assistantMessageEvent: piece }, ctx) => {
            if (!own(ctx)) return;
            const id = `${count} ${piece?.contentIndex}`;
            if (piece?.type === "text_delta") say(id, piece.delta);
            if (piece?.type === "thinking_delta") think(id, piece.delta);
            if (piece?.type === "thinking_end") think(id, "", true);
          });
          pi.on("tool_execution_start", ({ toolName, toolCallId: id, args }) => {
            if (toolName !== "ask" || !args?.html) return;
            // A message closes the form, and the agent goes on with what it says (`AskForm`). It would refuse a tool
            // that asks beside it too, so it waits until that was answered.
            return ask(id, { tool_name: "ask", tool_input: args }, ({ updatedInput: { questions, answers } }) => {
              const all = questions.map(({ question }) => [question, answers[question]]);
              const words = all.length > 1 ? all.map((one) => one.join("\\n")).join("\\n\\n") : all[0][1];
              const say = (isAlone) => {
                if (!asked.has(id)) return;   // answered in the terminal, or the turn was stopped
                const isBeside = [...asked.values()].some(({ what }) => what.tool_name !== "ask");
                if (isBeside || !isAlone) return setTimeout(() => say(!isBeside), 200);
                pi.sendUserMessage(words.replaceAll(" (Recommended)", ""), { deliverAs: "steer" });
              };
              say(true);
            });
          });
          pi.on("tool_execution_end", ({ toolCallId }) => over(toolCallId));
          pi.on("tool_approval_requested", ({ approvalId: id, toolName, answerable, prompt }, ctx) => {
            if (!answerable) return;   // only its terminal may answer
            const { full, shellCommand: command, session } = prompt;
            const files = [...full.matchAll(/^(?:File|Path): (.*)$/gm)].map((line) => line[1]);
            return ask(id, {
              // One that names no file or command is told in the prompt's own words.
              tool_name: (command || files.length) && kinds[toolName] || toolName,
              tool_input: {
                command, file_path: (toolName === "edit" ? files : files.slice(0, 1)).join(", "),
                details: full.split("\\n").slice(1).join("\\n"),
              },
              permission_suggestions: session && [{ type: "addRules", behavior: "allow", rules: [{ toolName }] }],
            }, ({ behavior, updatedPermissions }) => ctx.resolveToolApproval(
              id, behavior !== "allow" ? "deny" : updatedPermissions ? "session" : "once"));
          });
          pi.on("tool_approval_resolved", ({ approvalId }) => over(approvalId));
          // Its first choice clears the conversation before the work starts. A no closes the review (`SessionChoose`).
          pi.on("plan_review_requested", ({ reviewId: id, options }, ctx) =>
            ask(id, { tool_name: "\(PlanAsk.tool)" }, ({ behavior }) => {
              const keep = options.some((one) => one.id === "keep" && !one.disabled);
              if (behavior === "allow") ctx.resolvePlanReview(id, keep ? "keep" : "compact");
            }));
          pi.on("plan_review_resolved", ({ reviewId }) => over(reviewId));
          pi.on("session_shutdown", (_, ctx) => {
            if (!own(ctx)) return;
            for (const { hook } of asked.values()) hook?.kill();
            asked.clear();
          });
        };

        """

    /// The plugins' `report(state)`: it runs `kelp hook state` for each new state, one run after another, unless
    /// `skip`, and names the chat shown (`chat`). `say(message, words)` brings the words an answer goes on with, for
    /// the chat view: those that come while a run is on its way go together in the next one. The last message's go
    /// with the turn's end as well: they may ask the user something. `think(thought, words, over)` does the same for
    /// what the agent thinks, and says when that is over.
    static func reporter(skip: String) -> String {
        """
        let last, chat, lastChat, queue = Promise.resolve();
        const cutShort = { notification_type: "interrupted" };
        const report = (state, more) => {
          if (\(skip)) return;
          last = state;
          lastChat = chat;
          const end = state === "done" && { hook_event_name: "Stop", last_assistant_message: spoken };
          run(state, { transcript_path: chat, ...end, ...more });
          if (end) spoken = "";
        };
        const run = (state, said) => queue = queue.then(() => new Promise((done) => {
          const c = spawn("kelp", ["hook", state], { stdio: ["pipe", "ignore", "ignore"] });
          c.on("exit", done); c.on("error", done);
          c.stdin.on("error", () => {});   // it ended before it read
          c.stdin.end(JSON.stringify(said));
        }));
        const teller = (hook_event_name) => {
          let message, index = 0, words = "", isOver, sending = false;
          const send = () => {
            sending = words !== "" || isOver;
            if (!sending) return;
            const said = { hook_event_name, message_id: message, index: index++, delta: words, over: isOver };
            [words, isOver] = ["", undefined];
            run("saying", said).then(() => setTimeout(send, 150));
          };
          return (id, more, ends) => {
            if (!process.env.KELP_SESSION) return;
            if (id !== message) [message, index, words] = [id, 0, ""];
            words += more;
            isOver = ends;
            if (!sending) send();
          };
        };
        const speak = teller("MessageDisplay"), think = teller("ThoughtDisplay");
        let spoken = "", speaks;
        const say = (id, more) => {
          if (id !== speaks) [speaks, spoken] = [id, ""];
          spoken += more;
          speak(id, more);
        };
        """
    }

    /// `ask(id, what, answer)` tells Kelp what the agent asks, and `over(id)` that it asks no more. The terminal shows
    /// one dialog at a time, and Kelp hears of that one, before it opens where the agent waits for `ask`: `kelp hook`
    /// prints a line then and waits for the answer given in Kelp.
    static let asking = """
        const asked = new Map();
        const ask = (id, what, answer) => {
          if (!process.env.KELP_SESSION || asked.has(id)) return;
          asked.set(id, { what, answer });
          if (asked.size === 1) return tell(id);
        };
        const over = async (id) => {
          const one = asked.get(id);
          if (!asked.delete(id)) return;
          one.hook?.kill();
          const { agent_id } = one.what;
          const asks = () => [...asked.values()].some(({ what }) => what.agent_id === agent_id);
          const isLast = !asks();
          if (asked.size) await tell(asked.keys().next().value);
          // One that never opened has no other end. The last of several that end together tells it for all.
          if (isLast && !asks()) run("command", { hook_event_name: "PostToolBatch", agent_id });
        };
        const tell = (id) => new Promise((told) => {
          setTimeout(told, 1000);   // the terminal doesn't wait for a Kelp that is busy
          queue.then(() => open(id, told));   // what was said before would end the question if it came after
        });
        const open = (id, told) => {
          const one = asked.get(id);
          if (!one || one.hook) return told();
          let out = "";
          const c = one.hook = spawn("kelp", ["hook", "waiting", "--told"], { stdio: ["pipe", "pipe", "ignore"] });
          c.stdout.on("data", (piece) => { out += piece; told(); });
          c.on("error", told);
          c.on("close", async (code) => {
            told();
            if (out.trim()) {
              const { decision } = JSON.parse(out).hookSpecificOutput, all = [...asked.keys()];
              const next = all[all.indexOf(id) + 1];
              // The next dialog opens the moment this one is answered. "This Session" may answer it too.
              if (next && !decision.updatedPermissions) await tell(next);
              if (asked.has(id)) one.answer(decision);
            } else if (out || code) {   // no answer for ten minutes, or Kelp started again
              setTimeout(() => { delete one.hook; tell(id); }, 5000);
            }
          });
          c.stdin.on("error", () => {});
          c.stdin.end(JSON.stringify({ hook_event_name: "PermissionRequest", cwd: process.cwd(), ...one.what }));
        };
        """

    /// What OpenCode's and Kilo Code's plugins ask with, in the words of Claude Code's hooks, which Kelp's cards read:
    /// `permit` for a permission and `question` for the agent's own questions. Each takes what gives the answer back.
    /// When that fails, only the terminal can answer. `ended` is for a turn that ends with its question open.
    /// Limit: Allow and Deny only. Their "always" is no "this session": OpenCode 2 keeps it for the project, and Kilo
    /// writes it into the user's own settings.
    static let questions = """
        const kinds = {
          bash: "Bash", shell: "Bash", edit: "apply_patch", write: "Write", read: "Read", webfetch: "WebFetch",
          websearch: "WebSearch", external_directory: "access outside the project",
          doom_loop: "going on after repeated failures", task: "a subagent", subagent: "a subagent",
        };
        // Their "edit" may make a file or delete it. What it does to each is told as in a patch of Codex's.
        const patch = ({ files = [], diff }, path) =>
          (files.length > 1 ? files : [{ patch: diff, filePath: path, ...files[0] }])
            .map(({ file, filePath = file, patch, status, type = status }) => {
              const does = /^del/.test(type) ? "Delete" : /^@@ -0,0 /m.test(patch) ? "Add" : "Update";
              return `*** ${does} File: ${filePath}`;
            }).join("\\n");
        const permit = (id, session_id, kind, input, about, reply) => {
          const tool_name = kinds[kind] ?? kind, all = about.filter((one) => one !== "*").join(", ");
          if (tool_name === "Bash" && !input.command) return report("waiting");   // it can't be shown whole
          const file_path = input.filepath ?? input.filePath ?? input.path ?? all;
          return through(id, { session_id, tool_name, tool_input: {
            command: kind === "edit" ? patch(input, file_path) : input.command, file_path,
            url: input.url ?? all, query: input.query ?? all, details: all,
          } }, ({ behavior }) => reply(behavior === "allow" ? "once" : "reject"));
        };
        const question = (id, session_id, questions, reply, reject) => through(id,
          { session_id, tool_name: "AskUserQuestion", tool_input: { questions } },
          ({ behavior, updatedInput }) => behavior !== "allow" ? reject()
            : reply(questions.map(({ question, options, multiSelect }) => {
              const said = updatedInput.answers[question] ?? "";
              return answers(said, multiSelect ? options.map((one) => one.label) : [said]);
            })));
        // Several answers come joined with commas, which a label may have too: the longest that fits is taken.
        const answers = (said, labels) => {
          const fit = labels.filter((one) => `${said}, `.startsWith(`${one}, `)).sort((a, b) => b.length - a.length);
          return !said ? [] : !fit.length ? [said] : [fit[0], ...answers(said.slice(fit[0].length + 2), labels)];
        };
        const through = (id, what, reply) => ask(id, {
          ...what, agent_id: helpers.has(what.session_id) ? what.session_id : undefined,
        }, async (decision) => {
          try {
            const got = await reply(decision);
            if (got?.error) throw got.error;
          } catch {
            if (!asked.has(id)) return;   // answered in the terminal meanwhile
            over(id);
            report("waiting");
          }
        });
        const ended = (session) => {
          for (const [id, { what }] of [...asked]) if (what.session_id === session) over(id);
        };
        """

    /// The agents that OpenCode's and Kilo Code's own starts, on the chat's row while they work. kelpd holds the turn
    /// for them: OpenCode 2 ends its own at once and goes on when one of them is done, as Kilo does with one in the
    /// background.
    static let helpers = """
        const helpers = new Set();
        const started = (id, agent_type, agent_task) => {
          if (helpers.has(id)) return;
          helpers.add(id);
          run("subagent", { hook_event_name: "SubagentStart", agent_id: id, agent_type, agent_task });
        };
        const stopped = (id) => {
          if (helpers.delete(id)) run("subagent", { hook_event_name: "SubagentStop", agent_id: id });
        };
        """
    /// The key at which OpenCode 2's plugin ends the agents its own started: F20, which keyboards don't have.
    public static let stopsHelpers = "\u{1B}[34~"
}
