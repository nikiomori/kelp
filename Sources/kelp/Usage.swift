import Core
import Foundation

/// What `usage` says about one command. A command line it doesn't describe stops before anything runs: `--help` prints
/// these lines, and a typo exits 2 with them.
struct Usage {
    /// The command's lines, with the lines that continue them.
    let text: String
    let command: String

    /// The lines whose first word names `command` (`merge|push` names both), each with the lines that continue it:
    /// those indented further, or starting with `|` or `[`.
    init?(_ command: String, in all: String = usage) {
        var lines: [String] = [], mine = false, indent = 0
        for line in all.split(separator: "\n") {
            let spaces = line.prefix { $0 == " " }.count
            if let names = Usage.names(line) { (mine, indent) = (names.contains(command), spaces) }
            if mine { lines.append(String(line.dropFirst(min(spaces, indent)))) }
        }
        guard !lines.isEmpty else { return nil }
        (text, self.command) = (lines.joined(separator: "\n"), command)
    }

    /// Where a command's free text starts: how many words come before it that aren't flags (the subcommand counts).
    /// From there every word is text (`kelp terminal send x npm test -- --watch`), never a flag. `commit add` has
    /// none: its files, then `-m`.
    static let freeText: [String: Int] = [
        "terminal send": 2, "report": 1, "commit": 0, "commit add": .max, "comment add": 3, "worktree note": 1,
        "session rename": 2, "settings set": 2, "run": 1, "call": 1, "task add": 1, "artifact new": 2,
        "artifact ask": 3, "artifact reply": 3, "artifact suggest": 2, "browser type": 2, "browser eval": 1,
        "browser ask": 1, "vm type": 2, "vm run": 2, "db query": 1, "ext search": 1
    ]

    /// The commands a line of `usage` starts, or nil for a line that continues the one before.
    static func names(_ line: Substring) -> [String]? {
        let indent = line.prefix { $0 == " " }.count
        guard indent <= 6, let first = line.dropFirst(indent).first, first.isLetter || first == "-" else { return nil }
        let word = line.dropFirst(indent).prefix { $0 != " " }
        return word.split(separator: "|").map(String.init).filter { $0.allSatisfy { $0.isLetter || $0 == "-" } }
    }

    /// The lines of the commands that start like `word`, for a mistyped command (`sesion`); all of `usage` when none
    /// does.
    static func near(_ word: String, in all: String = usage) -> String {
        let names = Set(all.split(separator: "\n").flatMap { Usage.names($0) ?? [] })
        let close = names.filter { word.count >= 3 && $0.hasPrefix(word.prefix(3)) }.sorted()
        return close.isEmpty ? all : close.compactMap { Usage($0, in: all)?.text }.joined(separator: "\n")
    }

    enum Verdict: Equatable {
        case help
        case unknown(String)
    }

    /// Whether the words after the command ask for help or hold a flag these lines don't name. Words after `--` are
    /// the command's own, and so are the word after a flag that takes a value (`--arg --oss`) and the command's free
    /// text once it starts (`freeText`). A word with a space in it is text, not a flag.
    func verdict(_ words: [String]) -> Verdict? {
        let sub = words.first { !$0.hasPrefix("-") }
        let textStarts = sub.flatMap { Usage.freeText["\(command) \($0)"] } ?? Usage.freeText[command]
        let flags = Set(text.matches(of: /--[a-z][a-z-]*/).map { String($0.output) })
        // `[--name value]` and `--name <value>`: what prose says of a flag (`with --outlive it's a tab`) isn't a value.
        let valued = Set(
            text.matches(of: /\[(--[a-z][a-z-]*) [^\]|]|(--[a-z][a-z-]*) </).compactMap {
                ($0.output.1 ?? $0.output.2).map(String.init)
            })
        var value = false, before = 0
        for word in words {
            if value {
                value = false
                continue
            }
            if word == "--" { return nil }
            if word == "--help" || word == "-h" { return .help }
            if !word.hasPrefix("-") || word.contains(" ") {   // not a flag: past `textStarts` of them, the rest is text
                if let textStarts, before >= textStarts { return nil }
                before += 1
                continue
            }
            guard word.hasPrefix("--") else { continue }   // a command's own short flag (`-m`)
            guard flags.contains(word) else { return .unknown(word) }
            value = valued.contains(word)
        }
        return nil
    }
}

