# Kelp's daemon API

`kelpd`, the background service that runs your agents, answers JSON-RPC 2.0 on a Unix socket. Kelp's window, the `kelp`
CLI and agents' scripts all use it; so can your own tools: a status bar item, a phone bridge, a script that starts an agent
on every new issue.

## Connecting

- The socket: `~/.kelp/kelp.sock` (`$KELP_SOCKET` inside a Kelp terminal). Only your user can open it.
- One JSON message a line, each way. Replies carry the request's `id` and may come back in any order.
- Events come as notifications (no `id`) on every connection, with nothing to subscribe to: `event.session` whenever an
  agent's record changes (status, title, unread), `event.repo`, `event.worktree`, `event.removed`. Others (`event.git`,
  `event.ci`, …) come after `watch.start`, which is Kelp's own and may change.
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
| `session.send` | types text into a session, Return after it with `enter`; a paused (`hibernated`) agent wakes for it |
| `session.read` | the last bytes it printed, as text without escape codes (not a rendered screen) |
| `session.choose` | answers its question: `allow` or `deny` |
| `session.kill` | stops it; one already gone counts as stopped |
| `client.create`, `client.list`, `client.revoke` | user-only management of scoped local client grants |
| `client.auth` | authenticates the current socket connection with a local client token |

## Scoped local clients

Background services (such as a `launchd` job or a local bot bridge) run outside every terminal and app, so Kelp holds
them to an agent's rules by default (`Caller.detached`). Rather than running them with full user authority, you can
issue a scoped grant from a terminal of yours:

```sh
kelp client create my-bot --repo my-project --cap read,launch,send,ui-open
```

The token is printed once; Kelp stores only its SHA-256 hash in `~/.kelp/clients.json` (`0600`). A background client
authenticates its Unix-socket connection by sending `client.auth` first (or by setting `KELP_CLIENT_TOKEN` when calling
the `kelp` CLI). Capabilities are least-privilege and restricted to the grant's allowlisted projects:

- `read`: `repo.list`, `worktree.list`, `session.list`, `session.context`, `session.read`, `git.status`, `git.diff`,
  `usage.agents`, `ui.state` (scoped to allowlisted projects when naming a workspace or session).
- `launch`: `worktree.create`, `workspace.create`, `session.create` in allowlisted projects (recording
  `origin: "client:<id>"`).
- `send`: `session.send`, `session.write`, `session.kill`, `session.restart`, `session.rename` only on sessions whose
  lineage originated from that client.
- `ui-open`: `ui.open` only for `session:<id>` tabs in allowlisted projects.

Scoped clients can never answer permission questions (`session.choose`), push or merge (`git.remote`, `git.merge`,
`github.pr-merge`), pair phones (`phone.*`), change settings/trust, or manage client grants (`client.*`). Calling
`client.auth` from inside an active Kelp session or agent process tree is always refused.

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
