# Kelp architecture

Kelp is a native shell around two things: a **daemon** that owns everything stateful
(agent sessions/PTYs, git, integrations, settings) and **extensions** that contribute most of
what you see. The app itself provides the window, the layout, a registry of contributions, the
command palette and settings. Each feature is a built-in of its own: the branch's sync and the CI
and pull request marks are Git's; the plan limits are Agents' (the sidebar's foot, the Dock's usage face, the strip over
a stopped agent's terminal, and every word said of a plan or a stop, `plans`), as is the agent strip; the run menu is
Run's, the server cards are Servers', and an agent's page outside its tab (the mark on its row, the tab's glow, its
part of the card) is Browser's. The shell gives them places to show up in: the contributions below.

```
┌ Sidebar ────────┐┌ Editor area ─────────────────────────────┐┌ Inspector ──────┐
│ ● 2 need you    ││ [Claude ●][Terminal][app.ts][Browser]    ││ ▤  ⎇  ☰  …      │
│    ✻ Claude ✓   ││ ┌──────────────────┬──────────────────┐  ││ Files / Source  │
│  ▾ Group        ││ │ agent terminal   │ file / browser / │  ││ Control / Issues│
│     ✻ Codex ?   ││ │                  │ diff / ext view  │  ││ + extension     │
│     ✻ Claude ⚙  ││ └──────────────────┴──────────────────┘  ││   panels        │
│ Limits          ││   groups split freely, tabs of any kind  ││                 │
└─────────────────┘└──────────────────────────────────────────┘└─────────────────┘
```

## Concepts
- **Project**: a folder, usually a git repository; one added without git still has files, terminals and agents (`repo.*` RPCs).
- **Workspace**: what the code, RPCs and CLI call one screen of a project: its own tabs, splits and agents, with nothing
  on disk (`workspace.create`, stored as worktree records whose path is the repo path). In the window a project's
  oldest workspace is the project's own screen: its agents are chats, listed under the project with no heading, and it
  doesn't close. Every other workspace is a group, made on purpose (⇧⌘N), a row of its own with its chats a step further in. It
  opens empty, offering what "+" does, and lives while it's on screen: with its last tab closed it goes when the
  screen moves on, ending nothing and leaving the files. A group an agent made for its helpers (`kelp worktree create`)
  stands under that agent's chat and goes with its last session, unless something is only there. Any group on a
  branch made with it goes by itself once the work done there is in the base branch (merged there, or its pull request
  merged) and nobody there works or asks: removed, or archived with its chats if it has some, and a banner says so. One
  whose chat the user wrote in or has open stays until they close it. ⌘N starts the default agent on the screen you're on.
  A group splits the screen, not the code: chats in a project's workspaces share its folder, and one can move between
  them with its agent running (`session.move`), by dragging its row or from the row's menu. Its helpers and the
  tabs it opened go with it as they are (`ChatMove`).
  A branch splits the code: a group's empty screen offers Own Branch (⌃⌘N makes one at once), a group on a git
  worktree cut from the project's base branch, and its first prompt names both. Its folder is the agent's for good, so a running chat can't move there. What exists
  only on a branch never goes by itself: closing such a group asks (Archive by default) and its last tab leaves it open;
  with nothing of its own it closes like any group, folder to the Trash and branch removed.
  A group can open arranged from a template (`LayoutTemplate` in `WorkbenchKit/LayoutTemplate.swift`, applied by
  `KelpKit/Shell/LayoutTemplates.swift`), listed first on its empty screen: one saved from a group's row (Save Layout
  as Template…: its panes, files and pages, and what ran, started anew), kept in the daemon's UI state under
  `templates/<project>`; or a project's own, a `.kelp.yaml` line
  `layout.<name>: claude | page / run` (panes side by side with `|`, one under another with ` / `, tabs with commas;
  an agent, `shell`, a project command by name, `page`, `changes` or a file). A file's are listed before it's trusted;
  using one asks for that trust first, as Run does, and its commands run by name (`scripts.run`). An arranged group isn't
  tiled again. A group, or a server's or a machine's page, can also open in a window of its own (its row's menu; kept
  across launches); Kelp counts as seen while any of its windows is.
  A page about every project is a screen of its own, never a project's tab (`TabProvider.ownScreen`: Agents Overview).
  There is one of it, with a row over the projects while it's open and no inspector (`Workbench.screens`).