extension Main {
    /// Stops a command line that `usage` doesn't describe before anything runs: `--help` prints the command's lines,
    /// and an unknown command or flag exits 2 with them. (`kelp commit --help` once committed everything, with that
    /// message.)
    static func vet(_ cmd: String) {
        guard let lines = Usage(cmd) else { misuse("no command “\(cmd)”", Usage.near(cmd)) }
        switch lines.verdict(args) {
        case .help?:
            print(lines.text)
            exit(0)
        case .unknown(let flag)?: misuse("\(cmd) has no \(flag)", lines.text)
        case nil: break
        }
    }

    /// A subcommand `cmd` doesn't have, or none given: exits 2 with `cmd`'s lines.
    static func misuse(_ cmd: String, _ sub: String?) -> Never {
        misuse(sub.map { "no command “\(cmd) \($0)”" } ?? "\(cmd) needs a command", Usage(cmd)?.text ?? usage)
    }

    /// A command line kelp can't read: says why and how it goes, on stderr, and exits 2.
    static func misuse(_ why: String, _ lines: String) -> Never {
        FileHandle.standardError.write(Data("kelp: \(why)\nusage:\n\(lines)\n".utf8))
        exit(2)
    }

    /// Returns the one id `prefix` starts, or exits 3 listing what it could have meant: the ids it starts, or when it
    /// starts none, every id. `row` describes an id there.
    static func unique(_ prefix: String, among ids: [String], _ kind: String, row: (String) -> String) -> String {
        let found = ids.filter { $0.hasPrefix(prefix) }
        if found.count == 1 { return found[0] }
        notFound(
            found.isEmpty ? "no \(kind) \(prefix)" : "\(prefix) is more than one \(kind)",
            (found.isEmpty ? ids : found).map { "\($0.count > 8 ? String($0.prefix(8)) : $0)  \(row($0))" })
    }

    /// Exits 3 saying `why`, with what could have been meant.
    static func notFound(_ why: String, _ rows: [String]) -> Never { fail(listing(why, rows), code: 3) }

    /// `why`, then the rows (ten at most), each on a line of its own.
    static func listing(_ why: String, _ rows: [String]) -> String {
        let lines = rows.prefix(10).map { "  " + $0 } + (rows.count > 10 ? ["  … and \(rows.count - 10) more"] : [])
        return ([why + (rows.isEmpty ? "" : ":")] + lines).joined(separator: "\n")
    }

    /// `--version`: this kelp's, and the service's it talks to.
    static func version() async throws {
        print("kelp \(version(beside: URL(fileURLWithPath: daemonBinary())) ?? "dev build")")
        print("service \(serviceVersion(try await connect().call(DaemonInfo())))")
    }

    /// The version of the app a binary is in (its Contents/MacOS), or nil for one outside an app: a build's.
    static func version(beside binary: URL) -> String? {
        let plist = binary.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist")
        return NSDictionary(contentsOf: plist)?["CFBundleShortVersionString"] as? String
    }

    /// The running service's version: its app's, while it is still the binary on disk there. One an update replaced is
    /// older than that.
    static func serviceVersion(_ info: DaemonInfo.Result) -> String {
        let onDisk = FileManager.default.modified(info.path)?.timeIntervalSince1970
        guard let built = info.binaryMTime, let onDisk, abs(built - onDisk) < 1 else {
            return "older than the app: Kelp › Restart Background Service… updates it"
        }
        return version(beside: URL(fileURLWithPath: info.path)) ?? "dev build"
    }
}

