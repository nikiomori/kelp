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
          pi.on("agent_start", (_, ctx) => { if (own(ctx)) run("saying", { hook_event_name: "UserPromptSubmit" }); });
          pi.on("message_start", (_, ctx) => { if (own(ctx)) count++; });
          pi.on("message_update", ({ assistantMessageEvent: piece }, ctx) => {
            if (own(ctx) && piece?.type === "text_delta") say(`${count} ${piece.contentIndex}`, piece.delta);
          });
          pi.on("tool_execution_start", ({ toolName, toolCallId: id, args }) => {
            if (toolName !== "ask" || !args?.html) return;
            // A message closes the form, and the agent goes on with what it says (`AskForm`).
            return ask(id, { tool_name: "ask", tool_input: args }, ({ updatedInput: { questions, answers } }) => {
              const all = questions.map(({ question }) => [question, answers[question]]);
              const words = all.length > 1 ? all.map((one) => one.join("\\n")).join("\\n\\n") : all[0][1];
              pi.sendUserMessage(words.replaceAll(" (Recommended)", ""), { deliverAs: "steer" });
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

    /// `ask(id, what, answer)` tells Kelp what the agent asks, and `over(id)` that it asks no more. The terminal shows
    /// one dialog at a time, and Kelp hears of that one, before it opens: `kelp hook` prints a line then and waits for
    /// the answer given in Kelp.
    private static let asking = """
        const asked = new Map();
        const ask = (id, what, answer) => {
          if (!process.env.KELP_SESSION || asked.has(id)) return;
          asked.set(id, { what, answer });
          if (asked.size === 1) return tell(id);
        };
        const over = (id) => {
          const one = asked.get(id);
          if (!asked.delete(id)) return;
          one.hook?.kill();
          if (asked.size) return tell(asked.keys().next().value);
          run("command", { hook_event_name: "PostToolBatch" });   // one that never opened has no other end
        };
        const tell = (id) => new Promise((told) => {
          const one = asked.get(id);
          if (!one || one.hook) return told();
          let out = "";
          const c = one.hook = spawn("kelp", ["hook", "waiting", "--told"], { stdio: ["pipe", "pipe", "ignore"] });
          setTimeout(told, 1000);   // the terminal doesn't wait for a Kelp that is busy
          c.stdout.on("data", (piece) => { out += piece; told(); });
          c.on("error", told);
          c.on("close", async (code) => {
            told();
            if (out.trim()) {
              const { decision } = JSON.parse(out).hookSpecificOutput, all = [...asked.keys()];
              // The next dialog opens the moment this one is answered. "This Session" may answer it too.
              if (!decision.updatedPermissions) await tell(all[all.indexOf(id) + 1]);
              if (asked.has(id)) one.answer(decision);
            } else if (out || code) {   // no answer for ten minutes, or Kelp started again
              setTimeout(() => { delete one.hook; tell(id); }, 5000);
            }
          });
          c.stdin.on("error", () => {});
          c.stdin.end(JSON.stringify({ hook_event_name: "PermissionRequest", cwd: process.cwd(), ...one.what }));
        });
        """
}
