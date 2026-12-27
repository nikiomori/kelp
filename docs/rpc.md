# Kelp's daemon API

`kelpd`, the background service that runs your agents, answers JSON-RPC 2.0 on a Unix socket. Kelp's window, the `kelp`
CLI and agents' scripts all use it; so can your own tools: a status bar item, a phone bridge, a script that starts an agent
on every new issue.

## Connecting

- The socket: `~/.kelp/kelp.sock` (`$KELP_SOCKET` inside a Kelp terminal). Only your user can open it.
- One JSON message a line, each way. Replies carry the request's `id` and may come back in any order.
- Events come as notifications (no `id`) on every connection, from its first request on, with nothing to subscribe to:
  `event.session` whenever an agent's record changes (status, title, unread), `event.repo`, `event.worktree`,
  `event.removed`. Others (`event.git`, `event.ci`, …) come after `watch.start`, which is Kelp's own and may change.
- A client may close its sending side once it has asked (as `nc` does): what it asked is still answered.
- Errors are JSON-RPC's: `{"code": -32602, "message": "no live session <id>"}` for a session that ended or never was,
  `-32601` for a method there isn't.

```sh
printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"session.list"}' | nc -U ~/.kelp/kelp.sock
```

```python
import json, os, socket
s = socket.socket(socket.AF_UNIX); s.connect(os.path.expanduser("~/.kelp/kelp.sock"))
s.sendall(b'{"jsonrpc":"2.0","id":1,"method":"session.send","params":{"id":"<session>","text":"Run the tests","enter":true}}\n')
print(s.makefile().readline())
```

## What's there

`kelp schema` lists every method and event with its parameters and result; `kelp schema session.send` shows one;
`kelp schema --openrpc` prints the whole OpenRPC document (`Sources/Core/Resources/rpc.json`).
`kelp call session.send '{"id":"<session>","text":"hi"}'` sends one from a shell and prints its result. The ones
most tools need:

| Method | Does |
| --- | --- |
| `repo.list`, `worktree.list` | projects and their workspaces |
| `session.list` | agents and terminals, with status (`working`, `waiting`, `done`, …), title, unread |
| `session.create` | starts an agent (`worktreeId`; `agent` is a preset id such as `claude`, `codex` or `shell`, a shell when left out; `prompt`, `model`) |
| `session.send` | types text into a session and presses Return, unless `enter` is `false`; a paused (`hibernated`) agent wakes for it |
| `session.read` | the last bytes it printed, as text without escape codes (not a rendered screen) |
| `session.text` | what the user asked and the agent said, as text: the last 24 KB, or with `all` up to 256 KB |
| `session.choose` | answers its question: `allow` or `deny` |
| `session.approval` | one current, delegated tool request for `id` and `worktreeId`, or `null` |
| `session.decide` | answers that instance once: `allow` or `deny` |
| `session.kill` | stops it; one already gone counts as stopped |
| `client.auth` | signs the connection in as a background client (below) |

## Programs in the background

A program you run in a terminal calls Kelp as you. One in the background (a launchd job, a chat bot's bridge) can't be
told from an agent's, so it can start nothing in your projects until you let it in, from a terminal of yours:

```sh
kelp client create telegram-bot --repo my-project
```

That prints a token, this once. The program sends it as the first call on each connection
(`{"method":"client.auth","params":{"token":"…"}}`), or sets `KELP_CLIENT_TOKEN` for the `kelp` commands it runs. Then it
has what an agent has (point 4 below), with no session of its own:

- In the projects you named, it starts sessions and workspaces, and reads and shows any session.
- It types into, restarts and stops only the sessions it started.
- Like any agent, it can see the lists of all your projects, workspaces and sessions, and a workspace's diff.
- It can't push, merge, change your settings or answer questions. Only a client explicitly granted `--approvals` can answer the tool requests below.

`kelp client create bot --repo my-project --approvals` grants one-time tool decisions for **any** OMP, Codex or
Antigravity session in the named project, including chats you started yourself. Repeat `--repo` for each project.
Only give this token to a trusted program: it can allow commands and file changes without asking you again.
Old and ordinary tokens don't gain this right. Check `client.auth` for `approvals: true`.

On `event.session` with `status: "waiting"` (and after reconnect), call `session.approval` with the session's `id`
and `worktreeId`. A null result means no actionable request was verified: the menu may still be opening, have gone,
or need an answer directly in the terminal. Never infer a decision from the summary or the terminal transcript.
A request contains `id`, `worktreeId`, `agent`, `questionId`, `question`, and, for shell actions, the whole `command`.
Return `id`, `worktreeId`, `questionId` and `question` unchanged to `session.decide`, with `answer: "allow"` or
`"deny"`. A stale answer returns `false`; `true` means delivery to the hook or terminal, not tool success. Don't
replay an uncertain write. This permission never grants `session.choose`, arbitrary input to another chat, access
to Kelp's own prompts, or permanent or session-wide permission.

OMP answers through its waiting extension. For Codex, Kelp matches the
[`PermissionRequest` input](https://developers.openai.com/codex/hooks#permissionrequest) to the live menu. For
Antigravity it requires the program's permission report and the complete menu. Unknown versions or custom key bindings
may require a local answer.

`kelp client list` shows who is let in, and `kelp client revoke <id>` takes a token back and hangs up on its program.
Keep the token where agents don't look: a program in a session can't sign in with it, but one that leaves its session
behind can.

## The promise

The API's version is `info.version` in the schema, now **1.0.0**.

1. **Nothing public goes or changes.** A method, an event, a parameter or a field of a result, once in a release, keeps its
   name and type. A test (`rpcSchemaOnlyGrows`) fails the build when one would.
2. **Things are only added.** New methods, new optional parameters, new fields in results. A client should ignore fields it
   doesn't know.
3. **`x-internal` is outside the promise.** Those methods are for Kelp's window and tools (layouts, watches, the UI relay)
   and may change in any release.
4. **What a session may do is limited by where it runs.** A program inside an agent's session reads, types into and stops only
   that agent and the sessions it started (any session a call names counts); what it starts is its own, as the daemon sees
   the caller's process, whatever `parent` says. An agent's question is answered only from outside every agent's session
   (your terminal, the window). An agent's program calls only the methods agents use (reading, its own sessions, the
   IDE in its workspaces); commits, pushes, PRs, CI, trackers, projects and the daemon are the user's, and a machine or a
   routine it asks for is made only once you allow it on its row (changing or deleting a routine stays yours). Of the
   app's commands (`ui.command`) it runs only those that show something. A
   program Kelp itself runs (an extension's command or event, a repo's git hook) is held to the same, with no session of
   its own. See `docs/architecture.md`.

A change that has to break this would be version 2.0.0, said in the release notes, with the old shape kept for a release.
