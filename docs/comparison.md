# Kelp next to Conductor, Orca, Paradev, cmux, Herdr, Cursor, Zed and Warp

Kelp's author wrote this page. It tries to be fair, and it will go out of date, because all these apps ship every week.
Each fact carries the date it was read and a link to where it was read. If something here is wrong or old, open an
issue or a pull request.

The facts come from each project's README, docs, source code and issue tracker, read between 2 and 5 November 2026, and again on 30 November for
[the README's table](#the-readmes-table-read-on-30-november-2026).
None of the other apps was run for this page, except for the weight table, which comes from
[Kelp's README](../README.md#how-light-it-is). Star counts are GitHub's on 5 November 2026.

## The short version

- **Kelp** is for one person on a Mac who runs a few CLI agents and still reads the code they write. It is native
  (Swift, AppKit, libghostty), has an editor with language servers, a diff where you stage hunks and comment on lines,
  and can have a second agent review the first. It runs on macOS only.
- **Orca** has the most features of the group, runs on macOS, Windows and Linux, and has a phone app. It is built on
  Electron, and its editor has no language server.
- **Herdr** is a terminal runtime for agents. It runs on Linux, macOS and Windows, keeps several SSH machines in one
  window, uses very little memory, and has the largest plugin ecosystem. Reading and reviewing code comes from plugins.
- **cmux** is a native macOS terminal built on Ghostty, with vertical tabs, notification rings and a browser that agents
  can script. It is a terminal first. It has no code editor.
- **Paradev** is an Electron app with a worktree per task, a pull request pane with review threads, and an iPhone app
  and remote hosts on its paid plan.
- **Conductor** is a Mac app that runs Claude Code and Codex side by side, each in a worktree, with a review button and
  plan limits. It is proprietary, built on Electron, and needs GitHub's `gh` signed in.
- **Zed** is a full code editor for macOS, Linux and Windows. Agents that speak ACP get its review tools. A CLI agent in
  a terminal gets a sidebar entry and bell notifications.

## At a glance

| | Kelp | Orca | Herdr | cmux | Paradev | Zed |
| --- | --- | --- | --- | --- | --- | --- |
| Built with | Swift, AppKit, libghostty | Electron [^weight] | Rust; the app on GPUI [^herdr-files] | Swift, AppKit, libghostty [^cmux-readme] | Electron [^paradev-readme] | Rust |
| Runs on | macOS 14+ | macOS, Windows, Linux [^orca-readme] | Linux, macOS, Windows [^herdr-readme] | macOS [^cmux-readme] | macOS; Linux as an experimental AppImage [^paradev-readme] | macOS, Linux, Windows [^zed-readme] |
| License | MIT | MIT [^orca-readme] | Apache-2.0 [^herdr-readme] | GPL-3.0-or-later [^cmux-license] | MIT [^paradev-license] | GPL-3.0-or-later, some parts Apache-2.0 [^zed-readme] |
| Usage telemetry | none | anonymous, can be turned off [^orca-readme] | on by default in the app's releases, can be turned off [^herdr-app] | not checked | not checked | not checked |
| Sign-in | none | not checked | not checked | not checked | asks for one; a request to drop it is open [^paradev-4894] | not checked |
| Editor with language servers | yes | no [^orca-961] | no; file previews are read-only [^herdr-files] | no | not checked | yes |
| Stage or discard a hunk | yes | not checked | no, in the built-in Changes view [^herdr-changes] | no diff view in the public release [^cmux-next] | not checked | yes, any hunk [^zed-git]; keep or reject an agent's hunks [^zed-panel] |
| Comment on a diff line, sent to the agent | yes | yes [^orca-readme] | through a plugin (see below) | not in the public release [^cmux-next] | yes [^paradev-readme] | yes, Send Review to Agent [^zed-review] |
| A second agent reviews the first | yes, **Review with** in the diff header [^review-with] | not checked | not checked | not checked | not checked | not checked |
| Pull request with review threads in the app | no: create, CI, merge; threads are read and sent to an agent, not answered | not checked | not checked | not checked | yes [^paradev-readme] | not checked |
| Phone | a web page Kelp serves itself, over Tailscale or your own address (docs/phone.md); `kelp agents` over SSH | iOS and Android apps [^orca-readme] | iPhone, iPad and Android apps [^herdr-mobile] | not checked | iPhone and iPad, paid plan [^paradev-readme] | not checked |
| Other machines | Open over SSH, branches in worktrees there, tmux on the host | SSH worktrees [^orca-readme] | several SSH machines in one window [^herdr-readme] | `cmux ssh` [^cmux-readme] | remote hosts, paid plan [^paradev-readme] | remote projects [^zed-terminal] |
| GitHub stars | 4 | 115,847 | 48,170 (app: 1,995) | 28,705 | 15,944 | 92,748 |

"Not checked" means this page doesn't know. It doesn't mean "no".

## The README's table, read on 30 November 2026

The [table in the README](../README.md#how-kelp-compares) comes from this section. Every app was read again on
30 November 2026 from its docs, pricing and privacy pages, and source code where it is public. In the table, "—" means
the feature was not found there.

**Kelp.** Each cell was checked against Kelp's code. The phone is a web page Kelp serves itself
([docs/phone.md](phone.md)), and `kelp agents` works over SSH.

**Conductor** is a Mac app, for macOS only, that runs Claude Code and Codex (it bundles its own copies), OpenCode,
Cursor through Cursor's API, and any terminal agent in Big Terminal Mode [^conductor-docs]. It uses the logins already
on your Mac and doesn't bill model usage [^conductor-docs]. Each workspace is a branch in a worktree of its own. Its
diff takes comments on changed lines and sends them to the agent, and reverts whole files; no way to stage or discard
one hunk was found [^conductor-review]. Its **Review** button has an agent review the diff, with a model you choose
[^conductor-review-model]. The sidebar marks a workspace that has a plan ready, a question or a permission request, with
nothing to set up [^conductor-status]. It shows Claude's and Codex's 5-hour and weekly limits [^conductor-usage]. Its
file editor has syntax highlighting; no language servers were found [^conductor-editor]. Its in-app browser shows a
page for you to mark up for the agent; no way for agents to drive it was found [^conductor-browser]. Cloud workspaces
run in Vercel sandboxes on Pro, and your own machines over SSH are "not yet" [^conductor-cloud]. The iOS app is on Pro
[^conductor-ios]. It needs GitHub's `gh` signed in [^conductor-install]. It sends analytics to PostHog, with a setting
to turn them off; whether they start on isn't stated [^conductor-privacy]. It runs on Electron since 16 November, on
Tauri before [^conductor-electron]. It is proprietary, free for local workspaces, and Pro was $50 a month on the
pricing page archived on 4 November; the live page now redirects to the home page [^conductor-pricing]. On 4 November
Conductor said it was joining Meta and winding down, and on 13 November that it isn't shutting down [^conductor-meta].

**Orca** runs any CLI agent (its README lists 34) on your own plan, and has no agent of its own [^orca-readme-30].
Hooks it installs itself report working, waiting and done, so Claude Code needs no setup [^orca-hooks]. Comments on
diff lines go to an agent in that worktree [^orca-annotate]. Staging is by file [^orca-diff]. Its editor is Monaco
without language servers [^orca-monaco], and the request for them is still open [^orca-961]. It shows 5-hour and
weekly limits [^orca-usage]. Agents drive its browser through the Orca CLI [^orca-browser]. It has no account system,
and anonymous telemetry is on by default in its releases and can be turned off [^orca-telemetry]. SSH hosts, its own
remote server and cloud VMs; iOS and Android apps [^orca-readme-30].

**Paradev** was called Superset until October 2026, and its CLI is still `superset` [^paradev-llms]. It runs Claude
Code, Codex, OpenCode and Pi in a chat or a terminal, and any other CLI agent in a terminal, on your own subscriptions;
it never proxies model calls [^paradev-llms]. It installs hooks into each agent's config to report working, needs
input and done [^paradev-status]. Selected diff lines go to an agent [^paradev-readme]. Staging and discarding are by
file [^paradev-git]. Its editor is CodeMirror; no language servers were found [^paradev-editor]. Its Usage page shows
Claude's 5-hour and weekly quota, and Codex's [^paradev-usage]. Agents drive its browser with `paradev browser`
[^paradev-browser]. Remote access and the iPhone, iPad and Android apps need Pro [^paradev-pro]. The app asks you to
sign in before anything else [^paradev-auth], and usage data is shared by default, with a switch to stop it
[^paradev-telemetry]. macOS, and Linux as an experimental AppImage [^paradev-readme]. MIT; free, or Pro at $20 a user a
month [^paradev-pricing].

**cmux** is a terminal, so any agent that runs in a terminal works [^cmux-readme-30]. A ring and a notification mark an
agent that needs you; Claude Code is covered by a wrapper that is on by default, and other agents need
`cmux hooks setup` [^cmux-hooks]. Its Changes code reads and shows diffs, with no staging, discarding or comments
[^cmux-changes]. Its file editor has syntax highlighting; no language servers were found [^cmux-editor]. It doesn't
show Claude's plan limits: the sidebar shows the model, the context used and an estimated cost [^cmux-usage]. Agents
drive its browser [^cmux-readme-30]. `cmux ssh`, and an iPhone app in beta with Pro [^cmux-readme-30]. Signing in is
optional, and telemetry is on by default and can be turned off [^cmux-telemetry]. Swift and AppKit, macOS only,
GPL-3.0-or-later, free with a paid Pro [^cmux-readme-30]. Worktrees: its agent launcher has code for them, but its
README doesn't mention them, so the table says "Not checked".

**Herdr** is now two things: the app, on GPUI and a runtime of its own (herdr-core), and Herdr TUI
[^herdr-site]. Anything that runs in a terminal runs in it. The app shows an agent's state only when the agent reports
it with OSC 7501, which Codex does; Herdr TUI reads it from the screen [^herdr-site] [^herdr-agents]. A space can be a
worktree [^herdr-guide]. Diff comments come from a plugin (below). Its Changes view commits everything at once, with no
staging of a hunk [^herdr-changes-30], and file previews are read-only [^herdr-files]. SSH machines in Settings ›
Machines [^herdr-app]. Official iPhone, iPad and Android apps [^herdr-mobile]. No account
[^herdr-site]; the app's releases send usage telemetry by default [^herdr-security]. macOS on Apple silicon, Linux and
Windows; Apache-2.0; free [^herdr-site].

**Cursor** is a VS Code-based editor (it runs VS Code extensions from Open VSX) for macOS, Windows and Linux
[^cursor-start]. You sign in to use it [^cursor-start]. Its Agents Window runs several of Cursor's own agents at once,
locally, in worktrees, over SSH or in Cursor's cloud [^cursor-agents]. Its CLI speaks ACP as a server for other
editors, and it can load Claude Code's hooks. No documented way to run Claude Code, Codex or Gemini CLI as sessions of
their own was found [^cursor-acp]. It is now sold as part of "The X Subscription": Free, Plus $8, Premium $30, Super
$100 and Ultra $200 a month. Other vendors' models are only on Premium and up, at API prices [^cursor-pricing]. Its
usage page shows its own pool [^cursor-limits]. Agents control a built-in browser [^cursor-browser]. Keep and Undo work
on an agent's edits [^cursor-keep]; no way to send a diff line's comment to the agent was found. Its iOS app needs
Premium or up [^cursor-mobile]. Its privacy policy says it collects usage data [^cursor-privacy]. No source license was
found.

**Zed** runs its own agent, agents that speak ACP, and the plain `claude` or `codex` CLI in Terminal Threads, each
with a status mark in the sidebar [^zed-parallel]; a CLI agent's alerts come from the terminal bell, and Claude Code
needs a setting for it [^zed-terminal]. A thread can start in a worktree of its own [^zed-parallel]. Its Git diff
stages or unstages any hunk [^zed-git]. Remote projects over SSH [^zed-remote]. No phone app, browser or plan limits
were found. Signing in is not required [^zed-auth], and telemetry is on by default and can be turned off
[^zed-telemetry]. Free, and Pro is $10 a month [^zed-pricing].

**Warp** is a terminal for macOS, Windows and Linux, written in Rust. Its client has been open source since 27 April
2026, under AGPL-3.0 with MIT UI crates [^warp-oss]. Signing in is optional [^warp-install]. It notices 16 CLI agents in
its terminal and shows their state in its vertical tabs. Notifications when Claude Code, Codex or OpenCode wait for
input need a one-time setup [^warp-cli]. Its Code Review panel reverts hunks and sends line comments to Warp's agent and
to all those CLI agents [^warp-review]. Its editor has language servers for Rust, Go, Python, TypeScript and
JavaScript, and C and C++ [^warp-lsp]. Each agent can work in a worktree [^warp-worktrees], and the editor and code
review work over SSH [^warp-ssh]. A running agent can be published to Warp's cloud and steered from a phone's browser
[^warp-remote]. Agents use a browser only in Warp's cloud sandboxes [^warp-computer]. Telemetry and crash reports are
on by default and can be turned off [^warp-settings]. Free, Build $20 and Max $200 a month [^warp-pricing].

## Weight

From [Kelp's README](../README.md#how-light-it-is), measured on 5 November 2026 on an M4 Max with 48 GB on macOS 27.0.1.
Each app was opened three times with no agents running. Each number is the median of the three, or the range where they
differed widely.

| | Opens a window in | Memory (all its processes) | CPU when idle |
| --- | --- | --- | --- |
| Kelp 0.9.0 (app and background service) | 0.3 s | 81 MB | 0.8 % |
| Orca 1.4.229 (Electron) | 0.9 s | 1.2 GB | 4–19 % |
| Herdr 0.9.5 (in a terminal) | 0.3 s | 17 MB, plus the terminal it runs in | 0.1 % |

Herdr uses less than Kelp. Paradev, cmux and Zed were not measured, and neither was any app with four agents working.

## Herdr plus six plugins = Kelp out of the box

Herdr's plugin index lists 2,053 plugins [^herdr-index]. Sorted by hand into themes, the second most starred one is
reading code in the window: review, files, Source Control, an editor. These six plugins lead it. Kelp has most of what they add
built in. Two rows are only partly true, and they say so.

| Herdr plugin (stars, 5 Nov 2026) | What it adds to Herdr | Where it is in Kelp | Same? |
| --- | --- | --- | --- |
| [herdr-reviewr](https://github.com/persiyanov/herdr-reviewr) (968) | Review the agent's diff in a pane and send comments back to the agent | The diff tab (⇧⌘R): comment on a line, **Send to Agent**. **Review with** has another agent leave its findings there | Yes |
| [herdr-annotate](https://github.com/plannotator/herdr-annotate) (729) | Mark up terminal text, documents and agent replies, and send the notes to the agent | **Send Selection to Agent** in a terminal; **Send to Agent** on a file or its selected lines | Partly: no marks drawn on a document |
| [herdr-file-viewer](https://github.com/smarzban/herdr-file-viewer) (696) | A git-aware, read-only file tree and viewer | The Files panel and the editor, with git letters, and the files can be edited | Yes |
| [herdr-sidebar](https://github.com/alexarthurs/herdr-sidebar) (536) | A VS Code-style sidebar with a file explorer and Source Control | Files and Source Control in the right-hand panel; Source Control works as in VS Code, branch graph included | Yes |
| [herdr-nvim](https://github.com/ChmaraX/herdr-nvim) (329) | Neovim inside the Herdr workspace | Kelp's own editor: language servers, several cursors, VS Code's editing commands | Partly: Kelp's editor has no Vim mode. Neovim still runs in a Kelp terminal |
| [herdr-hunk-diff](https://github.com/jhochenbaum/herdr-hunk-diff) (148) | Review agent changes hunk by hunk and send inline comments to the agent that made them | Stage or discard a hunk in the diff; comments go to the agent that wrote the code, not to a reviewer | Yes |

Without plugins, Herdr's app has a Changes view of 209 lines of JavaScript that lists changed files and shows a file's
diff, with no staging and no comments [^herdr-changes], and a Files view with read-only previews [^herdr-files].

The plugins have something Kelp doesn't: they run wherever Herdr runs, including Linux and other machines over SSH.

## Where the others are ahead

**Orca**
- Runs on Windows and Linux, and has iOS and Android apps [^orca-readme].
- SSH worktrees with file editing, git, terminals and port forwarding on the remote box [^orca-readme].
- Releases come almost daily: v1.4.249 came out on 4 November 2026 [^orca-release].
- Its plugins have trust levels, and its catalog pins each plugin's files by SHA-256 [^orca-plugins].
- Multiple windows are one of its most asked-for features (53 reactions) [^orca-6074]. Kelp has one window.

**Herdr**
- Linux, macOS and Windows [^herdr-readme].
- Several SSH machines in one window, with one list of agents and reconnects of their own. Terminals keep running when
  the client closes or the SSH connection drops [^herdr-readme].
- Lighter than Kelp: 17 MB and 0.1 % CPU when idle, plus the terminal it runs in (table above).
- Far more extensions: 2,053 plugins in its index [^herdr-index] against Kelp's small library. It has iPhone, iPad and Android
  apps of its own [^herdr-mobile], and its community wrote more: Ovis, Collie and Heeler have 1,880, 1,573 and 760 stars
  [^herdr-phone].

**cmux**
- Its browser has a scriptable API ported from agent-browser, and imports cookies and sessions from 20+ browsers
  [^cmux-readme].
- Notification rings on the pane itself, and a panel of all pending notifications [^cmux-readme].
- 28,705 stars: far more people use it and report its bugs.

**Paradev**
- A pull request pane with checks, review threads and merge [^paradev-readme]. Kelp reads a PR's review comments and
  hands them to an agent, but can't answer or resolve a thread, or submit a review.
- An iPhone and iPad app, remote hosts and automations, on its paid plan [^paradev-readme].
- Pages: an agent publishes a document, teammates comment, the agent revises it at the same link [^paradev-readme].

**Zed**
- A mature editor on three platforms, with collaboration [^zed-readme].
- Keep or reject an agent's edits hunk by hunk, also inside the file [^zed-panel].
- Agents through ACP live inside its agent panel [^zed-external].

## Where Kelp is ahead

- **The real CLI, with status and no setup.** Each agent runs as its own CLI in a terminal, with your config and plan.
  Claude Code reports through hooks that Kelp passes with `--settings`, so its config isn't touched. In Zed, a CLI agent
  in a Terminal Thread reports only through the terminal bell, and Claude Code, Amp and OpenCode each need a setting or
  a plugin for it [^zed-terminal]. cmux's status indicators have an open bug report about being unreliable
  [^cmux-1027].
- **Language servers on the agent's code**, in a native editor beside the agent. Orca's request for this has been open
  since April [^orca-961].
- **Reading the diff:** stage and discard hunks, hide whitespace, mark a file viewed, step through changes, comment on
  a line, and see what the agent's last turn changed.
- **A second opinion from another vendor:** **Review with** starts another agent (Codex reviewing Claude, say) on what
  the diff shows. Its findings land on their lines with its name. You tick the ones you agree with and send them to the
  agent that wrote the code [^review-with].
- **Agents outlive the app.** They run in a background service, so quitting or updating Kelp doesn't stop them, as long
  as Kelp stays allowed in Login Items.
- **No account, no cloud, no telemetry.** Paradev has an open request to drop its sign-in [^paradev-4894], and Herdr's
  app sends usage telemetry by default [^herdr-app].
- **Nothing hidden in your agents' setup.** Kelp writes nothing to `~/.claude` or `~/.codex`. For contrast, Paradev
  shipped a hook that blocked Claude's artifact tool on first use, with no setting to turn it off in the app
  [^paradev-8869].

## What Kelp doesn't do

Checked in Kelp's code on 5 November 2026:

- Linux or Windows.
- A phone app. From a phone, `kelp agents` over SSH shows the agents and answers permission requests.
- More than one window.
- One task across several repositories.
- Git blame in the editor.
- Answering or resolving a pull request's review threads, or submitting a review.
- A Vim mode in the editor.

**Review with** and picking findings are on `main` as of 5 November 2026. They are not in v0.9.0 or the 4 November beta.

[^weight]: [Kelp README, "How light it is"](../README.md#how-light-it-is), measured 2026-11-05.
[^herdr-app]: [herdr-app README](https://github.com/herdrdev/herdr-app#readme), read 2026-11-05: Linux, macOS and Windows builds; "Usage telemetry is on by default in releases. Turn it off in Settings → Privacy."
[^herdr-readme]: [herdr README](https://github.com/herdrdev/herdr#readme), read 2026-11-05: Windows install script, "several machines, one window", "detach without stopping work", Apache License 2.0.
[^herdr-index]: [Herdr plugin index](https://assets.herdr.dev/plugins/index.json), generated 2026-11-05: 2,053 plugins; star counts for the six plugins above.
[^herdr-phone]: [Ovis](https://github.com/devswha/ovis), [Collie](https://github.com/AltanS/collie) and [Heeler](https://github.com/ZingerLittleBee/Heeler), star counts from the [Herdr plugin index](https://assets.herdr.dev/plugins/index.json) generated 2026-11-05.
[^herdr-changes]: [herdr-app `defaults/mods/changes/main.js`](https://github.com/herdrdev/herdr-app/blob/e77f112ac2ea136b84fe510efa42d41163bfd776/defaults/mods/changes/main.js) at commit e77f112a, 2026-11-04: 209 lines; runs `git status` and `git diff`, no staging or comments.
[^herdr-files]: [herdr-app `defaults/mods/files/main.js`](https://github.com/herdrdev/herdr-app/blob/e77f112ac2ea136b84fe510efa42d41163bfd776/defaults/mods/files/main.js) at commit e77f112a, 2026-11-04: "A lazy file browser … with bounded read-only previews".
[^orca-readme]: [Orca README](https://github.com/stablyai/orca#readme), read 2026-11-05: macOS, Windows and Linux; iOS and Android companion; SSH worktrees; comments on diff lines sent to the agent; [telemetry docs](https://www.onorca.dev/docs/telemetry) with how to opt out; MIT License.
[^orca-961]: [orca#961](https://github.com/stablyai/orca/issues/961), "Have LSP support", opened 2026-04-23, open on 2026-11-30 with 46 reactions. Related: [orca#7754](https://github.com/stablyai/orca/issues/7754), "Embedded VSCode editor", open, 48 reactions.
[^orca-6074]: [orca#6074](https://github.com/stablyai/orca/issues/6074), "Multiple windows", opened 2026-06-22, open on 2026-11-05.
[^orca-release]: [Orca releases](https://github.com/stablyai/orca/releases), v1.4.249 published 2026-11-04.
[^orca-plugins]: Orca's plugin reference in [`docs/reference`](https://github.com/stablyai/orca/tree/main/docs/reference) (`plugin-*.md`), read 2026-11-02: four execution levels, catalog with commit and SHA-256 content hash.
[^cmux-readme]: [cmux README](https://github.com/manaflow-ai/cmux#readme), read 2026-11-05: "Built with Swift and AppKit", libghostty, macOS download, notification rings and panel, in-app browser with an API ported from agent-browser, browser import, `cmux ssh`.
[^cmux-license]: [cmux LICENSE](https://github.com/manaflow-ai/cmux/blob/main/LICENSE), read 2026-11-05: GPL-3.0-or-later; its server software is licensed separately.
[^cmux-next]: The public release has no diff view. Diff comments and a daemon rewrite are in progress on the `feat-cmux-next` branch of [manaflow-ai/cmux](https://github.com/manaflow-ai/cmux), read 2026-11-02.
[^cmux-1027]: [cmux#1027](https://github.com/manaflow-ai/cmux/issues/1027), "Sidebar 'Running' and 'Needs Input' status indicators are flaky and unreliable", opened 2026-03-06, open on 2026-11-05 with 45 reactions.
[^paradev-readme]: [Paradev README](https://github.com/ParadevAI/Paradev#readme), read 2026-11-05: Electron; macOS, Linux as an experimental x64 AppImage, no Windows; Changes and pull request panes with checks, review threads and merge; selected diff lines sent to an agent; Pages; remote hosts, iPhone and iPad app and automations on the Pro plan.
[^paradev-license]: [Paradev LICENSE.md](https://github.com/ParadevAI/Paradev/blob/main/LICENSE.md), read 2026-11-05: MIT.
[^paradev-4894]: [Paradev#4894](https://github.com/ParadevAI/Paradev/issues/4894), "Drop the sign-in requirement; make it work offline, always, by default", opened 2026-05-23, open on 2026-11-05.
[^paradev-8869]: [Paradev#8869](https://github.com/ParadevAI/Paradev/issues/8869), opened 2026-10-25, open on 2026-11-05. The hook is `packages/agent-setup/templates/artifact-guard.template.sh`; the environment variable `SUPERSET_PAGES_NUDGE=0` turns it off.
[^zed-readme]: [Zed README](https://github.com/zed-industries/zed#readme), read 2026-11-05: macOS, Linux and Windows; "licensed primarily under GPL-3.0-or-later, with Apache-2.0 components where marked".
[^zed-terminal]: [Zed docs, Terminal Threads](https://github.com/zed-industries/zed/blob/main/docs/src/ai/terminal-threads.md), read 2026-11-05: Zed owns the sidebar entry; notifications come from the terminal bell; Claude Code needs `preferredNotifChannel: "terminal_bell"`, Amp needs `AMP_FORCE_BEL=1`, OpenCode needs a plugin.
[^zed-panel]: [Zed docs, Agent Panel](https://github.com/zed-industries/zed/blob/main/docs/src/ai/agent-panel.md), read 2026-11-05: accept or reject each hunk an agent changed, or all of them; `agent.single_file_review` shows the same in the file.
[^zed-review]: Zed's Git diff has **Send Review to Agent (N)** for comments left on hunks: `crates/git_ui/src/project_diff.rs` in [zed-industries/zed](https://github.com/zed-industries/zed), read 2026-11-02; a request for PR-style review, [zed#59157](https://github.com/zed-industries/zed/issues/59157), was open then.
[^zed-external]: [Zed docs, External Agents](https://github.com/zed-industries/zed/blob/main/docs/src/ai/external-agents.md), read 2026-11-05: Claude, Codex, OpenCode and others through the Agent Client Protocol.
[^review-with]: Kelp `Sources/Builtins/Git/DiffReviewWith.swift` and `DiffFindings.swift`, commits 69188e78 and af6057b4 on `main`, 2026-11-05.
[^cursor-start]: [Cursor quickstart](https://cursor.com/docs/get-started/quickstart) ("Open the app and sign in") and [extensions](https://cursor.com/help/customization/extensions), read 2026-11-26.
[^cursor-agents]: [Cursor docs, Agents Window](https://cursor.com/docs/agent/agents-window) and [worktrees](https://cursor.com/docs/configuration/worktrees), read 2026-11-30: "local, cloud, remote SSH".
[^cursor-acp]: [Cursor CLI, ACP](https://cursor.com/docs/cli/acp) and [third-party hooks](https://cursor.com/docs/reference/third-party-hooks), read 2026-11-30.
[^cursor-pricing]: [Cursor models and pricing](https://cursor.com/docs/models-and-pricing), read 2026-11-30: "Cursor is sold as part of The X Subscription"; "Plus and Free don't include third-party models."
[^cursor-privacy]: [Cursor privacy policy](https://cursor.com/privacy) and [Privacy Mode](https://cursor.com/help/security-and-privacy/privacy), read 2026-11-26.
[^warp-oss]: [Warp changelog 2026](https://docs.warp.dev/changelog/2026) ("Warp is now open source", 2026-04-27) and the [warp repository](https://github.com/warpdotdev/warp), read 2026-11-26.
[^warp-install]: [Warp installation and setup](https://docs.warp.dev/getting-started/quickstart/installation-and-setup), read 2026-11-26.
[^warp-cli]: [Warp docs, CLI agents](https://docs.warp.dev/agents/cli-agents/overview), read 2026-11-26.
[^warp-review]: [Warp docs, Code Review](https://docs.warp.dev/code/code-review) and [interactive code review](https://docs.warp.dev/agents/local-agents/interactive-code-review), read 2026-11-30: comments go to "Claude Code, OpenAI Codex, OpenCode, Amp, Auggie, Copilot CLI, Cursor CLI, Gemini CLI, Droid, Pi, and Grok Build".
[^warp-lsp]: [Warp docs, language servers](https://docs.warp.dev/code/code-editor/language-server-protocol), read 2026-11-26.
[^warp-settings]: [Warp settings](https://docs.warp.dev/terminal/settings/all-settings) (`telemetry_enabled`, `crash_reporting_enabled`) and [privacy](https://docs.warp.dev/support-and-community/privacy-and-security/privacy), read 2026-11-26.
[^zed-parallel]: [Zed docs, parallel agents](https://zed.dev/docs/ai/parallel-agents) and [Terminal Threads](https://zed.dev/blog/terminal-threads), read 2026-11-26.
[^zed-auth]: [Zed docs, authentication](https://zed.dev/docs/authentication), read 2026-11-26.
[^zed-telemetry]: [Zed docs, telemetry](https://zed.dev/docs/telemetry), read 2026-11-26.
[^conductor-docs]: [Conductor docs, full text](https://www.conductor.build/llms-full.txt), read 2026-11-30: "Conductor comes bundled with its own installation of Claude Code and Codex"; "Conductor is not available for Windows or Linux yet"; "By default, Conductor uses the auth tokens already saved on your machine"; "We do not bill or resell model usage."
[^conductor-review]: [Conductor docs, review and merge](https://www.conductor.build/docs/guides/review-and-merge), read 2026-11-30: "Leave comments on changed lines… Revert files when you do not want to keep a change."
[^conductor-review-model]: [Conductor 0.22.0](https://www.conductor.build/changelog/0.22.0-code-review-and-historical-diffs) ("Click the 'Review' button… to get the AI to review changes") and [0.22.6](https://www.conductor.build/changelog/0.22.6-conversation-summaries-codex-diffs-and-custom-review-models) ("select your default model and thinking level for reviews"), read 2026-11-30.
[^conductor-status]: [Conductor 0.101](https://www.conductor.build/changelog/0.101.0-multi-repo-workspaces), read 2026-11-30: workspaces "with a plan ready, a question or a permission request… Each shows its own icon again in the sidebar".
[^conductor-usage]: [Conductor 0.96.0](https://www.conductor.build/changelog/0.96.0-know-what-you-re-spending) and [0.101](https://www.conductor.build/changelog/0.101.0-multi-repo-workspaces), read 2026-11-30: "The usage panel's 5h and 7d limits"; a menu bar icon "shows your Claude and Codex usage limits".
[^conductor-editor]: [Conductor 0.37.0](https://www.conductor.build/changelog/0.37.0-manual-mode), read 2026-11-30: "a built-in file editor… full syntax highlighting and ⌘F".
[^conductor-browser]: [Conductor 0.62.0](https://www.conductor.build/changelog/0.62.0-repo-settings-browser-preview), read 2026-11-30: "render a localhost page inside Conductor… Click on the UI, leave precise notes, and attach those annotations to the chat composer."
[^conductor-cloud]: [Conductor Cloud FAQ](https://www.conductor.build/docs/cloud/faq), read 2026-11-30: "Conductor automatically creates a Vercel sandbox for your agent"; "Can I use my own cloud machines…? Not yet".
[^conductor-ios]: [Conductor for iOS](https://www.conductor.build/changelog/0.90.0-conductor-for-ios) and the [pricing page archived 2026-11-04](https://web.archive.org/web/20261104074821/https://www.conductor.build/pricing) ("Conductor mobile app" under Pro), read 2026-11-30.
[^conductor-install]: [Conductor docs, installation](https://www.conductor.build/docs/installation), read 2026-11-30: "You need GitHub and at least one agent provider to use Conductor."
[^conductor-privacy]: [Conductor docs, privacy](https://www.conductor.build/docs/reference/privacy) ("We store analytics data in PostHog") and [0.97.0](https://www.conductor.build/changelog/0.97.0-first-class-artifacts) ("a 'Send usage data and crash reports' setting"), read 2026-11-30.
[^conductor-electron]: [Conductor 0.95.0](https://www.conductor.build/changelog/0.95.0-agents-that-manage-your-local-workspaces), 2026-11-16: "Conductor now runs on Electron instead of Tauri".
[^conductor-pricing]: [Pricing page archived 2026-11-04](https://web.archive.org/web/20261104074821/https://www.conductor.build/pricing): "Free $0… Pro $50/mo… Teams $60/mo/user". The customer terms in the [docs](https://www.conductor.build/llms-full.txt) forbid copying or modifying Conductor's code. Read 2026-11-30.
[^conductor-meta]: [Conductor 0.93.0](https://www.conductor.build/changelog/0.93.0-conductor-is-joining-meta), 2026-11-04, and 0.94.2, 2026-11-13: "Conductor isn't shutting down."
[^orca-readme-30]: [Orca README](https://github.com/stablyai/orca#readme), read 2026-11-30: 34 agents listed; SSH hosts, Remote Orca Server and cloud VMs; iOS and Android apps; MIT; Electron 45.
[^orca-hooks]: Orca [`agents/hooks-memory.mdx`](https://github.com/stablyai/orca/blob/a78763830a024feffafbb9d45284ff462f03af02/docs/site/content/docs/agents/hooks-memory.mdx) at a7876383, 2026-11-30: "the Orca-managed hooks that report working / waiting / done into the UI".
[^orca-annotate]: Orca [`review/annotate-ai-diff.mdx`](https://github.com/stablyai/orca/blob/a78763830a024feffafbb9d45284ff462f03af02/docs/site/content/docs/review/annotate-ai-diff.mdx) at a7876383: "opens a **Send notes to** menu for the worktree's available agents".
[^orca-diff]: Orca [`review/diff-viewer.mdx`](https://github.com/stablyai/orca/blob/a78763830a024feffafbb9d45284ff462f03af02/docs/site/content/docs/review/diff-viewer.mdx) at a7876383: "File staging from the Source Control panel"; its git code stages whole files only.
[^orca-monaco]: Orca [`editing/monaco.mdx`](https://github.com/stablyai/orca/blob/a78763830a024feffafbb9d45284ff462f03af02/docs/site/content/docs/editing/monaco.mdx) at a7876383: "Orca is intentionally editor-first, not IDE-first — run type-checkers and linters in a terminal pane."
[^orca-usage]: Orca [`agents/usage-tracking.mdx`](https://github.com/stablyai/orca/blob/a78763830a024feffafbb9d45284ff462f03af02/docs/site/content/docs/agents/usage-tracking.mdx) at a7876383: "Time to reset for 5-hour, daily, weekly… windows".
[^orca-browser]: Orca [`browser/overview.mdx`](https://github.com/stablyai/orca/blob/a78763830a024feffafbb9d45284ff462f03af02/docs/site/content/docs/browser/overview.mdx) at a7876383: "The browser is also scriptable by agents via the Orca CLI".
[^orca-telemetry]: Orca [`telemetry.mdx`](https://github.com/stablyai/orca/blob/a78763830a024feffafbb9d45284ff462f03af02/docs/site/content/docs/telemetry.mdx) at a7876383: "Orca has no account system"; on in packaged builds, off with Settings › Privacy or `DO_NOT_TRACK=1`.
[^paradev-llms]: [paradev.com/llms.txt](https://paradev.com/llms.txt), read 2026-11-30: formerly Superset, CLI `superset`; Claude Code, Codex, OpenCode and Pi in chat or terminal, other CLI agents in a terminal; "never proxies" model calls.
[^paradev-status]: Paradev [`agent-status.mdx`](https://github.com/ParadevAI/Paradev/blob/d58c017d6cb1c32953f0d8cb66eba89da5adb713/apps/docs/content/docs/agent-status.mdx) at d58c017d, 2026-11-30: "Paradev installs lifecycle hooks and command wrappers into each agent's config".
[^paradev-git]: Paradev [`git.ts`](https://github.com/ParadevAI/Paradev/blob/d58c017d6cb1c32953f0d8cb66eba89da5adb713/packages/host-service/src/trpc/router/git/git.ts) at d58c017d: `stageFile`, `discardChanges` and the like, none for a hunk.
[^paradev-editor]: Paradev [`editor.mdx`](https://github.com/ParadevAI/Paradev/blob/d58c017d6cb1c32953f0d8cb66eba89da5adb713/apps/docs/content/docs/editor.mdx) at d58c017d: a CodeMirror editor; the desktop app's dependencies have CodeMirror language packages and no language client.
[^paradev-usage]: Paradev [`usage.mdx`](https://github.com/ParadevAI/Paradev/blob/d58c017d6cb1c32953f0d8cb66eba89da5adb713/apps/docs/content/docs/usage.mdx) at d58c017d: "official subscription quota for every Claude Code and Codex login… Session (5h) and Weekly for Claude".
[^paradev-browser]: Paradev [`browser.mdx`](https://github.com/ParadevAI/Paradev/blob/d58c017d6cb1c32953f0d8cb66eba89da5adb713/apps/docs/content/docs/browser.mdx) at d58c017d: "The `paradev browser` commands let an agent open, read, screenshot, and interact with a page".
[^paradev-pro]: Paradev [`remote-access.mdx`](https://github.com/ParadevAI/Paradev/blob/d58c017d6cb1c32953f0d8cb66eba89da5adb713/apps/docs/content/docs/remote-access.mdx) ("pro: true") and [`mobile.mdx`](https://github.com/ParadevAI/Paradev/blob/d58c017d6cb1c32953f0d8cb66eba89da5adb713/apps/docs/content/docs/mobile.mdx) ("You need… Paradev Pro") at d58c017d.
[^paradev-auth]: Paradev [`_authenticated/layout.tsx`](https://github.com/ParadevAI/Paradev/blob/d58c017d6cb1c32953f0d8cb66eba89da5adb713/apps/desktop/src/renderer/routes/_authenticated/layout.tsx) at d58c017d: `if (!isSignedIn) { return signInRedirect;`.
[^paradev-telemetry]: Paradev's `TelemetrySetting.tsx` at d58c017d: `const enabled = !doNotTrack && (data?.enabled ?? true);`.
[^paradev-pricing]: [Paradev pricing](https://paradev.com/pricing), read 2026-11-30: Free $0; Pro $20 a user a month, $16 billed yearly.
[^cmux-readme-30]: [cmux README](https://github.com/manaflow-ai/cmux#readme), read 2026-11-30: "cmux is a terminal, so any agent that runs in a terminal works out of the box"; browser agents can script; `cmux ssh`; iPhone app in beta with Pro; Swift and AppKit; GPL-3.0-or-later, its server parts BSL 1.1.
[^cmux-hooks]: cmux [`docs/agent-hooks.md`](https://github.com/manaflow-ai/cmux/blob/0c3f319cd2a899e94e901b71ef47a87f93def2e5/docs/agent-hooks.md) at 0c3f319c, 2026-11-30: "Claude Code is handled by the cmux Claude wrapper when Claude Code integration is enabled in Settings" (on by default).
[^cmux-changes]: cmux [`CmuxGit/Changes`](https://github.com/manaflow-ai/cmux/tree/0c3f319cd2a899e94e901b71ef47a87f93def2e5/Packages/macOS/CmuxGit/Sources/CmuxGit/Changes) at 0c3f319c: it reads and diffs; nothing stages, discards or comments.
[^cmux-editor]: cmux [`FileEditorCatalogSection.swift`](https://github.com/manaflow-ai/cmux/blob/0c3f319cd2a899e94e901b71ef47a87f93def2e5/Packages/macOS/CmuxSettings/Sources/CmuxSettings/Keys/FileEditorCatalogSection.swift) at 0c3f319c: `fileEditor.syntaxHighlighting`.
[^cmux-usage]: cmux [`SidebarAgentUsageFormatter.swift`](https://github.com/manaflow-ai/cmux/blob/0c3f319cd2a899e94e901b71ef47a87f93def2e5/Sources/Sidebar/SidebarAgentUsageFormatter.swift) at 0c3f319c ("Running · Opus 4.8 · 42% · ~$1.20"); `ChatUsageRateLimit.swift`: "Claude Code does not put limit state in its transcript".
[^cmux-telemetry]: cmux [`AppCatalogSection.swift`](https://github.com/manaflow-ai/cmux/blob/0c3f319cd2a899e94e901b71ef47a87f93def2e5/Packages/macOS/CmuxSettings/Sources/CmuxSettings/Keys/AppCatalogSection.swift) at 0c3f319c: `sendAnonymousTelemetry … defaultValue: true`; its privacy policy lists Apple, Google and GitHub as "optional sign-in providers".
[^herdr-site]: [herdr.dev](https://herdr.dev/), read 2026-11-30: "No account"; "Agents that speak OSC 7501… also show whether they're working, done or need you"; "macOS (Apple silicon), Linux… and Windows"; "Open source, Apache 2.0"; free.
[^herdr-agents]: [Herdr docs, agents](https://herdr.dev/docs/agents/), read 2026-11-30: Herdr TUI "reads the live bottom of each pane".
[^herdr-guide]: [Herdr guide](https://herdr.dev/guide/), read 2026-11-30: "One worktree per issue… A new space for the branch".
[^herdr-changes-30]: herdr-app [`defaults/mods/changes/main.js`](https://github.com/herdrdev/herdr-app/blob/f1669660ad4449dd26d99846a347b5d03b118abd/defaults/mods/changes/main.js) at f1669660, 2026-11-30: a commit box that runs `git add -A` and `git commit`; no hunk staging.
[^herdr-mobile]: [Herdr mobile](https://herdr.dev/mobile/), read 2026-11-30: "Herdr · iPhone · iPad · Android… See which agents need you, read what they did and answer them".
[^herdr-security]: herdr-app [`docs/security.md`](https://github.com/herdrdev/herdr-app/blob/master/docs/security.md), read 2026-11-30: "Usage telemetry is **on by default**."
[^cursor-limits]: [Cursor usage limits](https://cursor.com/help/models-and-usage/usage-limits), read 2026-11-30.
[^cursor-browser]: [Cursor docs, Browser](https://cursor.com/docs/agent/tools/browser), read 2026-11-30: "Agent can control a web browser".
[^cursor-keep]: [Cursor release notes](https://cursor.com/docs/release-notes/ide), read 2026-11-30: "inline diff Keep and Undo buttons".
[^cursor-mobile]: [Cursor for iOS](https://cursor.com/docs/cloud-agent/mobile), read 2026-11-30: "a native mobile app for controlling agents"; on Premium and up; "Android is planned."
[^zed-git]: [Zed docs, Git](https://zed.dev/docs/git), read 2026-11-30: "You can stage or unstage each hunk as well as a whole file".
[^zed-remote]: [Zed docs, remote development](https://zed.dev/docs/remote-development), read 2026-11-30.
[^zed-pricing]: [Zed plans and pricing](https://zed.dev/docs/account/plans-and-pricing), read 2026-11-30: "Zed is free to use"; Pro $10 a month.
[^warp-worktrees]: [Warp docs, Git worktrees](https://docs.warp.dev/code/git-worktrees/) and [tab configs](https://docs.warp.dev/terminal/windows/tab-configs/), read 2026-11-30.
[^warp-ssh]: [Warp docs, SSH feature support](https://docs.warp.dev/code/ssh-feature-support/), read 2026-11-30.
[^warp-remote]: [Warp docs, remote control](https://docs.warp.dev/agents/cli-agents/remote-control/), read 2026-11-30: "steer the agent from your phone, a web browser, or another computer".
[^warp-computer]: [Warp docs, computer use](https://docs.warp.dev/agents/capabilities/computer-use/), read 2026-11-30: "only available in Warp's sandboxed cloud environments".
[^warp-pricing]: [Warp pricing](https://www.warp.dev/pricing), read 2026-11-30: Free, Build $20 a month, Max $200 a month, Business $50 a user.