- **Agent**: a session in a workspace (`session.*`). Status: working · needs input · done · idle · paused · ended.
  An agent can start another (`kelp session new --agent` inside it, `Session.parent`): the child's result, question or
  failure comes to the parent as its next prompt once it rests, and children end with it (`ChildReports.swift`). The CLI and the
  kelp-agents skill are the way in. In the sidebar children take no rows: dots on the parent's stand for them and for its
  own subagents of this turn (`Session.subagentRuns`, following `subagents` and `subagentTasks` from hooks and OSC 7501),
  filled at work, hollow finished, orange asking; past four, one dot and a number. The row's hover card lists them with
  its commands, and a click on a subagent opens `subagent:<session>/<id>`, a journal read from what the agent writes
  down of it (Claude Code's and Codex's transcripts, OpenCode's and Kilo's database: it has no terminal). What a child
  asks is the row's second line, and its result is the parent's to read, so a finished child neither notifies nor needs
  you.
  Agents Overview can be talked to (`overview.talk`, off until the user writes on its page or turns it on, never by an
  agent). What is asked
  on its page (`overview.send`) goes to one session for every project, with the role `overview` and a folder of its
  own (`$KELP_HOME/overview`: its guide, and the user's `notes.md`), which opens beside the page as a chat or as its
  terminal. It works through `kelp` alone, and kelpd holds it to `OverviewRules`: it starts agents (three to a message)
  and writes to agents' chats in any project, but only in a turn the user began (`TurnRights`). The reports of what it
  started wake it to read and tell, since what a report says can come from a page. What is the user's own, it may ask
  for (`OverviewRules.asks`), and its row asks them first what they would lose by it (`OverviewAsk`): `github.pr-merge`,
  which merges only the commit the user was asked about; `github.pr-rerun`; `session.kill` of a chat the user started;
  `worktree.archive`, only of a merged branch with nothing uncommitted and nobody at work. A chat's pull
  request can be followed to its merge (`session.follow`, `PRFollows`): kelpd reads it every 30 s, hands the chat each
  failed check's log and any conflict with the base, three times at most, and asks the user once it's green. What
  reviewers write never goes to the chat by itself. A bigger goal is a task tree (`TaskTree`, `tree.*`, `kelp tree`),
  which Overview's agent splits up and kelpd keeps and works through (`Trees`, every 15 s and after each change): it starts
  a task in a worktree of its own once what it needs is merged and there is a place for it, has its pull request
  followed, and wakes the agent only for a stuck task, an answer, a pull request to look at and the end. The places are counted over every goal,
  a third of this Mac's cores, and while the Mac is busy only one task runs (`AgentPlaces`, `overview.load`). No task starts without the user's OK, which covers the
  tasks as they were at one `revision`; so the agent may change a tree in any turn, and `tree.new`, `allow`, `turn`,
  `answer` and `say` are the user's alone. Work the user writes about in the chat becomes a tree too, which the agent
  begins itself (`tree.begin`, only in a turn of the user's). Its tasks may be in several projects, and one whose tasks
  build on nothing is a list (`TaskTree.isList`): the chat shows it whole at its end (`NewTasks`), to start now or to
  keep for later (`later`), and once started each task is an ordinary chat rather than part of a goal. A task that
  lands with a draft (`TreeTask.Landing`) is drawn first: its agent shows a `TreeDraft` (`tree.show`), whose files kelpd
  copies into `drafts/`, and rests as `drafted`. What the user says about it goes to Overview's agent, which has it
  drawn again (`tree.revise`, only in a turn of the user's), and only `tree.approve`, the user's alone, has it built.
  A task that lands in `main` has its agent run `kelp tree main "<tests>"`: kelpd takes the base into the task's branch and
  names the commit (`tree.main`, `Git.land`), the tests run as the agent's own command, and that commit is pushed, never
  through the user's checkout. A task's pull request that could go in is the manager's to look at first
  (`overview.merges`, on by default): Overview's agent reads what was asked for beside what changed (`tree.review`) and
  says of that one commit that it is right or what is wrong (`tree.judge`). kelpd merges what is right, those of a
  project together where they can (`JointMerges`) and else the oldest first (`Trees.merge`), and hands the rest back to
  the task's agent, three times at most. Then, or when the manager says nothing for half an hour, the user is asked. A
  task's agent may show how its work looks (`tree.prove`).
  What Overview's agent finds out about a project it keeps on a page of Markdown in its folder (`ProjectNotes`, `overview.page`),
  so it needn't read the code again to know where a task belongs. It writes there only in a turn the user began
  (`overview.know`). What the user said about the project stands there as they said it, and is told to every task's agent
  and beside every pull request the manager judges.
  A task's project may be on a server (`TreeServers.swift`): kelpd connects by itself only to one the user had connected
  today, and has them asked about any other (`TreeQuestion.connects`). An agent there whose connection dropped goes on in
  tmux, so its task isn't stuck, and it is attached to again once the server is reached.
  `event.trees` carries all of them after each change. The manager also speaks first (`OverviewNews`): once the user is
  back after an hour or more and something changed, and when a base branch's checks begin to fail. It is told as it is
  told a report, so all it may do is tell and suggest (`overview.suggest`, at most three), and the user starts a
  suggestion or leaves it, which is remembered for a month. What Kelp sees by itself (`overview.facts`: failing checks
  on the base branch, pull requests that can go in) needs no model, and stands under the page's first field too.
  Agents Overview's window draws them: a conversation (`OverviewStage`) and the work beside it (`WorkPanel`), which `Talk`
  puts together from what the agents wrote in their own chats, without another model. What Overview is to come back to is a routine of its own (`Routine.Chore.overview`,
  `Routines+Overview.swift`), planned with `kelp routine add` in a turn of the user's and asked about when it repeats.
  At its time the one chat is told it as it is told a report, so it only reads and tells; the run follows that turn, and
  a time waits while the chat is busy or can't be talked to. Overview's Today and 7 Days say what was merged, how long
  agents worked at it (`session.history`) and what it cost (`usage.tasks`, `OverviewCosts`). A piece of work is a branch
  with every chat that worked on it, or a chat on the main branch, and a goal's pieces are one line of the week; it is
  done once its pull request is merged, or its work committed where there is none. Its cost comes from the agents' logs,
  call by call at the API's price: dollars where the API is paid (`PaidBy`: a provider's key, or no plan), a share of
  the week where a plan is, and the two never add up. `kelp why <session>` says where its status came from and what led
  there (`history/<id>.trail`, kept with the session). Each turn starts with a snapshot of its folder (a tree object,
  `Git.snapshotTree`), kept under `refs/kelp/turns/<turn>` while the turn is listed (the last 20), and the state before
  an Undo Turn under `refs/kelp/undone/<session>` (with its reflog), so `git gc` keeps them; they go with the session.
  They are trees, not commits: `git log --all` doesn't show them, but `git push --mirror` would send them, so new files
  that look like secrets (`.env`, keys) stay out of them.
- **Tab**: anything shown in the editor area, addressed by a URI:
  `session:<id>`, `file:<path>#L12`, `diff:<path>`, `https://…`, `ext:<extension>/<view>`.
  Groups of tabs split right/down; drag tabs between groups or onto an edge to split.
  The model (`WorkspaceLayout`, `TabURI`) is in WorkbenchKit, a library with tests and no AppKit, like VS Code's `common/`.
  WorkbenchKit holds the shell's model and what two built-ins share; a built-in's own pure logic sits in its folder
  (`DiffRows` in Git, `FileSync` in Files), tested beside it. Each module's tests
  are `<Module>Tests` (`BuiltinGitTests`), built with that feature and the shell alone; what needs several features at
  once is in KelpAppTests. What they share is AppTestKit, which knows no feature (`featuresTestsNameNoOtherFeature`).
- **Browser ownership**: a `kelp browser` page belongs to the chat kelpd says sent the command; its tab keeps that
  owner in its URI (`agentweb:?session=…&url=…`), so it is found again after a restart. It stands in no pane
  (`WorkspaceLayout.small`): a small live picture over its chat, until the user opens it, on a card over the chats
  (`Workbench.look`) or beside them. It is closed, moved and reopened with its chat. A subagent gets a page of its
  own on its `open`: Codex says which thread and call it is (`CODEX_THREAD_ID`, `CODEX_TOOL_CALL_ID`), Claude Code's
  is the running `kelp browser` command with those words. The user's login from Kelp's browser goes only to a site the
  user allowed (`browser.agentSites`, which agents can't set): `open --shared` asks on the agent's row, Allow keeps the
  site for every chat, and kelpd marks such an open (`yourLogin`, `BrowserRelay.login`) so the app opens it in a tab
  of the user's browser. Settings › Browser lists the sites; a page's Stop takes one back.
- **tmux session**: a terminal tab running `tmux new-session -A -s <name>` (`terminal:?tmux=<name>`, `session.create`'s
  `tmux`), picked from the sessions tmux has on the workspace's machine (`tmux.list`; a remote project's host) in
  File › Attach to tmux Session or "+". tmux keeps the session: after the daemon restarts the tab comes back paused and
  attaches again when shown, and closing it only detaches. With `terminal.tmux` on, every new terminal runs in a tmux
  session of its own (`kelp-tab-…`, left out of the picker), which ends when its tab is closed.
- **An agent typed into a terminal** (`claude` at the prompt) makes the terminal's session that agent's chat until it
  ends, then the terminal again (`Session.typed`). The shell integration has a function for each agent's command, which
  runs `kelp __agent`; that asks kelpd (`session.typed`, answered only to the terminal's own shell) and becomes the agent
  in the same process. It runs as typed, on the terminal's account and variables; Kelp adds its hooks, skills and servers.
  `claude -p`, a subcommand and `command claude` pass through. One started by its path, by a script, over ssh or in tmux
  stays a terminal's program, with the status it reports itself (OSC 7501).
- **Status on a host**: `kelp` isn't there, so Claude Code gets hooks on its command line that write OSC 7501 themselves,
  through tmux, which swallows what an agent writes (`Hooks.hostSettingsJSON`, `allow-passthrough`). The last report also
  stays in a tmux option, and each connection starts by printing it, so a turn that ended while the connection was down
  still shows. tmux sends only the cells that changed, so a menu's options are picked by number. Without tmux the agent
  answers the terminal's probe and reports for itself; an agent with neither is read from the screen.
- **`kelp browser` from a host** (an agent in tmux there, `HostBrowser.wanted`): as it starts, one ssh call puts
  `/tmp/kelp-<uid>` on the host (0700, never the home folder: `bin/kelp`, a sh script that knows `kelp browser`, `kelp
  open` and a goal's task's `kelp tree draft|prove|main` (`HostBrowser+Tasks.swift`, its files read there), and
  the browser skill as a plugin folder, `HostKelp`), and the open connection brings a socket there to one of the
  session's here (`ssh -O forward -R`, no new login). kelpd reads the words as the CLI does (`BrowserWords`) and answers
  as that session's agent (`Daemon.answerFromHost`); the socket does nothing else. The page is on the host's network:
  `open localhost:3000` forwards the port (`Forwards`), and the page loads the rest through a SOCKS proxy on the
  connection (`ssh -O forward -D`), because WebKit never sends loopback through a proxy. This Mac's loopback is closed to
  the page but for the forwarded ports (a content rule, `BrowserTab.onHost`), and the host shows before the address.
  Files cross over the connection: an upload is read there, a screenshot, recording or download is copied there.
  `--shared` and `preview:` are refused from a host. Without a connection the script says Kelp isn't there.
- **A page an agent drives from a host** keeps nothing between runs: after a restart it stays blank until the host's
  next `kelp browser open` brings its proxy back.
- **Remote agents** run in a tmux session of their own on the host when it has tmux (`Session.tmux`,
  `RemoteHost.command(_:inTmux:)`): the agent keeps working through a dropped connection or a daemon restart, a wake or
  Restart attaches to it again ("Connection lost" › Reconnect), closing the tab ends it. After attaching, tmux's redraw
  doesn't count as a turn.

## Contribution points (built-in Swift extensions and `extension.json` folders use the same ones, the rows marked built-ins only aside)
| Point | Where it shows |
| --- | --- |
| panels | right inspector (selector icons) |
| editors | center tab types, listed in each pane's "+" menu and the empty workspace |
| commands | command palette (⇧⌘P), menus, key bindings, `kelp run <id>` |
| settings | Settings window (generated forms) and `~/.kelp/settings.json`; a row says what its options are called and how they show (`labels`, `look`), a built-in's setting brings what only its code knows of its choices (`choices`: the agents installed and their names, a pictured setting's drawings), and its section its tile's colour and previews (`tint`, `previews`), so the window names no built-in's key or section |
| themes | Appearance settings; build the window round the terminal and editor, and color all three |
| iconThemes | file icons, picked in Settings › Appearance › File Icon Theme, from a VS Code file icon theme |
| agents | agent CLIs offered in the "+" menu and the empty workspace |
| languages | file tabs: completion and jump to definition from the language server; Run File, Test at Cursor and Format Document (⌘R / ⌘U without project commands) (built in: Swift, TS/JS, Python, Go, Rust) |
| tabs (built-ins only) | a tab for a URI scheme of its own (`vm:`, `host:`, `cilog:`); its tabs an agent drives (`driven`: a page), which wear the agent's logo and card and glow while it acts; whether they are web pages (`isPage`), which the sidebar lists under their screen and which sleep while hidden (`SleepingTab`: Kelp's browser decides when, the editor keeps what opens them again) |
| sidebarSections (built-ins only) | a block of its own under the projects (Machines), made while it's on; a `foot` one under all the rest (the plan limits) |
| rowMarks (built-ins only) | marks on rows (`RowMark`): on an agent's row in its chip's place, the machine it runs a command in (Machines'), or a button beside its dots, the page it drives, lighting its subagents' dots (Browser's); on an agent's tile in the Dock strip, its workspace's CI (Git's) |
| agentCards (built-ins only) | a part of an agent's hover card under what the card says of it (the page it drives, Browser's) |
| chatLines (built-ins only) | lines over a chat about what of the user's it was let into, each with the button that ends that (the page given to it and Take Back, Browser's, while the page itself, whose address says so, is out of sight) |
| quickPrefixes (built-ins only) | ⌘P's list for what's typed after a character of the built-in's ("#": the project's open pull requests, Issues', from their watch) |
| quickSections (built-ins only) | rows under a heading of their own after ⌘P's matches, asked for again on every key ("In Terminal Output": the open terminals and agents that printed what's typed, Agents') |
| subagentSteps (built-ins only) | a subagent's last command in the built-in's words on its agent's card ("Browser · clicks “Pay now”") |
| events (built-ins only) | a daemon event the shell keeps nothing of, heard as it comes, the first built-in that takes it ending the round: a page a session printed, a port another program holds (Run's), an agent's `kelp browser` command (Browser's; none takes it, and the command is told the Browser is off) |
| rowMenu (built-ins only) | items at the top of a sidebar row's menu, each ending with its separator (a merged PR's "Switch to main and Pull", a server's own) |
| sessionHidden (built-ins only) | sessions it keeps running with no tab and no sidebar row (Run's runs put away in the Run menu) |
| branch (built-ins only) | the window bar's branch chip: what runs on the branch, the popover a click opens (Git's sync); the top of a project's menu for its folder's branch (a merged PR's switch) |
| ci (built-ins only) | a folder's CI and pull request marks beside its sidebar row, in ⌃Tab and on the window bar ("#12"): what they say, where a click goes, the PR in its hover card, the branch chip menu's Create Pull Request and CI items (Git's); none, and no CI or PR shows |
| pushed (built-ins only) | each reading the daemon pushes, as it lands, not only the latest (a limit's pace, its notifications) |
| plans (built-ins only) | what the plan limits say where the shell shows agents (Agents'): the note beside each agent where agents are chosen ("92 % · 3:40pm", the "+" menu and the empty workspace), the warning under the first-task field with the agent to start instead, and of a session a limit stopped its row's line ("Limit: resets 3pm"), its title under its parent and its notification; none, and nothing of plans shows |
| servers (built-ins only) | the sidebar's server cards: the header over a host's projects, its menu, a remote project's menu items and hover card (Servers); none, and remote projects are plain rows |
| launched (built-ins only) | run once when Kelp has started, its window up: what a built-in keeps going by itself (Agents' strip over the Dock) |
| dockMenu (built-ins only) | items of its own in the Dock icon's menu, under New Chat (hide the agent strip for an hour, or bring it back) |
| dockUsage (built-ins only) | the Dock icon's Plan Usage face, the fullest limit (Agents'); none, and the plain icon |
| place (built-ins only) | the user's web pages in the main window (`WindowPlace`, `Halves`): a click on a tab gives them all of it and a click on a chat gives it to the chats; side by side, with a wall between the two, both stand when asked for (a key, ⌥, a button in each half's bar), and then a click changes only its own half; who gives way when there isn't room for all of it are the rules in `Wall`, which give the pages their room (`PageRoom`); its tabs are a panel (`PanelRole.pages`) that leads the inspector's icons, with the pages used last under them (Browser's); none, and the window has the chats alone |
| runs (built-ins only) | what runs in a workspace (Run): the window bar's run chip and the page it serves, the Run menu's project commands, a run's tab (its look, port and Hide in Run Menu), the "+" menu's and the empty workspace's Run rows, the hover card's pages, a run's printed page, a new workspace's setup; none, and every session is a row and a tab |
| statistics (built-ins only) | what went on in a project, at the foot of its empty workspace (Agents'): a view, read after the page is shown, or none when there is nothing to count; not asked for a project on a server |
| fileView (built-ins only) | a file shown inside another built-in's page, to read and not to change, as a tab shows it (Files'; Servers' page shows a server's files with it) |
| pageField (built-ins only) | the words of a Markdown page to write on inside another built-in's page (`PageField`), saved as they're typed and put together with what agents write (Files'; a task's page holds its notes and steps in it) |
| skills (built-ins only) | a skill for agents about the built-in's feature (`SkillSpec`: Machines' `kelp vm`, Databases' `kelp db`, Browser's, Files' artifacts, Agents' terminals and child agents), written with the shell's own two (`AgentSkills`); off with its built-in |
| tasks (built-ins only) | what another built-in's list of tasks does with one (`ListedTasks`: the Tasks tab's row and menu, opening its page, handing it to an agent): the Issues panel's Tasks source, a page's task lines (Tasks') |

A panel may say what it shows (`PanelSpec.role`: `.changes`, `.checks`), so the shell and the built-ins ask for "the changes"
or "the checks" (after a pull, from a row's CI mark) without naming whose panel that is; a built-in off by default says so
(`Builtin(offByDefault:)`). The shell names a built-in, a panel or a command of one only where
`theShellNamesNoBuiltinByString` counts it (five places, a ceiling that only goes down), the menu bar's layout by
command id aside.

Every action of the app is a command with an id (`workbench.toggleSidebar`, `editor.saveAll`, `agents.new`…), as in
VS Code and Zed: the menu bar is laid out by id (`AppDelegate.buildMenu`), settings.json `keys` rebinds by id, and agents
run the same ids with `kelp run`.

Built-ins (Agents, Files, Run, Git, Issues, Browser, Activity, Routines, Machines, Servers, Databases, Work, Tasks) can be turned off like any other extension. Each is a
module of its own (`Sources/Builtins/<Feature>`, target `Builtin<Feature>`) that depends on KelpKit — the shell — and on
no other built-in. It sees only what KelpKit declares `package`: the contribution types (`TabContent`, `PanelSpec`,
`CommandSpec`…), `AppModel` and its one error path, `app.workbench` (open a URI, show a panel), shared views and
helpers. The shell can't name a built-in either: the app's target alone lists them (`Builtins.all`, handed to `runApp`).

The main window stands above both, in `KelpWindow`: the sidebar, the inspector, the columns, the menu bar and the app's
delegate. No built-in depends on it, so the compiler keeps a feature from reaching into it, and a new declaration in the
sidebar compiles the window's own files again and no feature's. The shell reaches it through `Workbench` alone, as a
`ShellWindow`. What only the window has of KelpKit is marked `@_spi(Window) public` there, and a built-in that names one
doesn't compile. (A property of an `@Observable` type can't be marked so and is `package`.) A test that looks inside the
shell writes `@_spi(Window) @testable import KelpKit`.

Kelp ships no example extensions: user extensions live in `~/.kelp/extensions/<id>/` — see
[extensions.md](extensions.md) — and can be turned off or removed.

What every view is drawn with is DesignKit, a module the shell, EditorKit and the built-ins share (it doesn't count
against KelpKit's `package` ceiling): the design system's sizes (`Metrics`, `Motion`: `Motion.duration` is
0 under Reduce Motion), text that follows Settings › Appearance › Text size (`TextSize`, `NSFont.ui` / `uiDigits` /
`uiMono`: everything but code), colours (the text shades of the status colours, `gitLetter`, the three grey fills,
`NSColor(hex:)`) and the parts views are built from — a panel's header or a tab's toolbar (`Bar.panel`, `Bar.content`),
`IconButton`, the inspector's row (`ListRowView`), `EmptyStateView` (an error is one too), `FloatingCard` for what floats
over a tab, and the find bar's ↑ ↓ (`NSSegmentedControl.steps`). A panel takes these instead of measuring its own, so
every panel looks like one; the rules behind them are in the Kelp design system.

Two kits draw them. The window, its lists and tables, the editor and the terminal are AppKit, and follow the model with
`track { … }`. A part that's a small form or a card of its own (settings pages, a machine's row and tab, usage, a hover
card) is a SwiftUI view, hosted in an `NSHostingView`, and reads the same `@Observable` model directly; its DesignKit
parts are the SwiftUI ones beside their AppKit twins (`Segments`, `PointerStyle`, `LoadingLine`, the text shades). A new
view goes where its neighbours are: in a list or a pane, AppKit; a self-contained page or card, SwiftUI.

## Markdown files
A Markdown file opens on the page it reads as, and is written there. It's the same text view and the same text as in
Markdown, so undo, find, autosave and an agent's edits don't know the difference: `CodeEditor.showsPage` only changes the look.
- `Markdown/Page` works on plain text. `PageMap` reads it into rows (a paragraph, an item, a line of code), styles and the
  marks to hide; `PageWriter` turns a key, a paste or a style into the few characters that change, so Kelp never tidies
  the rest of a file.
- `EditorKit/Page` gives hidden marks no glyphs, lays the rows out and draws what isn't words (bullets, boxes, quotes).
- A block is a paragraph, an item with what's inside it, or a heading with its section. The "/" list (`PageSlash`), the
  handle in the margin (`PageHandle`), its menu (`PageBlockMenu`), "Text ▾" over a selection and ⌥↑ ⌥↓ all go through
  `PageWriter`: turn, move, duplicate, delete, insert.
- A pasted, dropped or chosen picture is written beside the file (`MarkdownTab.savePicture`) and linked by a relative path.
- Tables, pictures, diagrams, formulas and HTML are pictures taken of one web page off screen (`KelpKit/Shared/PageDrawer`),
  in the look of the preview; a click shows their Markdown.
- A click on a table opens its cells instead. `PageTable` finds them in the text, each is written in as a paragraph of its
  own by the same `PageWriter`, and `PageGrid` puts their words side by side as lines of the one text view.

Agents' pages, Kelp's help and files over 120,000 characters keep the preview (`MarkdownTab.canWriteOnPage`).

## Source Control
The Git built-in is a VS Code-style Source Control panel (`Sources/Builtins/Git/SourceControl.swift`): branch menu, commit box
(Commit / Commit & Push / Amend), Merge / Staged / Changes sections with stage, unstage and discard, and a history graph
whose lanes GitKit computes (`GitKit/GraphLanes.swift`). Rows open `diff:` tabs, side by side or inline with hunk staging.
Git runs in the daemon (`Daemon/SourceControl/GitHandlers.swift`: `git.branches`, `git.switch`, `git.graph`, `git.commitFiles`,
`git.discard`, `git.remote`, `git.stash` …), never on the main thread.

## Tasks
A task is a `- [ ]` line on a Markdown page in a project's `.kelp/artifacts`: the project's list (`tasks/doc.md`, made
with the first task) or a page a task grew into, made with the first words or files put on it. Its notes and steps are
written in place on the task's page (`TaskWords`, over a `PageField`), which shows its title and its facts apart from
them (`TaskText`). The file is the record: no store keeps tasks. How a line reads and is written, its id, chats, issue and state, is `TaskLines` (Core, pure), which
the daemon, the Tasks built-in and the CLI share; what the lists show (`TaskRow`, `TaskSource`, `TaskViews`) is pure
too, beside it.

kelpd writes the lines (`task.add`, `task.change`, `TaskStore`), one change at a time under `TaskLines.lock`, since
each reads a page whole and writes it back. A move writes the page it goes to before the one it leaves. An agent's
calls keep to the project it works in (`ensureOwn`, `Paths.inside`), and what it adds is `proposed`, at most
`TaskAdd.proposalsPerTurn` a turn, until the person takes it. The person closes a task on the list; an agent ticks the
steps under it and the steps on a page its task grew into. Agents use it through `kelp task list|show|add|done` and the
Tasks skill; a chat started for a task gets `KELP_TASK`. The app follows a project's pages through the `tasks` watch
(`TasksEvent`), read when its `.kelp/artifacts` changes. The Tasks built-in draws the tab and acts on a task, and the
Issues panel and pages reach those through `ListedTasks`.

## Settings
`~/.kelp/settings.json`, owned by the daemon (`settings.get` / `settings.set`, `event.settings`
on change, also when the file is edited by hand). Flat dotted keys, VS Code style. A setting is declared once, its key
with its default (`Setting`, in `SettingKeys`: Core's for what the daemon, the CLI or the shell reads, an extension of it
in the module that alone reads one), and read by that declaration: `app.settings[SettingKeys.wordWrap]` in the app,
`settings[SettingKeys.keepAwake]` in the daemon. A value of another type reads as the default. Its row in Settings
(`Builtins.s`) takes the declaration too, so the window shows the default the code reads (ArchitectureTests
`settingsAreReadByTheirDeclaration`).

## AI agents and the IDE: skills
Every agent session gets `KELP_SOCKET` and the `kelp` CLI on PATH (open files/URLs, settings, extensions,
`ui state`; `kelp call <method> <json>` for a method with no command of its own, held to the same rules). What an agent should *do* with it comes from skills the app writes as Claude Code plugins in
`~/.kelp/agent-skills/` (`AgentSkills`): the shell's **kelp-extensions** (this repo's docs/extensions.md: where an
extension goes, its format, how to reload) and **kelp-settings** (every setting key, generated from the registry, and
how to change it), and each built-in's own about its feature (the `skills` contribution). The daemon loads that folder per Claude session with `--plugin-dir`; turning a skill off in
Settings › Agents removes it. Nothing is written to the agent's own config. The app reloads extensions when their
files change.

## Talking to agents
`SpeechKit` hears and speaks, on this Mac and with nothing of Apple's speech services: `Ears` is TinyASR, `Mouth` is Pokka
Mini, both Apache-2.0 and both behind one C library built by `scripts/build-voice.sh` (`Vendor/KelpVoice.xcframework`).
Their models are files pinned by commit and checksum (`SpeechModel+Files.swift`), downloaded into `~/.kelp/voice` on first
use. `SoundLine` is the microphone and the loudspeaker; in a call it takes what Kelp says out of what it hears.

Dictation (`Builtins/Agents/Voice/Voice.swift`) writes what is heard in the chat's field and sends nothing.

A call (`Call.swift`) has a layer between the person and the agent, because an agent takes minutes and writes for the eye:

1. The recognizer tells a quarter of a second into a silence whether the person is through. `Call` asks right then, and drops
   the answer if they go on.
2. kelpd keeps one small Claude model running for the call (`Speakers.swift`, `session.speak`). It is told what was said and
   what happened in the chat, and answers with one word of what to do and what to say (`CallReply`): wait, ignore, answer,
   give the agent its work, change or stop that, be silent, hang up. It has no tools.
3. The first sentence is spoken while the next is written. Sounds over it make it quieter; two words stop it, and the model
   is told what wasn't heard.
4. The agent's results, questions and long work come to the call as news, told when nobody speaks.

Permissions are never given by voice: only a question the agent put in its own words is answered aloud
(`ChatModel.needsClick`). An agent other than Claude Code, or one on another machine, has no such model: it gets the words as
they are, and the start of each answer is read.

## UI ↔ daemon
The app talks to the daemon only through JSON-RPC. IDE actions requested by agents go
`kelp` → daemon `ui.*` → `event.ui` to the app. The app publishes what it shows with
`ui.publish` so agents can ask (`ui.state`).
Core is what the app and the daemon say to each other, and everything imports it: a declaration added there compiles all of
Kelp again. What few files use is in a part of it, a module of its own (`CoreDatabases`, `CorePhone`, `CoreUsage`,
`CorePasswords`, `CoreMachines`), and compiles only those files. So a part doesn't extend a type from outside itself, nor
declare an operator: either would tie it to every file that uses that type or operator. The same goes for everyone's types
(String, Data, Array, Session) in the other shared modules: Core itself, Agents, AgentData, GitKit, Markdown, EditorKit
(`sharedModulesReachOnlyThoseWhoUseThem`). What those types need stands below Core, in `CoreBasics`, which Core brings with
it and which hardly ever changes. The list of all events stands above the parts, in `CoreEvents`.

The daemon's API is written down in `Sources/Core/Resources/rpc.json` (OpenRPC, shown by `kelp schema`). It's read from the
types and their comments by `Tests/DaemonTests/RPCSchemaTests.swift`, which fails when a method or field goes or changes
type; new ones go in with `KELP_WRITE_SCHEMA=1 swift test --filter rpcSchema`. An `InternalMethod` is for Kelp's own window
and tools: another client gets no promise about it.
What it restores that names the daemon's records — each workspace's layout (`layout/<id>`), the sidebar's order, pins
and folds, the last workspace — is in the daemon's database (`state.get` / `state.set`, the app's `UIState`), like Zed's
workspace DB: each `KELP_HOME` has its own, and removing a workspace removes its layout. Per-Mac view preferences
(panel sizes, inline diffs…) stay in UserDefaults. An agent may read it (`StateGet.fence`), but not which pages the user
has open (`browser.…`).

The app doesn't ask the daemon again and again: it watches. Records come as they change — `event.session`,
`event.repo`, `event.worktree`, `event.removed` (every write of the store reports itself, `Store.changed`; a deleted
session too) — and the lists are read once, at connect. An action doesn't read them again: a record its handler
writes goes out on the caller's connection before the reply, so the caller finds it in the lists when the reply lands
(a session's reply goes in as it is, `upsert`). The client decodes each event once, on its reader thread, as
its type (`RPCClient.onEvent`); the main actor gets the value. Its writes are queued, so the main thread never waits on
the socket. A new connection hears no broadcast until its first request: it may be `kelp attach`'s byte stream.
What has no record of its own is a topic a view watches while it's on screen (`watch.start` / `watch.stop`, `WatchTopic`): a workspace's git (read when its files change, FSEvents in the daemon), its
ports, every session's CPU and memory, the branch's CI runs and pull request, an agent's context (the ring on its tab: the agents of the workspace on screen), the plan limits, a
file's version (its stamp only: `event.file`) and a workspace's file list (`event.files`). The
daemon reads a topic once for all its watchers, only while someone watches, and pushes it (`event.git`, `event.ports`…)
only when it changed; the app counts its watchers (`AppModel.watch`, `Watched`) and keeps the latest of each kind in a
store of its own (`app.latest(CIEvent.self, workspace)`, by the event's `Pushed` conformance in KelpKit: its key, the
topic that forgets it), so a reader re-renders for its kind only and a new kind touches no file of the shell; what the
shell does with each new one beside showing it (a parked agent's failed run) is `AppModel.landed`, for that one
reading, and a built-in hears each one there too (`Contributions.pushed`: the Agents built-in's limits forecast). Watching what's watched again (`watchAgain`) reads it now: after a commit, a push, a machine made or started — the one source, not a copy patched.
Clocks left in the app are its own (relative times, "still loading" hints, reconnecting) — ArchitectureTests lists them.
A project's files are the daemon's too: the Files panel's tree is the pushed list, and its moves, trashes, copies and
new files are `files.*` calls (a remote project's refused there, with why). What the app still reads or checks itself
(its own folders, a viewer's bytes, whether a path is there) ArchitectureTests lists with why.

Inside the app there is one way to learn that something changed, like Zed's observed entities: state — anything with
a current value (sessions, settings, text size, the editor theme, the tab on screen) — is `@Observable`, and AppKit code
follows the parts it reads with `track { value } changed: { … }` (once now, then after each change, on the next
run-loop turn; `owner:` ends it with a tab). Events that carry data and have no value to re-read (a clone's progress
line, a dev server's URL, an agent's status change as it happens) are direct calls when their one receiver is reachable,
else a `NotificationCenter` name.

## Concurrency and ordering (the daemon)
- **Parts.** `Daemon` is the connections, the method registry (`Daemon.methods`) and the services it puts together,
  each keeping its own state under its own locks and given what it uses at init (none names `Daemon`):
  `AgentUsage` (what agents leave on disk: conversations, token usage, context windows, plan limits), `Forges` (pull
  requests by branch, running clones, the trackers' clients and their keychain secrets), `Workspaces` (their records, the
  branches they follow, the `.kelp.yaml` files the user trusts), `SourceControl` (git, the files lists and review
  comments: the records, the hosts, what a discard threw away for its Undo), `Watches` (what clients watch, read through
  a hook the daemon sets), `Sessions` (which run, starting, waking, pausing and deleting them, their tmux, keeping the Mac
  awake), `Callers` (who calls), `PRFollows` (pull requests seen through to their merge, and with them the task trees,
  `Trees`). `Sessions` holds its parts, each one a service of its own for the handlers that use only it: `SessionSetup`
  (what a session starts with: its manifest, command line, environment, hooks, account, Kelp's skills),
  `SessionProcesses` (what runs under the sessions: ports, CPU and memory, a remote project's forwarded ports, a host's
  load), `Turns` (the snapshot each agent's turn began with, for its diff, undo and redo), `PermissionWaits` (a
  permission question's hook waiting for Allow or Deny); and `ExtensionEvents` (what extensions
  run and the phone hears when an agent asks, finishes or fails), `PhoneBridge` (the agents on a paired phone: it serves
  the phone's page itself on a port of localhost (`PhoneServer`, which Tailscale or the user's own tunnel brings the
  phone to), or keeps a connection to a relay that passes the phone's sealed calls; it answers them as the user (the
  agents and their conversations, Allow, a reply, Stop, starting an agent where Settings allow it), and sends Web Push itself;
  off until Settings › Phone turns it on; docs/phone.md), `AgentUpdates` (Claude Code restarted into its update),
  and in `Workspaces`, `Databases` (a project's databases, found in its files or added by hand, and what ran on them).
  `LSPHost` runs the language servers (one per project and server command) and the editor's code suggestions: the
  models on this Mac (`LocalModels`: Ollama, LM Studio or a llama-server), the cloud providers' keys in the login keychain
  (`CloudModels`) and the next edit's llama-server (`NextEditServer`). `PageEditor` downloads and runs the editor of pages
  from claude.ai (Open Artifacts), and gives it a copy of each page (`PageEditorCopy`). `FileService` (files.*, here or on a remote
  project's host), `SourceControl` and `VMService` (the machines agents run commands in, each run by its own kelp-vm)
  are made for each call from what they need, and keep no state of their own.
  A method's handler is handed one service (`Handled.Service`: `handle(_ sessions: Sessions)`), never the daemon, so it
  reaches only what that service holds; each service's projection from the daemon is in one place (`DaemonService`).
  A service that needs only part of `Sessions` keeps that part (`WorkspaceSessions`, `AgentAsks`, the live table:
  `Sessions/SessionParts.swift`); one that keeps all of `Sessions` answers for it, and its handlers count as Sessions'
  (`DaemonShapeTests`). A new method in a family that exists takes three files and a test: its type in Core or the part of
  it its family is in (`*Methods.swift`), its handler beside its service, in its family's list there (its `fence`, and `agents` if an
  agent's program may call it), rpc.json (written by the schema test), and a test that calls it
  (`everyMethodIsCalledByATest`). A new family also adds its list to `Daemon.methods` (Handlers.swift).
  Its home (`Daemon(root:)`) is all the daemon takes from outside: its paths, which project folders are remote ones
  (`Remotes`) and how their ssh connections are shared come from it, never from the environment or a static
  (`theDaemonKeepsNoProcessGlobals`).
- **Threads.** Each connection has a reader thread. A request runs in a task of its own; one that blocks (git, gh, ssh,
  files) moves to a thread of its own through `offload`, so a slow host never holds Swift's cooperative pool; at most
  128 run at once, the rest wait their turn. An async handler (`AsyncHandled`) runs its programs through the same slots
  (`offloads.run`), never the async `Subprocess.run`, which starts a thread past them
  (`theDaemonRunsProgramsThroughItsSlots`); only a machine's making, hours long and carried over an update, has threads
  of its own (`VMService.blocking`). A quick one (`Handled.quick`: `session.hook`, `session.report`,
  `state.get`…) takes no turn: it starts no program (`Subprocess.quickOnly` fails one that would). Store writes and the
  events they push go one at a time, in commit order. Accepting connections and the ticker (twice a second while a session runs, every 5 s otherwise: session ticks, keep-awake, pausing idle agents, restarting finished ones into a Claude Code update; settings.json is watched with FSEvents) have their own
  queues.
- **Ordering.** Replies to one connection can come back in any order, as in JSON-RPC and LSP; clients match them by id.
  What is only right in the order it was sent says so on its type (`Answered.inOrder`: keystrokes `session.write`,
  `session.resize`, `state.set`, `ui.publish`, `settings.set`, `session.send`, `watch.start`, `lsp.change`…; the list is
  pinned by `theInOrderMethodsAreTheKnownOnes`) and runs on the reader thread, one after another, call or notification; a
  call's reply goes out in that order. A method is one of three by its type: in order, quick or blocking, never two. A session's status changes run in order on its
  own queue (`LiveSession.inOrder`). `session.stream`, the one method the reader knows by name, turns its connection into
  a raw byte pipe; `session.attach` of a live session answers itself, its history queued under the session's lock, so no
  live output gets ahead of it. Every method is in one registry (`Daemon.methods`); a result is encoded once, straight
  into its reply, and the client decodes it as its type from the reply's bytes. Events (`event.*`) are typed too
  (`RPCEvent` in Core), one encode each; a connection that asked for none (`client.events`, `kelp attach`'s control
  connection) gets no broadcasts.
- **Writes to a client** leave in order from that connection's own queue. A client whose writes make no progress for
  30 s is hung up on, and so is one more than 256 MiB behind.
- **Locks**, outermost first: a session's wake lock (`Sessions.wakeLocks`; several are taken in id order) → `Sessions.live` →
  `Clients` → a session's own lock → a `Connection`'s. A session's lock is never held while another session's is taken.
  Everything about a session that changes is one struct (`LiveSession.State`) under that lock, touched only inside
  `withLock`, so the compiler checks it; what it tells the daemon (`LiveSession.Callbacks`) is fixed at launch.
  `Workspaces.workspaceLock` makes listing workspaces and adding a missing one a single step (taken once, never again
  inside). It is held across git calls (each local project's current branch is read under it), so it's an `NSLock`, not
  an unfair lock. Its `trustLock` guards trusted-configs.json.
- **Deadlines.** Every git, gh and ssh run has a time limit (300 s by default) and is stopped with its children
  (`Subprocess`). A call waits for its reply as long as its method says (`RPCMethod.timeout`: 330 s, just past that;
  `repo.clone` waits for good, its Cancel stops it), so a reply that never comes fails the call instead of hanging it.
  Language-server requests time out.
- **Checked by** its tests, a module for each subject (`DaemonSessionsTests`, `DaemonPhoneTests`…; `DaemonTests` holds its
  socket, rules, store and methods; they share `DaemonTestKit`), which run against a real daemon with real PTYs and git, also under Thread Sanitizer nightly on main (and on `workflow_dispatch`).

## Speed budgets
CI holds two times on every pull request and push to main (`scripts/ui-smoke.sh`, its "UI smoke" step): the first
launch (daemon start, window, the snapshot's wait, quit) stays under 11 s, and the slowest of four workspace switches
under 120 ms, each switch timed by the app itself (`KELP_SWITCH`). Each budget is about 1.5 times CI's median over
seven runs, so a slowdown of half fails the step. A local run under load can raise them (`KELP_LAUNCH_BUDGET_MS`,
`KELP_SWITCH_BUDGET_MS`). What a time can't hold, ArchitectureTests does: the app doesn't poll the daemon (each clock
is listed). `KELP_HANG_WATCH=1` logs main-thread stalls when looking for one by hand.

When Kelp in front stops answering for 4 to 6 seconds, it writes where its main thread is to `<KELP_HOME>/freezes`, a
file per freeze, the last five kept (`FreezeWatch`): a force quit leaves no crash report. It reads that stack itself
(`ThreadStack`); all threads follow once macOS's `sample` is done, which can take long. The files stay on this Mac.
`log show --predicate 'subsystem == "dev.kelp" && category == "freeze"'` says when each began, and how long it took if
Kelp came back.

Two interactive paths are sensitive to the amount of data on screen. Browser action replies must not walk back
through the snapshot for each changed line: find their enclosing lines in linear time, outside the UI thread.
Rendering a server's projects and agents must not read `.kelp-remote` files or rebuild the set of workspaces
for each session.

## Machines
`kelp vm` gives agents Linux, macOS, Android and iOS machines. Each runs in a `kelp-vm` process of its own (one per
machine, by `kelp-vm.lock`), which kelpd starts detached and talks to over the machine folder's `ctl.sock`; in Kelp.app
it's an app of its own, `Contents/Helpers/Kelp Machine.app`, as a macOS machine's screen is its window. Linux and macOS
machines are Apple's Virtualization (`Sources/KelpVM`), Android the SDK's emulator, iOS a simulator driven by Kelp's
XCUITest runner. A command runs inside over the machine's own SSH (`kelp vm run`, marked with its session); a macOS
machine's screen is read and driven from the Mac's side, in turns by session. Idle, a machine pauses, then sleeps (its
state saved, `kelp-vm` gone), and wakes on the next command. Making one (download, install, first boot) is kelpd's
(`Sources/Daemon/Machines/`), its step in the folder's `creating`, taken up again by the next kelpd if one stopped midway.
An agent's `vm.create` asks the user on its row first (Allow / Deny, as a database change does); shutting one down or
deleting it stays the user's. A project's terminals can run in a machine (`machines.projects`, `SessionSetup.inMachine`).

## Databases
`db.*` runs every statement in kelpd: Postgres and MySQL over their own protocols at an address kelpd reaches (or a
port forwarded over SSH), through `psql`/`mysql` in a compose container that publishes no port, SQLite in kelpd (GRDB),
DuckDB through `duckdb -safe`, Appwrite over its REST API (a narrow SQL Kelp translates, `AppwriteWire`). No password
reaches an agent. A database's `agentAccess` says what agents may do there:
nothing (hidden), its structure (`db.schema`, row counts too; `db.query` and a tab of it are refused), read (in a
read-only transaction, a read-only file), ask (the change is tried and rolled back, then asked on the agent's row like
a permission dialog), or change freely; a production one is at most read. An asked change waits on its asking program
(`PermissionWaits.waitForKelp`): cut off (Esc, a tool's time limit), it isn't run by a late Allow; two asked at once
wait their turn, oldest first, and an Allow on a change's card, panel row or tab goes to that change
(`session.choose`'s `run`); what agents may do is read again after the answer, and the Allow is for the rows the trial
changed: where the change runs in kelpd (SQLite, over the wire) it's committed only if it changes as many, else nothing
is changed; through a client (DuckDB, a container's psql or mysql) a table changed while it was asked can change a
different number, so the question there says the number is only the trial's. A change inside a query (a WITH or
EXPLAIN ANALYZE around it, a function that writes) reports what it returns, not its rows: it's held to that count, and
its question says Kelp can't count the rows it changes. The card names a risky change (no WHERE, a DROP or TRUNCATE, a
dropped column, one Undo This Change couldn't put back: `ChangeRisk`), and `kelp db query` prints rows framed as data.
Allow All in This Chat (`db.allowAll`) lets a chat's next changes run without the question on every database that
asks; they are still tried first. An UPDATE or DELETE without WHERE, any DDL and a change Kelp can't try or count ask all
the same (`SQLText.alwaysAsks`). It is held in kelpd's memory with what each chat does at which database now
(`DatabaseAgents`, pushed as `event.agentDatabases` for the marks on tabs and rows), until Ask Again, the chat's end or
kelpd's.
A call past its time is stopped on the server too (MySQL's `KILL QUERY`, whose own limit stops only a SELECT), and
said as one that may have finished; the calls' deadlines are the work's own times added up (`DatabaseTimes`), so a
caller isn't told "timed out" of a change still made. A MySQL server that takes the connection and never greets is given
10 s. What kelpd reads of an answer stops at 32 MB, refused whole rather than sent as fewer rows. The
table tab's edits are the user's (`db.apply`, one transaction). Agents call only `db.list`, `db.schema` and `db.query`,
all three in their own workspaces; `databases.agents` (the default access) and the window's watch of the databases
are the user's. A database's tab reads as the user, so an agent's `kelp db open` opens one only of a database it could
read itself (`Databases.connection`: not a hidden one, nor one that shows agents its structure only, nor an address
from the project's files the user hasn't opened).

What read-only doesn't stop: a function the database runs with its owner's rights (a `SECURITY DEFINER` function that
writes), or what the user granted that role. It holds the
statement to one (`SQLText.single`, read every way its engine may read it), never MySQL's DDL as a read (MySQL commits
before it), and the agent to the database's own refusal; the role it connects as is what bounds it. On Postgres an
agent's COPY, DO block and the functions that reach the server's files or others' sessions (`lo_export`,
`pg_read_file`, `pg_terminate_backend`, `dblink`…) are refused by their text (`SQLText.pastTheDatabase`), and so
are the built-ins that run a query given as text (`query_to_xml`, `ts_stat`), whose query no text check reads, and
any name or text spelled in Unicode escapes (`U&"…"`), which the check couldn't read either; a function of the
database's own still gets past. On MySQL an agent's `INTO OUTFILE`/`DUMPFILE`, `LOAD_FILE()` and `LOAD DATA` are
refused by their text the same way. A production Postgres reached as a superuser refuses agents. An address found in
a project's files (a cloned repo's `.env`) on a host that isn't this Mac is dialled neither by the panel nor by an
agent's call until the user opens it (since kelpd started), and never gets the user's `~/.pgpass`.

## Who runs kelpd
launchd does, for a bundled Kelp (`ServiceHost`): the app hands it a job for this login, which runs Kelp's own program with
no window (`KelpApp --service`), and that runs kelpd. A kelpd the app starts itself is in the app's process group for macOS, and a
Force Quit from the Dock ends the whole group, agents included. kelpd runs under Kelp's program because macOS gives folder
access to the program it holds responsible, so the access stays Kelp's. The app still starts kelpd itself when launchd
can't, when Kelp is turned off in Login Items, and in a build outside a bundle. A kelpd that runs already is kept as it is:
one from before this moves under launchd the next time it starts afresh.

## Updates
An update replaces the app bundle while kelpd keeps running the old binary. The relaunched app sees that
(`daemon.info`'s `binaryMTime`) and calls `daemon.upgrade`: kelpd stops serving, saves each running session's record,
and runs the new kelpd at the same path in the same process (`posix_spawn` with `POSIX_SPAWN_SETEXEC`). The new kelpd gets
the listening socket, the home's lock and each session's terminal fd (`Handover`, `kelpd --adopt`). The agents stay this
process's children and keep working, and their output waits in the terminal for the few hundred milliseconds this takes.
The program above kelpd (`KelpApp --service`) sees its file removed and runs the new one the same way, kelpd still its
child: macOS can't check a program whose file is gone, and would refuse the terminals what the user allowed Kelp.
Connections drop; the app reconnects and its terminals attach again, the history read back from each session's log. The
new kelpd also reaps the old run's other programs (a git still running) once they end. Restart Background Service works
the same way, with the same binary. Before anything is given up, the new kelpd is asked (`kelpd --can-adopt`, in a home
of its own) and opens a copy of the store there, migrations and all: one that can't is refused while the agents still run
on the old one. Past the exec, a new kelpd that still fails to start (a full disk) ends the sessions, as a crash would. A
kelpd from before `daemon.upgrade` existed is restarted instead, which ends the sessions; the app asks first when any are
running.

## When the daemon misbehaves
- **Its log:** `log stream --predicate 'subsystem == "dev.kelp.daemon"'` (or Console.app). It logs what would otherwise
  fail without a trace: startup, store writes that fail (a full disk), failed requests (debug level), refused
  "only Kelp's window" calls with the program that asked, sessions that didn't start. Never terminal output, prompts,
  tokens or file contents.
- **Why it didn't start:** `<KELP_HOME>/kelpd.err` holds the reason (the lock held by another kelpd, a socket path over
  104 bytes, a database it can't open); the app's "background service isn't running" banner shows it, with the fix
  when one is known. The next daemon that starts removes it.

## What Kelp trusts (threat model)
**Trusted: the user and every process running as the user.** The daemon's socket is the user's own (0600 in a 0700
folder, the peer's uid checked). Agents run as the user and can run commands anyway, so Kelp doesn't try to contain a
hostile process of the same user (it could edit `~/.kelp`, drive the app with synthetic events, or skip Kelp entirely);
what it does keep is an agent's reach through Kelp itself to its own work (below).

What only Kelp's window may do — publish what's on screen (`ui.publish`), trust a project's commands (`scripts.trust`) or
its language servers (`state.set` of `lsp.*`) — each method says itself (`Fence.onlyFromKelp`), and the dispatcher
checks it for every call, by the program at the other end of the socket as the daemon accepted it (Limit: a process
of the user's that stops kelpd, connects and execs KelpApp, its socket kept by a child, passes for the window). A
status report (hooks, `kelp report`, herdr's) from a program running inside a session is for that session only
(`Fence.reportsFor`), so one agent can't mark another done or asking.

**An agent is held to its own sessions.** The daemon tells who calls by the caller's process (`Callers.caller`, a
`Caller`, looked up as it connects, in Daemon/Rules/CallerLookup.swift): the session it runs in, by its process tree or a
terminal it or a parent of it has, or for a tmux pane by who is attached to that tmux session; `kelpd` for a program kelpd
itself started (an extension's command or event, a repository's git hook, whatever they left running: kelpd leads its
own process session, where it can); `unknown` for one gone before it could be read. One whose session's record is gone
since (a restart deletes the old one's, and a connection outlives it) is held to an agent's rules, as who started that
session can't be read any more (`Store.forAnAgent`). It's the user's when Kelp can tell:
Kelp's window and its terminals, a terminal of Kelp's no agent is on the line of, a program that came from a system
service (an ancestor of another account that isn't a setuid program: `sshd`, cron; not `login`, which anyone can start),
or from an app that isn't a Kelp (Terminal, iTerm and its session server, an editor). The rest is `detached`, held to
an agent's rules: what left its terminal and every such ancestor behind (a double fork with `setsid`, `script` in the
background, `tmux new -d`, a launchd job), and a terminal Kelp can't trace to the user (`mosh-server`, a `screen`
reattached, a tmux server on a socket folder of its own). Whatever runs under a known agent's program (by the name it
was run as, or the script an interpreter runs: `node …/codex`) is that agent's, in any terminal: one the user typed in by
hand is held to an agent's rules as its terminal's session (`Caller.typedAgent`), reaching only what it starts there
(`typed:` on its line) and never typing into that terminal itself; and a job left in a Kelp terminal (its line cut at
launchd) is held so too, as who left it can't be told. Agents are known by name only (Kelp's presets): one run under
another name, or by a wrapper that doesn't keep it in its command line, is taken for what runs it. An agent may switch
the window to another workspace and take its picture (`kelp shot`, with the browser's pages and tabs painted over
(`keepFromAgents`), which the extensions skill uses to look at what it
built): what another session's terminal shows there, it sees. With tmux, a pane counts for the user's terminal attached
only while it's the one shown there, so an agent that types into the user's tmux (`tmux send-keys`) runs as the user,
and a script of the user's in a pane out of sight is held to an agent's rules. An agent another app runs (an editor's
assistant) is that app's, and so the user's; so is an app an agent builds and opens (`open build/Foo.app`): what that
app runs calls Kelp as the user. Agents, `kelpd`, `unknown` and
`detached` are held to `Daemon.allow`'s rules: they call only the methods agents use (`AgentRules.methods`, read off each
handler's `agents`, `.reads` or `.acts`; a method that says nothing is the user's: reading, their own sessions and hooks,
the IDE in their workspaces, what their skills use), act on their own session and
the ones they started (any session id a call names counts; a chat the user gave them by pasting its Copy Link,
`Session.given`, they may only read, with `session.text`, until either is closed), work in their own workspaces (and the ones they made,
`Worktree.madeBy`; any workspace id a call that acts names in a field of its own counts, what only reads (`.reads`) aside,
and one named another way, by the window, a path or a tab's address (`db:<workspace>/…`, `diff:<workspace>`), says so
with `inWorkspace`), open web pages with cookies of their own except on a site the user allowed (`kelp browser open`; a plain page tab is the
user's, logged in, and `kelp shot` would see it, so neither `ui.open`, ⇧⌘O (`scripts.openPage`, not one of `UICommand.forAgents`) nor a session started with
`openURLs`, whose printed page opens by itself, gives an agent one; a tab an agent opens names its workspace (`kelp
open` names the agent's own), never just the one on screen), make workspaces only in the project
they work in (`makesInProject`), add a routine there only once the user allows it on the agent's row (`RoutineSet`'s handler: a
new one, its name, prompt, agent and times all in the question; changing, running and deleting one stay the user's),
run only the app's commands that show something (`UICommand.forAgents`, ids no extension may take), start
sessions only under their own account (`profile`), set no setting of the
user's own (`SettingsSet.usersOnly`, the keyboard's included), never answer a question (one a hook said, until what
answers it comes, not a "working" the session says itself; or "trust this folder?" or a numbered menu on screen:
`LiveSession.asksSomething`; a question Kelp can't read on screen and no hook said it can't keep an agent's keys from,
and a program that sends a dialog's answering hooks by hand still un-says it); only a session speaks for itself.

What this is for: an agent's mistakes, and an agent steered by words it read (a page, an issue, a file) into asking Kelp
for what's the user's. It isn't a boundary against an agent set on getting around it: agents run as the user's account,
so one with a shell can write what Kelp keeps as the user can (its database, settings.json, a shell's startup file, an
agent's manifest in ~/.kelp/agents), make a bundle of its own to look like an app, add a cron line, put a window of its
own in front of the user in their tmux, or start an app for the user to watch run something (`open -a Terminal`). Holding that takes a sandbox around the agent itself, which Kelp doesn't add.

**A background client is an agent the user let into projects (`client.*`, `Caller.client`).** A bot's bridge or a launchd
job is `detached`, so it can start nothing in a project. The user lets one in with a token (`kelp client create`; kelpd
keeps its SHA-256, `ClientGrants`), which the program sends once per connection (`client.auth`). From then on every call
on that connection is held to the same rules as an agent's (`AgentRules`), with no session of its own: it acts on the
sessions it started (`client:<id>` on their line), and works in the workspaces it made or started a session in. In the
projects it was let into it also starts sessions and workspaces, and reads and shows any session. What it starts is an
agent's, as ever (`Store.forAnAgent`). What any agent may read of other projects (their lists, a workspace's diff), it may
too. `client.revoke` takes the token back and hangs up; what the client started goes on.

`--approvals` is a separate opt-in on a client grant. For `session.approval` and `session.decide` only, it reaches
a tool permission in any OMP, Codex or Antigravity chat of an explicitly named project. Both calls bind the live
chat to the checked workspace. OMP's answer goes to the timestamp-matched permission hook. Codex's hook input and
Antigravity's permission report require an unambiguous live menu, rechecked before a one-shot shortcut is written.
A local key, a newer question or a changed screen invalidates a queued decision. An agent in a session can't use
the grant. Kelp's questions, sign-in dialogs and persistent permissions still need the user.

**An OpenBot bot's chat is a session of the agent `openbot:<id>` (`Bots`).** The bot runs in OpenBot, so the session runs
nothing. kelpd reads what the bot does from OpenBot's database, never writing there (`AgentData/OpenBot`), and tells the
session as an agent's hooks would, so its marks, its card, the strip and the phone follow by themselves. What is typed in
the chat, and the answers to what the bot asks, go to OpenBot's own door for local programs on 127.0.0.1 (`OpenBotAPI`),
which starts OpenBot when it is closed. Only bots whose Local scripts switch is on are read; of the others, their
names, to connect them from (`ConnectBots`). Kelp never turns that switch on itself. The user's own chat with a bot is in
no workspace (`Session.isBotChat`). A job an agent gives it (`kelp session new --agent openbot:<id>`) is a child of
that agent's and follows only what was sent for it; its answer goes back as any child's does. Agents reach the bots only
that way: running a bot's routine is the user's (`BotsRunRoutine`).
A program in a session can't sign in (`AgentRules`), and kelpd drops `KELP_CLIENT_TOKEN` from its own environment as it
starts, so sessions don't inherit the token. Limit: a program that leaves its session behind (a double fork with
`setsid`) is `detached` like the client itself, so an agent set on it that finds the token signs in with it.

**A site the user allowed is the user's login for every agent.** Allow on a login question keeps the site in
`browser.agentSites` (Settings › Browser): from then on every agent, in every project and every later chat, opens it
with the user's login, without asking again, until the user removes it there or with a page's Stop. On that site an
agent can do through its own pages whatever the user can (on github.com: merge, change a repository's settings), the
things the fence refuses it over RPC, and `kelp browser` reads what those pages show. The question says so (`AgentSites.question`).

**Code suggestions send code only where the user chose.** With a model on this Mac (Settings › Editor › Code
suggestions), the code around the cursor stays on it. With a cloud provider it goes to that provider, with the key the
user saved in the login keychain (kelpd keeps it there, never in settings.json): Mercury's to api.inceptionlabs.ai
only, Codestral's to an https `*.mistral.ai` host only, a server of the user's own to the address they typed
(`CloudModels.request`). Where suggestions come from, the address and the models are the user's settings
(`editor.suggestion*` in `SettingsSet.usersOnly`), so an agent can't point the key, or the code, elsewhere; nor switch
the next edit on (`editor.nextEdit`), which has kelpd start llama-server and download its model (1.5 GB, from Hugging
Face) the first time. A file whose name says it holds secrets (`.env*`, keys, `.netrc`, `.npmrc`…:
`Suggestions.holdsSecrets`) is never shown to any model.

**The editor of claude.ai pages is a program Kelp downloads.** It comes when the user presses Comment on such a page: one
fixed version of Open Artifacts from npm, and Node from nodejs.org on a Mac without a new enough one, each unpacked only
when its SHA-512 is the one in `PageEditorTool`. It runs while such a page is open, with a home folder in Kelp's and an
environment of its own (`PageEditor.environment`): it sees no agent's config, sends no statistics and doesn't update
itself. A page is first shown from Kelp's copy with its code off (`PreviewLinks`); in the editor its code runs, in a
frame of another origin. Kelp's own bar there runs in a script world the page can't reach (`ClaudePageScript`). The page's
⋯ removes the editor again (`PageEditor.remove`), all but the pages' copies and what the user did on them.
A canvas's boards are programs that run as part of the editor, so what is left on one waits on this Mac (`PageWaiting`)
until the user has read it in Kelp's own sheet and sends it (`ClaudePageSheet`; the agent gets the words shown, made of the
same `PageNews`). An ordinary page's code is kept apart from the editor, and a comment on one goes to its chat at once. A
canvas is told only that the answer is in the chat, and a page of either kind opens a link only on the user's click.

**Extensions run commands only as the user allowed them.** One that runs anything (a command, an event, a page) is
asked about in Kelp's window when it's new and after any file in its folder changes (`ExtensionTrust`, a digest of the
folder in `extensions.trusted`, which only the window writes), and kelpd checks the same before each command and event:
one not in that record runs nothing. The window's first look adopts, once, those made before Kelp began to ask (0.10).

**Not trusted: what came from someone else** — a cloned repository's files and branches, a pull request, an issue or
review comment, a project's `.kelp.yaml`. Kelp keeps that from acting as the user:
- `.kelp.yaml` runs nothing (setup, tabs, shared links, recipes, issueCommand, a `layout.<name>` template's agents and
  commands) until the user trusts that exact text,
  shown in Kelp's window. The same holds for another tool's file read in its place (`ImportedConfig`: Conductor, Codex,
  Cursor…); only the KelpApp next to the daemon may grant it (`scripts.trust`, checked by the connecting
  program), so a repository's script or an agent's casual call can't.
- What a project's other files offer to run (package.json scripts, Makefile targets, compose services… `run.detect`)
  runs only when the user picks it in the run list or presses ⌘R after picking it once, with the command shown; opening
  a project runs nothing. `run.start` takes an option's id and runs the command as the file says it now.
- An agent's "trust this folder?" is answered for the user only where the agent already trusts the project and the
  branch doesn't change agent config (`.claude`, `.mcp.json`, …); a launch prompt never answers it or any startup menu.
- Issue, review and CI-log text is typed into the agent, not sent: the user reads it before the agent acts on it.
  Text typed for anyone is stripped of escape sequences and control keys (`LiveSession.typeable`).
- A child's report is the one exception: it's sent, as the parent started the child to hear back and may be alone. So what a
  child read reaches an agent with no person between. Its block can't close itself, the kelp-agents skill says it's data
  and not the user's word, and `agents.childReports` turns reports off for someone who wants no such path.
- Text sent to a session goes through one gate (`LiveSession.submit`): it waits while the agent is starting, while a
  question or numbered menu is on screen (its Enter would pick the default), and behind an unread draft (its Enter would
  submit the draft). Words to an agent go in as a paste, which none of them takes for an answer, and their Enter follows
  only once they stand in the agent's field or nothing is asked: what a question would take waits over the chat's field
  and is typed after the answer. A command (`/compact`) goes in as keys. An auto-answer is pressed only if its question
  is still on screen and nobody typed meanwhile; a banner's Allow / Deny only if the session still asks what the banner
  showed, and only that.
- Values go into shell commands as variables, never as command text (`ShellTemplate`); refs from clients that read as
  options are refused; paths go to git as literal pathspecs after `--`.
- A copy of an agent nobody watches runs nothing of a project's. The usage probe opens Kelp's own folder, and presses
  nothing while its copy asks a question. The hover card's /context opens the project with hooks and MCP servers off, and
  only when its agent config matches the base branch: `-p` asks nothing, and project hooks do run there.
- Language servers run a project's own code (build scripts, `Package.swift`, its `node_modules`' TypeScript), and
  formatters can (rustup takes the toolchain a repo names): neither runs in a project until the user trusts it in
  Kelp's window (a banner on its first file, like VS Code's Workspace Trust), the scratch workspace included. Only the window
  can record that trust (`state.set` of `lsp.*` checks the connecting program, as `scripts.trust` does). Language
  servers run in the daemon (`lsp.*`: one per project and server command, shared by every client, stopped a minute after
  its last file closes), which checks that trust itself before it starts one, whoever asks.
- Links clicked in a Markdown, notebook or PDF preview, or ⌘-clicked in a terminal, open web pages, plain files (as tabs) and
  mail only: a link to an app the repo ships (files from `git clone` carry no quarantine), a `.command` file or another
  app's scheme is refused. A preview's link to a file outside the projects asks first, as a `kelp://open` link does.
  ⌥⌘ on a path a program printed
  shows it in the Finder rather than opening it with its app.
- A program in a terminal can put text on the clipboard (OSC 52 writes: Claude Code copies that way over ssh), but that
  text can't run on the user's next ⌘V into a Kelp terminal that takes no bracketed pastes: such a paste is refused with a
  banner while the clipboard still holds the program's text. Pastes into other apps aren't guarded. OSC 52 reads and
  Kitty clipboard writes are refused; replayed history drops old OSC 52 copies. The user's own copy is unaffected.
- An extension's `open` action (and `kelp.open` in its page) can't turn data (an issue's fields) into a `terminal:` or
  `agent:` URI; only the extension's own template can name those, and values go into one as into its other actions: a
  command's as shell variables, an agent's prompt typed for the user to send, never into a tmux session's name.
- A repository's own git config (a folder that came as a download carries one) runs nothing on what Kelp runs by
  itself: no fsmonitor, no external diff or textconv in diffs, and its own `filter.*` drivers are off for reads (status,
  diff, log…). What the user does (add, commit, checkout, fetch) runs git as a terminal would, hooks and filters included.
- A remote project's marker counts only under `~/.kelp/remote`. gh and glab don't run in its folder here, which holds
  only that marker (their git would walk up into whatever repository holds it): one whose origin on the host is on
  GitHub gets gh on this Mac, with the user's own login, on that repository (`GH_REPO`, `HostRepo`); one on GitLab or
  elsewhere has no pull requests or CI yet (`Daemon.refuseRemoteForge`).

Tests run with their own `KELP_HOME`, agent config dirs, keychain service and git config, set as the test bundle
loads (`Tests/TestSupportC`), so no test reads or writes the user's own. Their sessions start through `kelp __ctty`
as under kelpd, so a test process that crashes or is killed takes its programs with it.