/// Every command, as `kelp --help` prints it.
let usage = """
    usage: kelp <command>                  JSON is on one line when it isn't for a terminal. Exits 2 for a command
                                           line it can't read, 3 for no such session, workspace or command, or more than
                                           one: with what it could be. A <session> is its id, the start of it, or
                                           its title
      status                               repos, worktrees and sessions at a glance
      repo add [path] [--init | --no-git] | repo list
                                           a folder outside a repository needs one: git init it, or add it without git
      worktree create <branch> [--repo id] [--base b] [--no-setup] | list [--all] | current | note <text>
             | remove <id> [--force] [--drop-commits] | archive <id>
      session new [--agent id] [--worktree id] [--cmd "..."] [--prompt text] [--title t] [--model m] [--split right|down] [--wait] [--outlive]
                                           [--effort low|medium|high|xhigh|max]: how much Claude Code, Codex or
                                           Antigravity thinks
                                           it runs in the folder you're in, when that's in the workspace
                                           [--env NAME=value]… [--arg word]…: on top of the agent's, kept on restart
                                           from inside an agent, --agent starts its child: its news comes to the agent as input, and it ends
                                           with the agent. --outlive: not a child
                                           --cmd there goes on the line under its terminal, --split or not, and goes on
                                           when the agent ends; with --outlive it's a tab of its own
                                           elsewhere --split opens its tab beside yours
                                           --wait prints its id, then exits with its command's exit code when it ends
      session list [--all]                 the sessions of this workspace (--all: of every one)
      session read <link|session> [--all]  a chat's prompts and answers, its last 24 KB (--all: up to 256 KB). An agent
                                           reads its own, those it started and those whose link the user pasted to it
      session stop <session>…              ends them; each is found first, so a wrong one stops none
      wait <session> [--for done,waiting,idle,exited,url,prompt,quiet=5s] [--timeout 10m]   until it stops working (or
                                           reaches one of those); url: until it prints a local address (a dev
                                           server's), printed then; prompt: a terminal's last command ended, exits with
                                           its code; quiet=5s: nothing printed for 5s; exits 124 when the timeout ends
      wait --children all|any [--timeout 10m]   inside an agent: until its children stopped
      why <session> [--all]                its status, where that came from (a hook, the program, the screen)
                                           and the last changes and hooks that led there
      terminal list [--all] | read <session> [bytes] | send <session> <text> [--no-enter]
      terminal read <session> --screen     what its screen shows now, as text (a full-screen program: psql, htop)
      terminal key <session> <key>…        keys by name: esc enter tab up down left right home end pageup pagedown
                                           backspace delete space shift+tab, ctrl+c (a letter), alt+…, or a character
      diff [--source unstaged|staged|all|branch]
      commit <msg>                         commit every change in this workspace (the user's)
      merge|push                           the workspace's branch: into the project's base branch, or to its remote
      commit add <file>… -m <subject> [-m <body>]   propose a commit; the user edits and makes it in Kelp
      comment add <file> <line[-line]> <text> | send <session>
      session restart|rename <id> [title]|handoff <id> [--agent a]
      terminal context <session>          bounded transcript (for pasting elsewhere)
      attach <session> [--detach]          make this terminal the session's terminal (detach: close it, or Ctrl+\\ with --detach)
      agents                               who runs and who needs you, live, for a narrow terminal: Enter opens one, Ctrl+\\ comes
                                           back, y/n answers a permission request. Printed once when it isn't a terminal
      events [--session <session>] [--json]   Kelp's events as they come, a line each: its name and fields (--json:
                                           one object of both); --session: only those about it. It only listens
      usage                                each agent's plan limits: percent used, when it resets, when it was read
                                           (stale: over half an hour ago), as JSON
      hook <working|waiting|done>          (called by agent hooks inside a session)
      report <working|blocked|done|error|idle|clear> [message] [--progress 0-100] [--kind permission|question|auth]
                                           inside a session: what you're doing, on your row and tab
      github prs|issues [--filter mine|review] | checks [pr] | pr-create [--title t] [--draft]
             | issue <n> [--agent a] [--send]
      github follow <session> [--stop]     see its branch's pull request through: Kelp gives the chat what fails and
                                           asks the user to merge once it's green
      github pr-merge [pr] [--worktree id] [--method squash|merge|rebase]
      github pr-rerun [pr] [--worktree id]   run its failed checks again
      linear login <key> | tasks | start <ENG-123> [--agent a] [--send]
                                           issue / start: the brief is typed into the new agent, not sent (--send sends it)
      open <path[:line]|url> [--split right|down] [--focus]   open a tab in the app (relative paths are fine);
                                                    --focus also brings Kelp forward and shows that workspace
      edit [--wait] <file>                 an agent's editor (VISUAL): a tab in Kelp, until it's closed
      settings | settings get <key> | set <key> <json-or-text> | unset <key>
      ui state                             what the app shows: workspace, tabs, extensions, commands
      shot [file]                          the app's window as a PNG; prints where it went (a temporary file by default)
      \(BrowserWords.usage)
                                           a small page over your chat, the user watching: snapshot lists what's on it with refs
                                           (e12) to click and type in; its own cookies unless --shared (the user's)
      run <command-id> [json-args]         run an app command (ids from `kelp ui state`)
      ext list | new <id> [--name N] [--description D] | enable <id> | disable <id> | reload | path
      ext search [text]                    the extension library (github.com/nikiomori/kelp-extensions)
      ext install <id | github-url | ./folder> [--yes]   from the library, any GitHub folder (…/tree/<branch>/<path>) or
                                           disk; one from elsewhere on GitHub shows what it runs and asks first (--yes: don't)
      ext update [id]                      what came from GitHub, to the library's latest (or its branch's)
      routine add <name> --prompt <text> [--agent id] [--model m] [--every hourly|daily|weekdays|weekly] [--at 9:00]
                  [--day mon] [--skip-missed] [--only-if <command>]   an agent on a schedule in this project, in a
                                           workspace of its own; one missed while the Mac slept runs once when it
                                           wakes (--skip-missed: doesn't); --only-if: starts only when the command
                                           prints something, and gets what it printed;
                                           an agent's asks the user on its row first.
                                           From Agents Overview's chat, what it comes back to itself, about every
                                           project or --repo's; --once "2027-01-04 9:00": a single time
      routine list | run <id> | rm <id>    routines and their runs of the last two weeks; run now; delete
      tree new "<what you want done>" [--repo id]   a goal: Agents Overview's agent splits it into tasks, and once you
                                           said OK Kelp starts each when what it builds on is merged; you merge
      tree list | show <id> | ok <id> <n> | pause <id> | resume <id> | stop <id> | answer <id> <question> "…"
                                           <n> is the number `show` ends with: an OK covers only what you read
      tree begin "<name>" --words "<what the user wrote>" [--repo id]   a goal it makes tasks for itself
      tree suggest "<title>" --repo id --why "…" --words "…"|--pull 12,14   something the user may start
      tree put <id> <task> [--title "…"] [--words "…"] [--done "…"] [--needs a,b] [--agent id] [--repo id]
                           [--lands draft|pull|main]   draft: you look at a draft before anything is built;
                                           main: pushed to main once its tests pass, with no pull request
      tree drop <id> <task> | ask <id> "…" [--choice "…"]… [--holds a,b] | tell <id> "…" | name <id> "…"
                                           from `begin` on for Agents Overview's agent, or you
      tree say <id> "…" [--task t]         your words about a goal to its agent: what to add or change, or about the
                                           draft of a task
      tree approve <id> <task> <n> [--option "…"] [--part "…"]…   your OK for its draft <n>: what is built
      tree revise <id> <task> "…"          has a task's draft drawn again (Agents Overview's agent, or you)
      tree prove [--before f] [--after f] [--video f]   from a task's chat: how its work looks now
      tree review <id> <task> [--part n]   what a task's pull request is judged by: what was asked for, and its change
      tree judge <id> <task> <commit> right|wrong "…"   Agents Overview's agent has it merged, or sends it back
      tree about [--repo id] [--what "…"] [--where "Folder: what for"]… [--lands "…"]… [--told "…"]
                                           what Agents Overview's agent knows about each project, or one's whole page;
                                           with more it writes there: --told adds what you said, the rest is replaced
      tree draft "…" [--option "Name: why"]… [--view "…"]… [--picture f]… [--part "…"]… [--part-off "…"]… [--page f]
                                           from a task's own chat: shows you its draft, a picture for each option and
                                           then for each view
      tree main "<command that tests it>"  from the chat of a task that lands in main: takes in what main got since,
                                           runs the command here and pushes what passed
      client create <name> [--repo <id|name>]… [--approvals]
                                           let a background program start agents in these projects (default: this one).
                                           --approvals also lets it answer one-time tool permissions in any OMP, Codex
                                           or Antigravity chat there (requires --repo). Prints its token once, which
                                           its own kelp calls take from KELP_CLIENT_TOKEN
      client list | revoke <id>            the background clients let in; take one's token back and hang up on it
      task list [--all] [--json] | show <id>   the project's tasks (- [ ] lines on its pages); a line with no id
                                           yet is named page:line
      task add "<words>" [--page <name>] [--under <heading>] [--issue <url>]   a task (from an agent: a proposal the
                                           user takes or not, three a turn at most)
      task group "<name>" [--notes <file>] [--file <path>]… < tasks   a group of tasks, one a line on stdin, with
                                           what they came from (a call's summary, its transcript); from an agent:
                                           one proposal, 20 tasks at most
      task attach <id|page> <file>…        keep files with a task or a group, copied beside its page (an agent's
                                           must be inside its project)
      task done|reopen|cancel <id>         tick a step; a task line itself is closed by the user
      artifact guide <doc|review|slides|design|dashboard|motion|proof> [part]   how and where to make one: read it first
      artifact check <name> [--width 390|768|1280]   what the window finds wrong on a page: cut-off text,
                                           contrast, missing files
      artifact links <design>              where its buttons and links go, board to board; → (nothing) is a dead end
      artifact new <kind> <title> [--from <file>] [--no-open]   a page of that kind in the project's .kelp/artifacts, opened beside you; prints its file
      artifact list | open <name> | add <url> [--title t] [--type t]   the project's pages (published ones open in the user's
                                           browser, where they're signed in); list one an agent published elsewhere
      artifact list [--all] [--json] [--tag t] [--archived] | tags [--all]   pages of this project or all,
                                           tags in use
      artifact tag <name> +a -b | untag <name> <tag> | archive <name>… | unarchive <name>…   put pages in
                                           order (the user can undo it in Artifacts Overview; deleting stays theirs)
      artifact sync [--all] [--check]       claude.ai pages not whole on this Mac, and how to save them to disk
      artifact marks <name> [--all] | reply <name> <#> <text>   the user's open marks on a page; say something on one
      artifact ask <name> <data-id> <question> [--choice <a>]… | suggest <name> <request>…   ask on an element (a
                                           choice is a button that answers at once); offer what's next
      artifact export <name> <png|pdf|pptx|html|zip|docx|md|mp4|gif|mov> [to]   pictures, PDF, PowerPoint, HTML, ZIP,
                                           Word, Markdown, video
      artifact beats <name>                    a motion page's music: its tempo and beats, at the page's seconds
      artifact captions <name> --text <file> [--from <s>] [--to <s>]   a motion page's subtitles from a script, a line
                                           each, timed by length
      \(Main.dbUsage)
                                           the project's databases (compose, .env, database.yml, SQLite files) through
                                           Kelp, which holds their passwords: one statement a call; an agent's change
                                           waits for the user's Allow where the database asks
      \(Main.addonUsage)
                                           what this workspace's agents get besides the prompt: MCP servers and
                                           skills, from the agents' own files and from what a chat loaded; a server
                                           added here goes to Claude Code and Codex, off is for this project
      \(Main.vmUsage)
                                           a Linux machine for commands: run goes through SSH (no network address), the
                                           project folder at the same path inside; it pauses and sleeps when unused, and
                                           the next command wakes it
      schema [method|type] | --openrpc     the daemon's methods, events and types; all of it as an OpenRPC document
      call <method> [json-params]          any of those methods, its result as JSON (for one with no command
                                           above); inside an agent the same rules hold as for every command
      --version                            this kelp's version and its service's
    """
