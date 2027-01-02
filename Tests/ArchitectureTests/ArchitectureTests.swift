import Foundation
import Testing

// The rules in docs/architecture.md, read from the sources. Each number is a ceiling: when a change brings a count under it,
// lower it to the new count in the same commit, so nothing creeps back. The `try?` ones are exact (lowered or the test fails).
// KelpKit's `package` count is a budget, not a ratchet: it rises with a feature that needs more of the shell, said beside it.

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent()

/// The app and the CLI name a method by its `RPCMethod` type: with a string and hand-built params, a renamed field still
/// compiles and only breaks when it runs.
@Test func theAppAndTheCLICallTheDaemonThroughItsTypes() throws {
    let app = try matches(#"\b(call|tryCall|notify)\(\s*""#, in: appDirs)
    let cli = try matches(#"\b(call|tryCall|notify)\(\s*""#, in: ["Sources/kelp"])
    #expect(app.count <= 0, "string-named calls in KelpApp: \(app)")
    #expect(cli.count <= 0, "string-named calls in the kelp CLI: \(cli)")
}

/// One way to the daemon, through AppModel: `call` (a banner), `tryCall` / `get` (the panel's error state) or `quiet`
/// (decorations, which say so). `try?` around a call turned a failure into an empty list; the raw client skipped all of it.
/// AppModel.swift itself is the way, DaemonLink.swift manages the connection and Watching.swift tells each connection
/// its watches, so they aren't counted. A call on anything but the app (`app.`, `model.`, `self.app.`, AppModel's
/// `self`) is the raw client, whatever its name or the chain it's reached through (`app.client?.call`). A `try?` counts
/// wrapped too: `try?` and `await` on lines of their own, or the call on the line after its receiver.
@Test func daemonErrorsAreNotSwallowed() throws {
    let way = [
        "Sources/KelpKit/Model/AppModel.swift:", "Sources/KelpKit/Model/DaemonLink.swift:",
        "Sources/KelpKit/Model/Watching.swift:"
    ]
    func outside(_ found: [String]) -> [String] { found.filter { f in !way.contains { f.hasPrefix($0) } } }
    let swallowed = outside(
        try matches(#"try\?\s+await\s+(?:[^=\n]*(?:\n\s*)?\.)?(call|get|tryCall)\("#, in: appDirs))
    let receiver = try NSRegularExpression(
        pattern:
            #"(?<![\w.?!])(?!(?:self[?!]?\.)?(?:app|model)[?!]?\.(?:call|notify)\(|self[?!]?\.(?:call|notify)\()(?:\w+[?!]?\.)+(?:call|notify)\("#
    )
    let raw = outside(
        sources(appDirs).flatMap { f in
            let code = codeOnly(f.text)
            return receiver.matches(in: code, range: NSRange(code.startIndex..., in: code)).map { m in
                "\(f.path):\(line(of: Range(m.range, in: code)?.lowerBound ?? code.startIndex, in: code))"
            }
        })
    #expect(swallowed == [], "try? around a call: \(swallowed)")
    #expect(raw == [], "the client called directly: \(raw)")
}

/// The app reads the daemon's records as Core's types: running git, gh, the agents' files and the daemon itself is the
/// daemon's job. (Package.swift enforces it too; this says why when someone adds the dependency back.)
@Test func theAppDoesNotImportTheDaemonsLibraries() {
    let banned = ["Daemon", "GitKit", "Integrations", "AgentData", "LSPKit"]
    let found = sources(appDirs).filter { f in
        banned.contains { f.text.hasPrefix("import \($0)\n") || f.text.contains("\nimport \($0)\n") }
    }
    #expect(found.map(\.path) == [])
}

/// A feature's tests are built with the shell and that feature alone, so a change to the browser doesn't build chats, files
/// and Git before its tests can run. One import of another brings them all back, and the build doesn't always say so: it
/// takes a module an earlier build left on disk. A test of several features is KelpAppTests'.
@Test func featuresTestsNameNoOtherFeature() throws {
    let features = try FileManager.default.contentsOfDirectory(
        atPath: root.appendingPathComponent("Sources/Builtins").path
    ).filter { !$0.hasPrefix(".") }
    var mayName: [String: Set<String>] = ["AppTestKit": [], "KelpKitTests": []]
    for feature in features { mayName["Builtin\(feature)Tests"] = ["Builtin\(feature)"] }
    mayName["BrowserTestKit"] = ["BuiltinBrowser"]
    mayName["BuiltinBrowserTests"] = ["BuiltinBrowser", "BrowserTestKit"]
    var found = 0
    for file in sources(["Tests"]) {
        guard let may = mayName[String(file.path.split(separator: "/")[1])] else { continue }
        found += 1
        let named = codeOnly(file.text).matches(of: #/\bimport\s+(Builtin\w+|KelpApp|BrowserTestKit)\b/#)
        #expect(Set(named.map { String($0.1) }).subtracting(may) == [], "\(file.path)")
    }
    #expect(found > 300)   // the scan finds them
}

/// A built-in is a module of its own (`Sources/Builtins/<Feature>`): it reaches the shell only through what KelpKit
/// declares `package` (tabs, panels, commands, `app.workbench`…), and the shell can't name it. The window (the sidebar,
/// the inspector, the columns) stands above both in KelpWindow, so an edit to it compiles no feature again. The compiler
/// holds that once the targets are wired so: the shell and every built-in depend on no built-in and not on the window,
/// and only the app's target lists them.
@Test func builtinsAreModulesTheShellCantName() throws {
    let folders = try FileManager.default.contentsOfDirectory(
        atPath: root.appendingPathComponent("Sources/Builtins").path
    ).filter { !$0.hasPrefix(".") }
    let modules = folders.map { "Builtin" + $0 }, above = modules + ["KelpWindow"]
    #expect(modules.contains("BuiltinAgents") && modules.contains("BuiltinFiles"), "\(modules)")   // the scan finds them
    let importing = sources(["Sources/KelpKit", "Sources/Builtins"]).filter { f in
        let code = codeOnly(f.text)
        return code.matches(of: #/\bimport\s+(\w+)\b/#).contains { above.contains(String($0.1)) }
    }
    #expect(importing.map(\.path) == [], "a built-in or the window imported by the shell or by a built-in")
    // Each target of the shell or a built-in, read whole to its closing parenthesis: its dependencies can go on over
    // lines (KelpKit's do).
    let manifest = try String(contentsOf: root.appendingPathComponent("Package.swift"), encoding: .utf8)
        .replacingOccurrences(of: #"(?m)(^|\s)//.*$"#, with: "", options: .regularExpression)
    var checked: [String] = []
    for start in manifest.matches(of: #/\.(?:target|executableTarget)\(\s*name:\s*"(\w+)"/#)
    where start.1 == "KelpKit" || start.1.hasPrefix("Builtin") {
        var depth = 1, end = start.range.upperBound   // inside the target's parenthesis
        while depth > 0, end < manifest.endIndex {
            depth += manifest[end] == "(" ? 1 : manifest[end] == ")" ? -1 : 0
            end = manifest.index(after: end)
        }
        let target = manifest[start.range.lowerBound..<end]
        #expect(
            !above.contains { $0 != start.1 && target.contains("\"\($0)\"") }, "depends on what's above it: \(target)")
        checked.append(String(start.1))
    }
    #expect(Set(checked) == Set(modules + ["KelpKit"]), "the targets weren't all found: \(checked)")
    // What only the window has of the shell is `@_spi(Window)`: no built-in asks for it, and every test that looks inside
    // the shell does (`@testable` alone doesn't see it, and the compiler says only "inaccessible").
    #expect(try matches(#"@_spi\("#, in: ["Sources/Builtins"]) == [])
    #expect(
        try matches(#"(?m)^@testable import KelpKit$"#, in: ["Tests"]) == [],
        "write @_spi(Window) @testable import KelpKit")
    // What the built-ins may reach of the shell. It goes down when a built-in stops using one (that goes too), and up only
    // with a built-in feature that needs the shell, said beside the number: what the feature does itself stays in its
    // module, and the number counts what the shell had to open, not a goal it's kept under.
    // Every `package` a declaration carries, wherever it stands in it (`private(set) package var`, `override package
    // func`, a one-line extension's members), not only lines that start with one.
    let token = try NSRegularExpression(
        pattern:
            #"\bpackage\s+(?:(?:internal|private|fileprivate)\(set\)|(?:static|final|override|lazy|nonisolated|convenience|required|init|mutating|nonmutating|weak|unowned|dynamic|indirect|prefix|postfix|infix)\b|(?:func|var|let|class|struct|enum|protocol|typealias|subscript|actor|macro)\b|init\b)|\bpackage\(set\)"#
    )
    // A type that is the window's alone can't be named by a built-in, so what it holds isn't counted.
    let windows =
        /(?m)^( *)(?:@\w+ )*@_spi\(Window\) (?:public|open) (?:final |indirect )?(?:class|struct|enum|protocol) (\w+)/
    let shell = sources(["Sources/KelpKit"]).map { codeOnly($0.text) }
    let hidden = Set(shell.flatMap { $0.matches(of: windows).map { String($0.2) } })
    #expect(hidden.count > 40, "the window's types weren't found: \(hidden.count)")
    let bodies = try NSRegularExpression(
        pattern: #"(?m)^( *)(?:@\w+ )*(?:@_spi\(Window\) (?:public|open) [^\n]*|extension (?:"#
            + hidden.joined(separator: "|")
            + #")\b[^\n]*)\{\n(?:(?!\1\}).*\n)*?\1\}"#)
    let declared = shell.map { text in
        let code = bodies.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        return token.numberOfMatches(in: code, range: NSRange(code.startIndex..., in: code))
    }.reduce(0, +)
    // A `package extension` makes each member it holds `package` unsaid, where the count doesn't see them.
    let wholesale = try matches(#"\bpackage\s+extension\b"#, in: ["Sources/KelpKit"])
    #expect(wholesale == [], "mark each member `package` instead, so each is counted")
    // Raised with the feature that needs it, the reason in its commit: `git log -S'declared ==' -- Tests` tells each.
    // +4: Agents Overview's own chat, whether it's open beside the board, whether it has news and its pane's edge.
    // +2: the shared chats as the sidebar marks them (`Pushed` asks both of every kind the daemon pushes).
    // +2: a file's event, which its tab (Files) and a picture in a diff (Git) both follow.
    // +26: the prompt field as a chat's own (`StartPrompt`), a tab's control in its strip (`SwitchingTab`), and what the
    // chat view shows of a session and the theme (its step, its plan, the terminal's colours).
    // +2: whether a chat has news and how far its plan is, on a row of Agents Overview.
    // +4: merging a pull request, with its question, from Issues & PRs and from Agents Overview (`PRMerging`).
    // +9: what a chat's rows of artifact pages do (`ListedPages`), forking a chat, and undoing a turn (`TurnUndo`).
    // +1: a tab's control in its wide or narrow form, in a tab strip and in Agents Overview's pane (`TabControl.fit`).
    // +8: the comments that wait in a chat's field, which the diff (Git) and the chat (Agents) share (`ReviewComments`),
    // and a group's only chat, whose name stands for it.
    // +11: the window's other place, which a built-in brings (`WindowPlace`, the browser): going there and back, its
    // card and its title bar, a chat started without leaving it, and a sound's icon and action on its tabs.
    // +5: the sidebar's list with its sideways swipe, which goes between the browser's spaces too.
    // +1: the Mac's other browser, which a page opens in when Kelp is the Mac's own (`PreviewLinks.otherBrowser`).
    // +1: whether a project is on this Mac, for what mustn't reach a host by itself (`Repo.isOnThisMac`).
    // +1: what a tab's address shows, which the browser puts beside a page.
    // +1: taking a notification back, as a web page does with its own (`Notifications.takeBack`).
    // +6: a subagent at work, on its agent's card and in the chat (`SubagentWork`), and a step in words.
    // +1: whether a plan limit stopped a chat and nobody has said how it goes on (`Session.stoppedAtLimit`).
    // +3: what a chat says of its followed pull request, on its row and card, and since when (`Session.since`).
    // +8: the words of a page as a field on another built-in's page (`PageField`), which Files makes and Tasks shows.
    // +1: a banner with content of its own, for the agents to update (`Banner.show(_:spoken:closed:)`).
    // +3: when a routine runs, in words, and what Agents Overview tells by itself, which its page and Routines share.
    // +17: the window's two halves (`Sight`) and what brings one in sight, the card a page stands on (`Card`), and a
    // page's icon among the panels (`PageSite`).
    // +2: a chat's page in the browser's half: closing it, and going back to the user's own tab.
    // +1: a new chat that starts with its first task, which the browser's line gives it (`newChat`).
    // +3: an agent's card beside a page: where its chat stands at the window's side (`AnswerPlace`), said aloud.
    // +1: the shell's command a page's own stands for (`CommandSpec.standsFor`).
    // +5: the room the window gives the pages in sight (`PageRoom`), and asking for it anew.
    // +2: a page alone in the window for a time, and back (`toggleZoom`, `PageRoom.isZoomed`).
    // +1: the main window, which the agents' card at a page hangs on.
    // +5: a chat's web link beside it, at the words it leads to (`Workbench.takesLinks`, `follow`).
    // +1: asking a message another way in a new chat (`AgentActions.ask`).
    // +7: what a chat's message can name: a project's open issues, whose they are (`Viewer`) and the open files' problems.
    // +3: whether a page has the window's keys (`placeInFront`, `placeHasKeys`), and what `kelp shot` paints over.
    // +3: the user's OpenBot bots (`BotsEvent`), which name and draw their chats, and going to one in OpenBot.
    // +4: the pages an agent works in, small over its chat: opening one, what stands there, showing it, and the corner.
    // +2: a subagent's journal opened by its id, from its row in the chat (`SubagentWork.open`).
    // +6: a plan's step and its mark, drawn the same on a hover card and in the chat (`PlanRow`).
    // +1: opening a version the chat left, from the line under the changed message (`AgentActions.openEarlier`).
    // +6: the pages open in the browser, and what one says, for a chat's message to name (`PageText`, `pagesToName`).
    // +3: whether Back leads from a page to the user's agent, going there, and two fingers pulling its tab.
    // +6: the line under a name, solid where the keys are and dotted where it is only in sight (`NameLine`), which the
    // browser's tabs have as the chats do.
    // +1: what came of asking the pages whether Kelp may quit (`QuitAnswer`).
    // +2: how every web view is set up, so all share one of WebKit's process pools (`WKWebViewConfiguration.pooled`).
    // +2: a page an agent made, in its chat (`ListedPages.view`), and how it stands there.
    // +13: what is asked about a login of the user's password manager (`LoginAsks`), which the browser knows and the
    // card over the agent's terminal shows.
    // +1: whether Kelp itself started kelpd, whose programs 1Password would then let in with it (`isDaemonsParent`).
    // +1: whether the manager asks the user itself, so the card has no field (`LoginAsks.Ask.asksItself`).
    // +4: an agent's page on a card over the chats (`Workbench.look`), until it ends; and whether a page stands small,
    // or beside the chats, where it opens in place of that one.
    // +2: two fingers that rest on a swipe back: a page hears them before AppKit does, and fills the agent's sign.
    // +4: a host's file copied here (`HostCopy`), for Files as well as for a terminal, and downloaded from its tab.
    // +4: which files are shown rather than read as text (`FilePreviews`), which tabs, chats and panels all ask.
    // +5: a document that is no file yet, which a chat opens as (`NewDocument`, `Workbench.openDocument`).
    // +4: the app a file opens in by itself (`WorkspaceActions.ownApp`), first in Open In and in a preview's bar.
    // +1: a tab's own zoom, which most tabs don't have (`TabContent.zoomContent`).
    // +2: whether a link to another app is Kelp's, clicked on a page or the page's own (`AppLinkSource`), as each is
    // asked about differently; and that the page whose matches the find card counted is gone (`WebFind.left`).
    // +9: what waits for the user in every project (`OverviewNeed`), which Agents Overview shows and its row in the
    // sidebar counts, the goals behind it, and the chat that works on a goal's task.
    // +1: when a paste is more than words (`StartPrompt.isMuch`), one rule for the start page and a chat's field.
    // +1: the steps ⌘Z takes back in a field for words to an agent, which go with it (`StartPrompt.undoManager`).
    // +2: when a previewed page has come whole (`PreviewLinks.onShown`), so its tab doesn't flash white before that.
    // +1: whether a link was the user's own click (`WKNavigationAction.isUsers`), for the browser and a claude.ai page.
    // +2: the servers that don't answer (`Workbench.unreachable`), as their terminals find out: the panes follow it.
    // +2: whether what waits is new tasks, which the chat shows and the page's list names, and a project's icon, which
    // stands beside each of them.
    // +2: Close Chat over a finished chat's field, which closes it with its workspace (`WorkspaceActions.archive`).
    // +1: the database card gives its link its place itself, and an override is `package` as its class is.
    // +3: how often the user gave each agent something to hear (`AppModel.given`), which takes its chat to the end.
    // +1: whether a closed tab can still come back (`Workbench.areClosed`): its banner's Undo goes once it can't.
    // +1: a question in the language its chat is read in (`AppModel.asks`), which rows and cards quote.
    // +2: what a chat says where no Markdown is drawn (`Session.says`, `plain`): the strip, a tab's tip, a row.
    // +2: what a request that fails says, and when it is sent again (`Failing.words`, `next`): the strip and the chat.
    // +2: what a chat's message takes of a drag (`toAMessage`), and pasted words without their signs for pictures.
    // +2: a step of ⌘Z that isn't typing (`onUndo`, a file taken off a message), and words put after those typed.
    // +6: the keys go to what asked for them before it was there, unless someone types elsewhere by then (`LateKeys`),
    // a file goes to its line without them, and a click on the prompt's grey words is one in its text.
    // +1: how often a turn was undone or redone (`AppModel.turnsPutBack`), in a diff too: the chat says so.
    // +2: what an agent left running, pushed as every topic is (`RunningEvent`).
    // +9: the field of an empty workspace's page (`StartField`), which the chats' built-in makes: where it is, and the
    // chat it asks for (`StartOrder`).
    // +2: how high a message's field may grow, which its pane says (`StartPrompt.most`), and how large its text is.
    // +4: the web page that draws a Markdown page's tables, diagrams and formulas, for the chats' too (`PageDrawer`).
    // +1: how a page looks, small, which a chat shows by a link to it (`Workbench.preview`).
    // +1: a live picture of the page a chat works in, which the browser draws for a card about it (`chatPicture`).
    // +3: what the manager suggests (`AppModel.ideas`), pushed as its goals are.
    // +2: words put in a message's field as they are heard (`StartPrompt.hear`), which is no typing (`isHearing`).
    // +22: what the window sets or follows of the shell's observed state (`@Observable` takes no `@_spi`).
    #expect(declared == 852, "\(declared) package declarations in KelpKit: fewer now, lower the count")
}

/// What the shell asks of every tab stays short: a question only one kind of tab answers is that tab's own (its provider's
/// menu, its badge), not one more requirement every tab carries a "not this one" default for.
@Test func tabContentAsksLittle() throws {
    let text = try #require(sources(["Sources/KelpKit/Editor"]).first { $0.path.hasSuffix("/TabContent.swift") }?.text)
    let start = try #require(text.range(of: "protocol TabContent: AnyObject {"))
    let end = try #require(text.range(of: "\n}", range: start.upperBound..<text.endIndex))
    let body = text[start.upperBound..<end.lowerBound]
    let declaration = try NSRegularExpression(
        pattern: #"^\s*(?:@\w+\s+)*(?:static\s+|mutating\s+)*(?:var|func|subscript|init|associatedtype)\b"#)
    let requirements = codeOnly(String(body)).split(separator: "\n").filter { l in
        let t = String(l)
        return declaration.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil
    }
    // 15: ⌥⌘↩ hands the selection of whatever tab is in front to an agent (`sendSelectionToAgent`): a file's, a diff's
    // and a terminal's each answer it, and the command can't know their kinds.
    // 16: ⌘+, ⌘− and ⌘0 zoom a picture or a PDF in front, and size the text over any other tab (`zoomContent`).
    #expect(requirements.count <= 16, "\(requirements)")
    #expect(requirements.count >= 16, "fewer now: lower the ceiling")
}

/// The daemon's events reach the app as their types (`RPCClient.onEvent`, decoded once on the client's reader thread):
/// the app doesn't switch on their names or decode them from JSON on the main thread.
@Test func theAppTakesEventsByType() throws {
    #expect(
        try matches(
            #"\bonNotification|case [A-Z]\w*\.name\b|\.decode\(\w*(Event|Session|Repo|Worktree)\.self"#, in: appDirs)
            == [])
}

/// Questions are sheets that are awaited: a nested modal loop (runModal for a sheet) runs every timer, event and task of
/// the app inside it, and a semaphore on the main thread stops them all. (The hang watcher's semaphore is on a thread of
/// its own: it's what notices a stuck main thread.)
@Test func theMainThreadNeverWaitsInALoopOfItsOwn() throws {
    #expect(try matches(#"runAsSheet|NSApp\.runModal\(for"#, in: appDirs) == [])
    #expect(
        try matches(#"DispatchSemaphore"#, in: appDirs).filter {
            !$0.hasPrefix("Sources/KelpWindow/DevAids/DevAids.swift")
        } == [])
    // Until a `.terminateLater` reply AppKit runs a modal mode in which the main actor's tasks don't run: an async
    // question asked from there never shows (quitting with an unsaved file closed nothing and asked nothing).
    #expect(try matches(#"\.terminateLater"#, in: appDirs) == [])
    // One loop of its own, on purpose: a logout's quit needs its answer before applicationShouldTerminate returns.
    #expect(
        try matches(#"nextEvent\(matching: \.any"#, in: appDirs).map { $0.split(separator: ":")[0] } == [
            "Sources/KelpWindow/App/AppDelegate+Quit.swift"
        ])
}

/// A line too long to take in at once: a call, a condition or a chain split over lines reads better. Lines that are one
/// long string (UI text) don't count, nor do comments past 160; lint warns past 180.
@Test func linesStayShort() throws {
    let longString = try NSRegularExpression(pattern: ##""[^"]{100,}"|#".{100,}"#|'[^']{100,}'"##)
    let long = sources(["Sources"]).flatMap { f in
        f.text.split(separator: "\n").filter { l in
            l.count > 160 && !l.trimmingCharacters(in: .whitespaces).hasPrefix("//")
                && longString.firstMatch(in: String(l), range: NSRange(l.startIndex..., in: l)) == nil
        }.map { _ in f.path }
    }
    #expect(long == [], "lines over 160: \(Dictionary(long.map { ($0, 1) }, uniquingKeysWith: +))")
    // The code is wrapped at 120 (swift-format, .swift-format): what it can't wrap (a long chain, a long condition) is
    // counted, and so are comments, which swift-format leaves as they are; the count only goes down.
    let over120 = sources(["Sources"]).flatMap { f in
        f.text.split(separator: "\n").filter { l in
            l.count > 120 && longString.firstMatch(in: String(l), range: NSRange(l.startIndex..., in: l)) == nil
        }
    }.count
    #expect(over120 <= 337, "lines over 120: \(over120)")
    #expect(over120 >= 337, "fewer now (\(over120)): lower the ceiling")
}

/// A setting is declared once, its default with it (`SettingKeys`), and read by that declaration: a key spelled out
/// where it's read can drift from its row's and repeats the default by hand.
@Test func settingsAreReadByTheirDeclaration() throws {
    let named = try matches(
        #"settings(?:\[|\.(?:string|bool|number|int|double|value)\()\s*"[a-z]+\.[\w.]+"#, in: ["Sources"])
    #expect(named == [], "settings read by a key literal")
}

/// A file past 600 lines of code (blank and comment lines aside) is two things: split it. (450 at 160 characters a line;
/// the same code wrapped at 120 since 2026-11-08 runs to about a third more lines.)
@Test func filesStaySmall() {
    let big = sources(["Sources"]).compactMap { f -> String? in
        let code = f.text.split(separator: "\n").filter { l in
            let t = l.trimmingCharacters(in: .whitespaces)
            return !t.isEmpty && !t.hasPrefix("//")
        }
        return code.count > 600 ? "\(f.path): \(code.count)" : nil
    }
    #expect(big == [])
    // Past 400 lines, comments and all, is the review's mark (`files_over_400` in scripts/metrics.py): those there are
    // the debt, a count that only goes down.
    let over400 = sources(["Sources"]).filter { f in
        f.text.split(separator: "\n", omittingEmptySubsequences: false).count > 400
    }.count
    #expect(over400 == 9, "files over 400 lines: \(over400); fewer now: lower the count")
}

/// The daemon starts every program (an extension's command, a formatter, a notebook run, an agent's --version:
/// `process.run`), with its time limits, its process-tree kill and its trust checks; the app starts none. Three
/// exceptions: the app launching kelpd itself, FreezeWatch's `sample` of a stuck main thread, which can't ask kelpd,
/// and the password managers' tools, which are told the master password and tell passwords: any program of the user's
/// may talk to kelpd. Core's helpers that start one count too: LoginPath runs the login shell (the app asks the daemon:
/// `process.which`), the library's index and download run curl and tar.
/// The daemon runs a program through `offload` (its slots cap how many at once), or VM making's `blocking`: never the
/// async `Subprocess.run`, which starts a thread of its own past every cap.
@Test func theDaemonRunsProgramsThroughItsSlots() throws {
    #expect(try matches(#"await\s+Subprocess\.run\("#, in: ["Sources/Daemon"]) == [])
}

/// The database code waits for NIO's futures with `answer()`: `get()` before a `within` had ThreadSanitizer report a race.
@Test func theDatabaseCodeWaitsWithAnswer() throws {
    #expect(try matches(#"\.get\(\)"#, in: ["Sources/Daemon/Databases"]) == [])
}

@Test func theAppStartsNoPrograms() throws {
    // DaemonLink and ServiceHost start kelpd, which starts everything else.
    let allowed = [
        "Sources/KelpKit/Model/DaemonLink.swift", "Sources/KelpKit/App/ServiceHost.swift",
        "Sources/KelpWindow/App/FreezeWatch.swift", "Sources/Builtins/Browser/Bitwarden/BitwardenTool.swift",
        "Sources/Builtins/Browser/OnePassword/OnePasswordTool.swift"
    ]
    let starter =
        #"\bProcess\(\)|\bProcess\.run\(|\blaunchedProcess\(|posix_spawn|\bNSTask\b|(?<![.\w])(?:popen|system)\("#
    let found = try matches(
        starter + #"|\bSubprocess\.|\bLoginPath\.|\bfetchExtension\(|\blibrary\(index"#, in: appDirs
    )
    .filter { f in !allowed.contains { f.hasPrefix($0 + ":") } }
    #expect(found == [])
    // A new Core helper that starts a program: add what the app could call to the pattern above.
    let starters = Set(
        try matches(starter + #"|\bSubprocess\.run\("#, in: coreDirs).map {
            String($0.split(separator: ":")[0])
        })
    let core = ["System/Subprocess", "System/LoginPath", "Extensions/ExtensionFiles"].map { "Sources/Core/\($0).swift" }
    #expect(starters == Set(core))
}

/// A handler that types into a session, stops one or a process, ends a workspace's agents or answers a question says on
/// what in its `fence` (`actsOn`, `answersQuestion`, `reportsFor`, `inWorkspace`, `ends`, `onlyFromKelp`), so
/// `Daemon.allow` checks it before an agent's call gets that far. One that doesn't is a way around the check.
@Test func whatActsOnASessionSaysOnWhich() throws {
    let acts =
        #/SessionSend\(|\.submit\(|\.userInput\(|\.write\(data\)|\.continueAt\(|answerPermission\(|\.terminate\(|\bkill\(/#
    let ends = #/pauseSessions\(|sessions\.discard\(|\.archive\(|removeWorkspace\(/#
    let says = #/\b(actsOn|answersQuestion|reportsFor|inWorkspace|ends|onlyFromKelp):/#
    // What types text in (a send, raw input) names that session as `typesInto` too: a question there refuses an agent's.
    let types = #/SessionSend\(|\.submit\(|\.userInput\(/#
    // Ends only what it made itself in the same call, never something the caller names: nothing for a fence to check.
    let endsOnlyItsOwn = ["TaskFromIssue"]   // the group made for an agent that then didn't start
    var unsaid: [String] = [], untyped: [String] = []
    for f in sources(["Sources/Daemon"]) {
        for piece in f.text.components(separatedBy: "\nextension ").dropFirst() {
            let head = String(piece.prefix { $0 != "\n" })
            guard head.contains(#/: [^{]*\b(Handled|AsyncHandled|SessionInput)\b/#) else { continue }
            let oneLine = head.hasSuffix("}") && head.filter { $0 == "{" }.count == head.filter { $0 == "}" }.count
            let body = oneLine ? head : piece.components(separatedBy: "\n}").first ?? piece
            let name = String(head.prefix { $0 != ":" })
            if body.contains(acts) || (body.contains(ends) && !endsOnlyItsOwn.contains(name)), !body.contains(says) {
                unsaid.append("\(f.path): \(head.prefix { $0 != ":" })")
            }
            if body.contains(types), !body.contains(#/\btypesInto:/#) {
                untyped.append("\(f.path): \(head.prefix { $0 != ":" })")
            }
        }
    }
    #expect(unsaid == [])
    #expect(untyped == [], "types into a session without saying which (`typesInto`)")
}

/// A URL goes to another app through `PreviewLinks.openOutside` only, which lets web pages, mail and System Settings
/// through: links come from pages, forges and agents, and a file or another app's scheme would run something. Another
/// app's link goes from the same file once the user says so (`PreviewLinks.openInApp`).
/// (TerminalKit's fallback is unused: Kelp's terminals hand their links to `PaneView.openLink`.)
@Test func urlsLeaveKelpThroughOneDoor() throws {
    let opens = try matches(#"NSWorkspace\.shared\.open\((?!\s*\[)|\.open\(\s*\w+, configuration:"#, in: appDirs)
    #expect(opens.map { String($0.split(separator: ":")[0]) } == ["Sources/KelpKit/Shared/PreviewLinks.swift"])
}

/// Kelp's web views share a process pool (`WKWebViewConfiguration.pooled`): each pool of its own registers with the Mac's
/// power management on the main thread, which stood still for 15 s at a time.
@Test func webViewsShareAPool() throws {
    let own = try matches(
        #"WKWebViewConfiguration\(\)|\b(?:WKWebView|DropWebView|BrowserWeb)\((?:\)|frame:(?![\s\S]{0,120}?configuration:))"#,
        in: appDirs)
    #expect(own.filter { !$0.hasPrefix("Sources/KelpKit/Shared/WebPool.swift") } == [])
}

/// Outside text reaches an agent in one frame (`Untrusted.frame`): a second hand-made one would differ in what it escapes.
@Test func outsideTextIsFramedInOnePlace() throws {
    let frames = try matches(#"<untrusted"#, in: ["Sources"]).map { String($0.split(separator: ":")[0]) }
    #expect(Set(frames) == ["Sources/Core/Values/Untrusted.swift"])
}

/// The app doesn't ask the daemon again and again: views watch (`watch.start`) and the daemon pushes what changed.
/// A clock left in the app is the app's own, each listed with why and how many; a new one that polls the daemon belongs
/// in a watch. Counted per file: a second clock in a listed file is a new one, not the one it was listed for.
/// Limit: a one-shot `asyncAfter` isn't counted (the app has dozens, for motion); one that schedules itself again polls.
@Test func theAppDoesntPollTheDaemon() throws {
    let clocks: [String: (Int, String)] = [
        // The editor and DesignKit run in the app too: each of theirs is a one-shot wait that a newer event cancels.
        "EditorKit/CodeEditor+Suggestion.swift": (2, "the pause in typing before a suggestion or a next edit is asked"),
        "EditorKit/CodeEditor+Hover.swift": (1, "a short wait before a signature is asked for"),
        "DesignKit/HoverPopover.swift": (1, "the hover delay before a popover shows"),
        "DesignKit/Latency.swift": (
            2, "`patienceRanOut`: a wait shows only once it passes a second; `held`: a shown wait's least time"
        ),
        "DesignKit/LoadingView.swift": (1, "how long the loading note can stay"),
        "KelpWindow/App/AppDelegate.swift": (1, "a finished agent counts as read after a second on screen"),
        "KelpWindow/App/FreezeWatch.swift": (
            1, "whether the main thread answers, while Kelp is in front: asks no daemon"
        ),
        "KelpWindow/App/AppDelegate+Opening.swift": (1, "a 30 ms wait for the window at launch"),
        "KelpWindow/Sidebar/SidebarController.swift": (1, "relative times on the rows (\"now\" becomes \"1m\")"),
        "KelpKit/Model/AppModel.swift": (1, "things asked for at launch wait for the first connection, up to 5 s"),
        "KelpKit/Model/DaemonLink.swift": (
            6, "connecting: the socket, retries, backoff; a look every 30 s for a hung kelpd"
        ),
        "KelpKit/Notifications/Notifier.swift": (
            3,
            "a notification's summary waits a moment for the agent's last line; a question is reminded of once, minutes later"
        ),
        "KelpWindow/DevAids/DevAids.swift": (1, "a snapshot waits for the window to draw (debug builds only)"),
        "Builtins/Agents/Usage/LimitStrip.swift": (
            1, "\"in 38 min\" counts down to a limit's reset, which nothing announces"
        ),
        "Builtins/Agents/Usage/LimitWatch.swift": (
            1,
            "a limit that stopped agents or passed the alert level is waited out, to tell its reset: none is announced"
        ),
        "KelpKit/Sidebar/Parking.swift": (1, "a park for an hour ends when its hour is up, which nothing announces"),
        "Builtins/Files/MarkdownTab+Sound.swift": (1, "a scrubbed sound plays for an eighth of a second"),
        "Builtins/Files/Artifacts/PageInChat.swift": (
            1, "a page in a chat is drawn again once its pane's width is at rest"
        ),
        "Builtins/Files/MarkdownTab+Sources.swift": (
            1, "a dashboard set to update every 15 minutes or hour, while open"
        ),
        "Builtins/Agents/Chat/ChatModel.swift": (
            1, "the same moment before an answer takes clicks, and how long a slash command has to start a turn"
        ),
        "Builtins/Agents/Strip/StripCardParts.swift": (
            1,
            "Allow takes clicks a moment after its card comes up, as the card can land under a click meant for something else"
        ),
        "KelpKit/Shell/WorkspaceSwitcher.swift": (
            1, "the ⌃Tab panel shows once ⌃ is held a moment, so a quick flip doesn't flash it"
        ),
        "Builtins/Git/RowMarks.swift": (1, "a passed CI's ✓ leaves the branch chip after a minute on screen"),
        "Builtins/Git/BackgroundFetch.swift": (
            1,
            "a fetch every 5 minutes while Kelp is in front: a remote announces nothing, and only the app knows it's in front"
        ),
        "Builtins/Agents/Session/PaneView.swift": (
            1, "a terminal out of sight lets go of its agent once it could pause idle"
        ),
        "Builtins/Agents/Session/PaneView+Heal.swift": (
            1,
            "a terminal whose host dropped attaches again a few seconds after the Mac woke, each after the one before"
        ),
        "Builtins/Agents/Session/CommandsBar.swift": (1, "a running command's time goes on (\"12s\" becomes \"13s\")"),
        "Builtins/Issues/CIRunRow.swift": (1, "a running job's time goes on, counted from when it began"),
        "Builtins/Files/FileTab+Saving.swift": (1, "typing settles before the language server hears it"),
        "Builtins/Files/MarkdownTab+Render.swift": (1, "typing settles before the preview renders again"),
        "Builtins/Databases/DatabaseMarks.swift": (
            1, "a database an agent worked with stays lit for ten seconds after its last statement"
        ),
        "Builtins/Databases/DatabaseForm.swift": (1, "typing settles before Add Database connects to check it"),
        "Builtins/Databases/DatabaseTab+Opening.swift": (
            1, "Connecting to … shows past half a second: a quick open doesn't flicker"
        ),
        "KelpKit/Shared/HostCopy.swift": (1, "a copy from a host says so only past a second"),
        "Builtins/Files/HostLooks.swift": (1, "a host's file is copied for Quick Look once ↓ rests on it"),
        "KelpKit/Extensions/ExtListView.swift": (1, "an extension's refresh interval"),
        "KelpKit/Extensions/ExtListView+Rows.swift": (1, "a row's shown busy spinner stays 0.4 s"),
        "Builtins/Files/EditorStatusBar.swift": (1, "a shown \"Finding the definition…\" stays 0.4 s"),
        "Builtins/Databases/DatabaseSheet.swift": (1, "a shown look for other apps' connections stays 0.4 s"),
        "KelpKit/Extensions/DeclarativeExtension.swift": (
            1, "an extension's own refresh interval for its panel's badge command"
        ),
        "KelpKit/Model/UIState.swift": (
            1,
            "the daemon's state read again, three times at most, after a read that failed, while that daemon is still there"
        ),
        "DesignKit/MenuCard.swift": (
            1, "a menu the pointer opened looks, while it's open, whether the pointer left it: tracking sends no exit"
        ),
        "Builtins/Browser/AgentPages.swift": (1, "a page an agent acted on stays lit for ten seconds, then goes grey"),
        "Builtins/Agents/Session/InterruptedAgents.swift": (
            1,
            "Continue All wakes the agents Kelp's going down cut short a second apart, so a dozen don't start at once"
        ),
        "KelpKit/Shell/WorkspaceActions+Idle.swift": (
            1, "an empty group's row shows its sand run out for a moment before the group goes"
        ),
        "KelpKit/App/ServiceHost.swift": (
            1, "launchd takes the new job for kelpd once the last one is gone, and doesn't say when that is"
        ),
        "KelpKit/Shell/ClosedGroups.swift": (1, "a closed group is removed once its minute for Undo and ⇧⌘T is over"),
        "Builtins/Servers/ServerHeader.swift": (
            1, "this Mac's heading reads its own CPU, memory and disk every 10 s while it shows: no daemon says them"
        ),
        "Builtins/Browser/BrowserRecording.swift": (
            1, "a recording's frames, ten a second: WebKit says when it drew none"
        ),
        "Builtins/Files/Disk/DiskCleaning.swift": (
            1, "a clean shows for a second however quick it was, and the footer says what it freed for three"
        ),
        "KelpKit/Shared/PageDrawer.swift": (
            1, "the web page that draws tables and pictures goes after a minute without use"
        ),
        "EditorKit/Page/PagePictures.swift": (
            2,
            "a page waits a moment for its pictures to show in one piece, and draws them once keys and resizing pause"
        ),
        "Builtins/Files/ClaudePages/ClaudePageEditorView.swift": (
            1, "a canvas's boards load after it says it is up: it is shown once none has loaded for a moment"
        ),
        "Builtins/Browser/PasswordBook.swift": (1, "a copied password leaves the clipboard after a minute"),
        "Builtins/Browser/Bitwarden/Bitwarden.swift": (1, "Bitwarden closes after eight hours without use"),
        "Builtins/Browser/OnePassword/OnePassword.swift": (1, "1Password lets Kelp in until ten minutes without use"),
        "Builtins/Browser/Bitwarden/BitwardenSaving.swift": (
            1, "a password Bitwarden's server couldn't be reached for is tried again after five minutes"
        ),
        "Builtins/Browser/PageLogins.swift": (
            1, "a frame a password was sent in is gone: nothing of its site came in its place for a moment"
        ),
        "Builtins/Browser/PasswordsTab.swift": (
            1, "the list waits a second for what the password managers have, then shows without it: one may be syncing"
        ),
        "Builtins/Browser/HiddenSignIn.swift": (
            1, "Kelp signing an agent in looks whether the page has its form, and took it: WebKit says neither"
        ),
        "Builtins/Browser/ExtensionAwake.swift": (
            1, "an extension's background is kept while a page of its own is open: WebKit doesn't say it's about to go"
        ),
        "Builtins/Browser/BrowserReadings.swift": (
            1, "a page's CPU for kelp browser info: what its process used between two readings a moment apart"
        ),
        "Builtins/Browser/BrowserGiveSignIn.swift": (
            1, "a chat gets a page once the sign-in on it is over: a page changes in place without telling WebKit"
        ),
        "Builtins/Browser/BrowserGiven.swift": (
            1, "a chat's command waits while the page it was given is on a site that wasn't: the page's address says so"
        ),
        "Builtins/Browser/BrowserAutomation.swift": (
            4,
            "kelp browser waits for a page to load, to go quiet after an action, or to show what it was told to wait for: "
                + "WebKit says none of them"
        )
    ]
    let all = try matches(
        #"repeats: true|Task\.sleep\(|makeTimerSource|publish\(every:|[Cc]lock\(\)?\.sleep\(|Thread\.sleep|usleep\("#,
        in: appDirs + ["Sources/EditorKit", "Sources/DesignKit"])
    var found: [String: Int] = [:]
    for m in all { found[String(m.dropFirst("Sources/".count).split(separator: ":")[0]), default: 0] += 1 }
    let new = found.filter { f, n in n > clocks[f]?.0 ?? 0 }
    #expect(new == [:], "a clock asking the daemon: watch a topic instead (WatchTopic)")
    let gone = clocks.filter { found[$0.key, default: 0] < $0.value.0 }.keys.sorted()
    #expect(gone == [], "a count above its file's clocks now: lower it (to 0: take it off the list) \(found)")
}

/// The daemon is its connections and the services it puts together; what each service keeps is its own, under its own
/// locks, and a service is given what it uses instead of reaching back into `Daemon`. Counted: `Daemon`'s stored
/// properties, the extensions that add to it from other files, and state kept outside any instance (a file-scope value
/// or a static object other than a logger), which every daemon in one process (tests) would share.
@Test func theDaemonKeepsItsStateInItsServices() throws {
    let daemon = try #require(sources(["Sources/Daemon"]).first { $0.path == "Sources/Daemon/Daemon.swift" })
    // A stored `let`, or a `var` that isn't computed (no `{` on its line).
    let property = try NSRegularExpression(
        pattern:
            #"^    (?:(?:public|private|package|fileprivate|nonisolated\(unsafe\)|private\(set\)) )*(?:let |var [^{\n]*$)"#,
        options: [.anchorsMatchLines])
    let stored = property.numberOfMatches(in: daemon.text, range: NSRange(daemon.text.startIndex..., in: daemon.text))
    let extensions = try matches(#"^extension Daemon\b"#, in: ["Sources/Daemon"])
    let shared = try matches(
        #"^(?:private |fileprivate |public )?(?:let|var) \w+|^\s+(?:private |public )?static let \w+ = (?!Logger\()[A-Z]\w*(?:<[^\n]*>)?\("#,
        in: ["Sources/Daemon"])
    // 15: who calls (`Callers`) is the connections' and the fence's, not a session's.
    // 16: pull requests seen through to their merge (`PRFollows`) need the forges, the sessions and the recipes.
    #expect(stored <= 16, "Daemon's stored properties: \(stored)")
    #expect(stored >= 16, "fewer now: lower the ceiling")
    // Nor does it go into `Sessions` instead, the service the most comes near: what isn't a session's goes in a type of
    // its own (`ChildReports`, `SessionSetup`, `SessionProcesses`, `Turns`, `KeepAwake`…), which `Sessions` holds as one.
    let sessions = try #require(
        sources(["Sources/Daemon"]).first { $0.path == "Sources/Daemon/Sessions/Sessions.swift" })
    let held = property.numberOfMatches(
        in: sessions.text, range: NSRange(sessions.text.startIndex..., in: sessions.text))
    // 23: the user's OpenBot bots (`Bots`), told to their chats as hooks tell an agent's, and typed to through them.
    // 24: questions asked beside the chats' work (`Asides`), answered by copies of their conversations.
    // 25: whether this Mac has a network (`hasNetwork`), which kelpd tells and a chat that goes on by itself waits for.
    #expect(held <= 25, "Sessions' stored properties: \(held)")
    #expect(held >= 25, "fewer now: lower the ceiling")
    // Nor its methods: a feature gets a type of its own that's handed what it uses, not one more `extension Sessions`.
    let grown = try matches(#"^extension Sessions\b"#, in: ["Sources/Daemon"])
    #expect(grown.count <= 6, "extensions of Sessions: \(grown.count)")
    #expect(grown.count >= 6, "fewer now: lower the ceiling")
    // Nor its handlers, nor any one service's: a handler is handed the part it uses (`SourceControl`, `Turns`…), and no
    // service answers more than 40 methods. Counted by the type each `handle(_:)` and `handle(_:conn:)` takes; the one
    // `SessionInput` has for its methods counts once for each of them.
    let services = sources(["Sources/Daemon"]).flatMap { f in
        f.text.matches(of: #/func handle\(_ \w+: (\w+)(?:, conn: Int)?\)/#).map { String($0.1) }
    }
    var byService = Dictionary(grouping: services) { $0 }.mapValues(\.count)
    byService["Sessions", default: 0] +=
        try matches(#"^extension \w+: SessionInput\b"#, in: ["Sources/Daemon"]).count - 1
    let byRoot = try handlersByRoot(byService)   // a wrapper handed all of Sessions counts as Sessions
    #expect(byRoot.values.allSatisfy { $0 <= 40 }, "a service answers more than 40 methods: \(byRoot)")
    // 40, at the cap: Sessions' own 36 and those of what keeps all of it (Routines starts its runs' agents, ChatMoves
    // hands a chat to a new one). The rest keep a part (`WorkspaceSessions`, `AgentAsks`, SourceControl's `send`).
    let most = byRoot.values.max() ?? 0
    #expect(most <= 40, "the busiest service's handlers: \(byRoot)")
    #expect(most >= 40, "fewer now: lower the ceiling")
    // 3: the connections' side (Server.swift) is the daemon's own, beside its dispatch (Handlers.swift).
    #expect(extensions.count <= 3, "extensions of Daemon: \(extensions)")
    #expect(extensions.count >= 3, "fewer now: lower the ceiling")
    #expect(shared.count <= 0, "state outside an instance: \(shared)")
}

/// A method's handler is handed one service (`Handled.Service`), never the daemon, so it reaches only what that service
/// holds; and a service gets what it uses at init instead of reaching back. So only the daemon's own files name it: the
/// class, its connections (Server.swift), the dispatch with each service's projection (Handlers.swift), and the watch
/// reader, which answers methods as a client would (WatchHandlers.swift). Everything else (handlers, services, their
/// helpers) doesn't.
@Test func handlersAreHandedAServiceNotTheDaemon() throws {
    let own: Set<String> = [
        "Sources/Daemon/Daemon.swift", "Sources/Daemon/Server/Handlers.swift", "Sources/Daemon/Server/Server.swift",
        "Sources/Daemon/Server/WatchHandlers.swift"
    ]
    let naming = sources(["Sources/Daemon"]).filter { f in
        !own.contains(f.path) && codeOnly(f.text).range(of: #"\bDaemon\b"#, options: .regularExpression) != nil
    }
    #expect(naming.map(\.path).sorted() == [], "files that reach the daemon")
    let taking = try matches(#"func handle\(_ \w+: Daemon\b|extension Daemon: DaemonService"#, in: ["Sources/Daemon"])
    #expect(taking == [], "handlers that take the daemon")
}

/// Snapshots and the input they drive (KELP_SNAPSHOT, KELP_CLICK, KELP_TYPE) are a debug build's: in a release, any
/// program could start the real app and have it press its own buttons (Trust) as the window `onlyFromKelp` trusts.
@Test func devAidsAreDebugOnly() throws {
    let text = try #require(sources(["Sources/KelpWindow"]).first { $0.path.hasSuffix("/AppDelegate.swift") }?.text)
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
    let calls = lines.indices.filter {
        lines[$0].contains("snapshotLater(") && !lines[$0].contains("func snapshotLater")
    }
    // The nearest condition above each call is `#if DEBUG` itself, not its `#else`, an `#endif` or another `#if`.
    let directive = #/^\s*#(if|elseif|else|endif)\b/#
    #expect(
        !calls.isEmpty
            && calls.allSatisfy { i in
                lines[..<i].last { $0.contains(directive) }?.trimmingCharacters(in: .whitespaces) == "#if DEBUG"
            })
}

/// A `try?` turns a failure into nothing, unseen: right for a probe ("is it there", "does it parse"), wrong for a write,
/// a cleanup or a store change, which say what failed with `Log.attempt` instead. Each module's count is a ceiling.
@Test func failuresAreNotSwallowed() throws {
    let ceilings = [
        "Daemon": 37, "KelpKit": 31, "KelpWindow": 5, "Core": 25, "CoreBasics": 6, "CoreDatabases": 0, "CoreEvents": 0,
        "CoreMachines": 0,
        "CorePasswords": 0, "CorePhone": 0, "CoreUsage": 0, "GitKit": 13, "AgentData": 4, "Agents": 13, "kelp": 10,
        "Builtins": 9,
        "Integrations": 7, "LSPKit": 2, "Markdown": 4, "TerminalKit": 3, "KelpVM": 9, "KelpGuest": 4, "EditorKit": 2,
        "KelpResume": 0, "KelpDockTile": 0,
        "WorkbenchKit": 0, "DesignKit": 0, "GrammarsLeftOut": 0, "SpeechKit": 1
    ]
    // Every module is in it: a new one gets its count here, not none.
    let modules = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Sources").path)
        .filter { !["kelpd", "KelpApp"].contains($0) && !$0.hasPrefix(".") }
    #expect(
        Set(modules).subtracting(ceilings.keys).isEmpty,
        "modules with no try? ceiling: \(Set(modules).subtracting(ceilings.keys).sorted())")
    // Counted in code: a `try?` a comment or a string mentions swallows nothing.
    let tryQuestion = try NSRegularExpression(pattern: #"\btry\?"#)
    for (module, ceiling) in ceilings {
        let n = sources(["Sources/" + module]).map { f in
            let code = codeOnly(f.text)
            return tryQuestion.numberOfMatches(in: code, range: NSRange(code.startIndex..., in: code))
        }.reduce(0, +)
        #expect(n <= ceiling, "try? in \(module): \(n), over its ceiling")
        #expect(n >= ceiling, "try? in \(module): \(n), under its ceiling \(ceiling): lower it")
    }
}

/// Who may call a method is the method's to say (`onlyFromKelp`), checked in one place for every call: a handler that
/// checked for itself could forget, or check after it had already acted.
@Test func whoMayCallAMethodIsCheckedInOnePlace() throws {
    let checks = try matches(#"\.requireApp\("#, in: ["Sources/Daemon"])
    let dispatch = ["Sources/Daemon/Server/Handlers.swift:"]
    #expect(
        checks.allSatisfy { c in dispatch.contains { c.hasPrefix($0) } },
        "who-may-call checks outside the dispatcher: \(checks)")
    // Params are read as a method's type only where the caller is checked too: `checked`, or a session's input, which
    // checks `onlyFromKelp` itself right after (SessionLanes).
    let reads = try matches(#"\bdecoded\("#, in: ["Sources/Daemon"]).filter {
        !$0.hasPrefix("Sources/Daemon/Server/Handlers.swift:")
    }
    #expect(
        reads.map { $0.split(separator: ":")[0] } == ["Sources/Daemon/Sessions/SessionLanes.swift"],
        "params read without the caller check: \(reads)")
    // ui.publish, scripts.trust, state.set, session.annotate, ui.browser.reply, settings.declare, nativeHost.*,
    // phone.translated
    #expect(try matches(#"Fence\(\s*onlyFromKelp:"#, in: ["Sources/Daemon"]).count == 10)
}

/// Who may call a method is its `fence` (`Fence`, whose gates are labels the compiler checks); what else a protocol
/// extension gives defaults for (`Handled.inOrder`, `quick`, `RPCMethod.timeout`) compiles as a property of its own
/// when spelled with another type or name (`static let timeout: TimeInterval` for `TimeInterval?`, `var fenc: Fence`),
/// and the default answers instead, quietly. Each is spelled as its requirement is.
@Test func gatePropertiesHaveTheirRequirementsTypes() throws {
    var wrong = try matches(#"\b(?:static )?(?:var|let) (?!fence\b)\w+: Fence\b"#, in: ["Sources/Daemon"])
    wrong += try matches(#"\b(?:static (?:var|let)|let) fence\b|\bvar fence\b(?!: Fence \{)"#, in: ["Sources/Daemon"])
    wrong += try matches(#"\bstatic (?:var|let) (?:inOrder|quick)\b(?!: Bool \{)"#, in: ["Sources/Daemon"])
    wrong += try matches(
        #"\bstatic (?:var|let) timeout\b(?!: TimeInterval\? \{)"#, in: coreDirs + ["Sources/Daemon"])
    #expect(wrong.isEmpty, "spelled unlike their requirements: \(wrong)")
}

/// A project's files are read, written, watched, moved and made by the daemon (`files.*`, `WatchTopic.file(s)`), with a
/// tab's rules and the same way for a project on another machine. What the app still touches itself is listed with
/// why and how often (a ceiling per file): its own folders, a viewer's bytes, whether a path is there. Nothing else does.
@Test func theAppDoesntTouchProjectFiles() throws {
    let own: [String: (Int, String)] = [
        "KelpKit/Model/AgentCatalog.swift": (
            1, "an agent CLI's date: it isn't asked its version again until it changes"
        ),
        "KelpKit/Model/AgentIcons.swift": (4, "agents' icons, cached in Kelp's home"),
        "KelpKit/Model/AppModel.swift": (1, "whether the projects' folders are there, off the main thread"),
        "KelpKit/Model/DaemonLink.swift": (2, "why kelpd didn't start, in Kelp's home; the bundled kelpd's date"),
        "KelpWindow/DevAids/DevAids.swift": (1, "snapshots for tests"),
        "KelpKit/Shell/WindowShot.swift": (2, "a window's picture, in the .png that was asked for"),
        "KelpKit/Sheets/CloneSheet.swift": (2, "whether the folder new projects go in is there"),
        "KelpKit/Settings/IconTheme.swift": (2, "an icon theme an extension brings"),
        "KelpKit/Settings/ExtensionsSettings.swift": (1, "an extension's own folder"),
        "KelpKit/Extensions/Registry.swift": (4, "extensions' folders, Kelp's own"),
        "KelpKit/Extensions/ExtensionInstall.swift": (4, "an extension installed into Kelp's folder, or taken out"),
        "KelpKit/Extensions/DeclarativeExtension.swift": (5, "an extension's manifest, and whether its page is there"),
        "KelpKit/Extensions/ExtensionReview.swift": (1, "an extension's manifest, before it's installed"),
        "KelpKit/Extensions/ExtPages.swift": (1, "an extension's own page, served to its web view"),
        "KelpKit/Extensions/AgentSkills.swift": (6, "the skills Kelp gives agents, and which are there"),
        "KelpKit/Shell/Help.swift": (1, "the guide, written to Kelp's home"),
        "KelpKit/Shell/FileHome.swift": (
            2,
            "a path dropped or handed over by Finder: a file, a folder, or nothing; the repository a file is in (its .git)"
        ),
        "KelpKit/Shell/KelpLinks.swift": (2, "a linked path: a file, a folder, or nothing"),
        "KelpKit/Shell/WorkspaceActions+OpenIn.swift": (1, "whether Open In was handed a file or a folder"),
        "KelpKit/Shell/ProjectIcon.swift": (1, "a project's icon, shown (a remote one's from the copy kelpd keeps)"),
        "KelpKit/Shared/FrameWriter.swift": (1, "a recording or a video written over the file it was asked to go to"),
        "Builtins/Agents/Settings/Accounts.swift": (
            3, "whether an account's folder, Kelp's own, holds its login and is there to reveal"
        ),
        "Builtins/Agents/Session/PathPreview.swift": (3, "a path a terminal printed is a file, before it's a link"),
        "Builtins/Agents/Session/Dropped.swift": (4, "what is dropped or pasted into a chat and is no file yet, saved"),
        "Builtins/Agents/Session/HostDrop.swift": (
            2, "whether a file for a host's session is on this Mac, and a long text pasted, saved"
        ),
        "Builtins/Agents/Chat/ChatPictures.swift": (
            6, "a picture sent, shown, or one from a chat, for Quick Look, copied, or saved where the user picked"
        ),
        "Builtins/Agents/Chat/ChatBlock.swift": (2, "a picture an answer names, shown: its date, and an SVG's bytes"),
        "Builtins/Agents/Chat/ChatWords.swift": (1, "whether a project has git, before a name is looked for in it"),
        "Builtins/Agents/Overview/DraftStage.swift": (1, "a draft's picture, from the copy kelpd keeps in Kelp's home"),
        "Builtins/Browser/BrowserTab+Navigation.swift": (1, "a local page, shown: it reloads as its folder changes"),
        "Builtins/Browser/BrowserDownloads.swift": (
            3, "a download's folder (~/Downloads, or Kelp's temporary one), a name not taken there, a PDF saved in it"
        ),
        "Builtins/Browser/AskAgent.swift": (2, "a long page's text for a chat to read, in the temporary folder"),
        "Builtins/Browser/Managers/ChromiumLogins.swift": (3, "whether another browser keeps passwords here"),
        "Builtins/Browser/BrowserImport.swift": (
            8, "another browser's own files, or the bookmarks file the user picked, read to bring them here"
        ),
        "Builtins/Browser/BrowserTab+Menu.swift": (1, "a page as a PDF, where the user said"),
        "Builtins/Browser/ExtensionShim.swift": (11, "Kelp's copy of a browser extension, given what WebKit lacks"),
        "Builtins/Browser/ExtensionRemoval.swift": (
            2, "an extension with nothing in it, in the temporary folder, to clear what a removed one kept"
        ),
        "Builtins/Browser/Managers/ManagerTool.swift": (1, "a password manager's own tool, fetched into Kelp's home"),
        "Builtins/Browser/Bitwarden/BitwardenTool.swift": (1, "the socket Bitwarden's tool answers Kelp over"),
        "Builtins/Browser/ExtensionUpdates.swift": (2, "what a store sent of an extension, gone once it's read"),
        "Builtins/Browser/OtherMacs.swift": (
            10, "the Macs' lists of tabs, in a folder the user picked: the daemon has no part in it"
        ),
        "Builtins/Browser/DownloadsAgain.swift": (
            6, "the list of downloads, in Kelp's home, and the part that came of a file, removed or gone on from"
        ),
        "Builtins/Browser/PageSend.swift": (
            1, "a page's picture on its way to an agent, downloaded to the temporary folder and removed once it's read"
        ),
        "Builtins/Browser/PageStates.swift": (5, "where each tab was, kept in Kelp's home until the tab is forgotten"),
        "Builtins/Browser/PlaceNotes.swift": (3, "the notes beside pages, in Kelp's own folder"),
        "Builtins/Browser/SiteIcons.swift": (4, "the sites' icons, kept in Kelp's home until the history is cleared"),
        "Builtins/Browser/WebExtensionFiles.swift": (
            11, "browser extensions: those in the Mac's apps, and files the user picked, copied into Kelp's home"
        ),
        "Builtins/Browser/ProjectPages.swift": (1, "a given page's text in Kelp's home, gone once it's taken back"),
        "Builtins/Browser/PasswordImport.swift": (
            2,
            "another manager's exported passwords, a file the user picked, read and deleted: the daemon never sees one"
        ),
        "Builtins/Browser/PasswordExport.swift": (
            1, "the passwords exported to a file the user picked in a save panel: the daemon never sees one"
        ),
        "Builtins/Files/Preview.swift": (3, "an image's or a PDF's bytes, shown, and whether an image is too big"),
        "Builtins/Files/PageTools+Page.swift": (
            1, "a pasted picture saved in the temporary folder, for the daemon to copy beside the file"
        ),
        "Builtins/Git/DiffViewController+Pictures.swift": (1, "a changed image's bytes, from the path kelpd gave"),
        "Builtins/Tasks/TaskPeek.swift": (
            2, "a pasted picture saved in Kelp's temporary folder, to be kept with a task"
        ),
        "Builtins/Files/Artifacts/Overview/ArtifactPictures.swift": (2, "pages' pictures, kept in Kelp's home"),
        "Builtins/Databases/DatabaseTab+Copy.swift": (1, "rows exported to a file the user picked in a save panel"),
        "KelpWindow/App/FreezeWatch.swift": (4, "the reports of Kelp's freezes, in Kelp's home"),
        "KelpKit/App/ServiceHost.swift": (1, "launchd's job for kelpd, in the temporary folder: no kelpd runs yet"),
        "KelpKit/Shell/Halftone.swift": (1, "the desktop's picture macOS shows, read to draw it in dots")
    ]
    .merging(artifactPagesTouchFiles) { own, _ in own }
    let all = try matches(
        #"FileManager\.default\.(contents|createFile|moveItem|trashItem|copyItem|removeItem|createDirectory|fileExists|isWritableFile"#
            + #"|enumerator|attributesOfItem|destinationOfSymbolicLink)|FileWatcher\(|FileHandle\(|(String|Data|NSImage|NSDictionary)\(\s*contentsOf"#
            + #"|\.write\(\s*to(File)?:|\bstat\([^()]*&"#
            // `FileManager.default` kept or handed on (`let fm = FileManager.default`) touches files out of sight.
            + #"|FileManager\.default\b(?!\s*\.)"#, in: appDirs)
    var found: [String: Int] = [:]
    for m in all { found[String(m.dropFirst("Sources/".count).split(separator: ":")[0]), default: 0] += 1 }
    let left = found.filter { f, n in n > own[f]?.0 ?? 0 }
    #expect(left == [:], "a project's files touched by the app: go through the daemon (files.*)")
    let gone = own.filter { found[$0.key, default: 0] < $0.value.0 }.keys.sorted()
    #expect(gone == [], "a ceiling above its file's count now: lower it (to 0: take it off the list) \(found)")
}

/// The app is made once, by its delegate (main.swift makes that), and handed down: the window to its panels and editor
/// areas, the registry to the built-ins' contributions, and on to their views; what acts on the window is reached as
/// `app.workbench`. Nothing reaches for it instead: no `static let shared` of the app's own, no static facade over one
/// (Workbench's statics: `files` alone reads nothing but a drag), no `IDEContext.current`, no `NSApp.delegate`. A view
/// that reached one could only ever show the one app, and every test that makes its own would share it.
@Test func theAppIsHandedItsModel() throws {
    let made = try matches(#"^\s*(?:@\w+\s+)*(?:private\s+|fileprivate\s+)?static (?:let|var) shared\b"#, in: appDirs)
    #expect(made == [], "a singleton of the app's own: make it the app's (`AppModel`) and hand it down")
    let starts = ["Sources/KelpApp/main.swift", "Sources/KelpWindow/App/AppDelegate.swift"]
    let reach = try NSRegularExpression(
        pattern: #"\bWorkbench\.(?!files\b)[a-z]\w*|\bIDEContext\.current\b|\bNSApp(?:lication\.shared)?\.delegate\b"#)
    let found = sources(appDirs).filter { !starts.contains($0.path) }.flatMap { f in
        let code = codeOnly(f.text)
        return reach.matches(in: code, range: NSRange(code.startIndex..., in: code)).compactMap {
            Range($0.range, in: code).map { "\(f.path): \(code[$0])" }
        }
    }
    #expect(found == [], "take it from what's handed down (`app`, `app.workbench`)")
}

/// What the daemon pushes for a watched topic lands in one store, `AppModel.latest(E.self)`, by the event's `Pushed`
/// conformance (in KelpKit, or in the built-in whose kind it is): a new kind touches no file of the shell (no property, no case in a switch), so a
/// feature's data needn't live in KelpKit. And the model's own observed state stays what every part reads: the
/// connection, projects, workspaces, sessions and the sidebar's arrangement.
/// AppModel mirrors the daemon; what a feature does is its own type's. The files that add to it outside AppModel.swift
/// only read the daemon's records (the watch, a workspace's git folder, the projects by server, the goals and the chats
/// at their tasks).
@Test func appModelIsTheDaemonsMirror() {
    let names = sources(shellDirs + ["Sources/Builtins"]).filter { file in
        !file.path.hasSuffix("/AppModel.swift")
            // however it's spelled: `package extension AppModel`, `@MainActor extension AppModel`
            && file.text.range(of: #"(?m)^(@\w+ +)*(\w+ +)?extension AppModel\b"#, options: .regularExpression)
                != nil
    }.map(\.path).sorted()
    #expect(names.count <= 4, "files extending AppModel: \(names)")
    #expect(names.count >= 4, "fewer now (\(names)): lower the ceiling")
}

@Test func pushedStateLandsInOneStore() throws {
    let watching = try String(
        contentsOf: root.appendingPathComponent("Sources/KelpKit/Model/Watching.swift"), encoding: .utf8)
    // Any kind named (`RPCEvent`, the protocol, and `RemovedEvent`, the records' own, aside).
    let kinds = try NSRegularExpression(pattern: #"\b(?!RPCEvent\b|RemovedEvent\b)[A-Z]\w*Event\b|case let \w+ as"#)
    let code = codeOnly(watching)
    let named = kinds.numberOfMatches(in: code, range: NSRange(code.startIndex..., in: code))
    #expect(named == 0, "event kinds named one by one in Watching.swift: \(named)")
    // AppModel's stored, observed properties: every `var` at its top level that isn't computed, nor marked
    // @ObservationIgnored (on its line, or on an attribute line of its own just above).
    let model = try String(
        contentsOf: root.appendingPathComponent("Sources/KelpKit/Model/AppModel.swift"), encoding: .utf8)
    let lines = codeOnly(model).components(separatedBy: "\n")
    let stored = try NSRegularExpression(
        pattern: #"^    (?:(?:package|private|fileprivate|private\(set\)|package\(set\))\s+)*(?:lazy\s+)?var\s+\w+"#)
    let observed = lines.indices.filter { i in
        let l = lines[i]
        guard stored.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)) != nil,
            !l.contains("@ObservationIgnored")
        else { return false }
        if i > 0, lines[i - 1].trimmingCharacters(in: .whitespaces).hasPrefix("@ObservationIgnored"),
            !lines[i - 1].contains("var ")
        {
            return false
        }
        guard let brace = l.firstIndex(of: "{") else { return true }   // `{ didSet` keeps it stored; any other brace: computed
        return l[brace...].contains("didSet") || l[brace...].contains("willSet")
    }
    #expect(observed.count <= 5, "AppModel's observed stored properties: \(observed.count)")
    #expect(observed.count >= 5, "fewer now: lower the ceiling to \(observed.count)")
}

/// The shell doesn't know its built-ins: no id of one, nor of a panel or command one contributes, written in KelpKit as
/// a string (an import of one fails to build already, `builtinsAreModulesTheShellCantName`; a string named one around
/// that). The menu bar is laid out by command id on purpose (MainMenu.swift, AppDelegate's validation of it): the
/// shell's own layout, as Zed's app menus are. The rest is a ceiling that only goes down.
@Test func theShellNamesNoBuiltinByString() throws {
    var names: Set<String> = []
    for f in sources(["Sources/Builtins"]) {
        for p in [
            #"Builtin\("([\w.]+)""#, #"PanelSpec\(\s*id:\s*"([\w.]+)""#, #"(?:CommandSpec\(id:|cmd\()\s*"([\w.]+)""#
        ] {
            let re = try NSRegularExpression(pattern: p)
            for m in re.matches(in: f.text, range: NSRange(f.text.startIndex..., in: f.text)) {
                if let r = Range(m.range(at: 1), in: f.text) { names.insert(String(f.text[r])) }
            }
        }
    }
    #expect(names.count > 50, "the built-ins' names weren't found: \(names.count)")
    let layout: Set<String> = ["Sources/KelpWindow/App/MainMenu.swift", "Sources/KelpWindow/App/AppDelegate.swift"]
    var named: [String] = []
    for f in sources(shellDirs) where !layout.contains(f.path) {
        // Strings kept (they're what's looked for), comments not.
        let code = f.text.components(separatedBy: "\n").map { $0.components(separatedBy: "// ").first ?? "" }.joined(
            separator: "\n")
        // Used as one: run, looked up, shown or keyed by it (a setting that shares a command's name isn't the command).
        named += code.matches(of: #/(?:command|run|showPanel|key|panel)\(\s*"([\w.]+)"/#).map { String($0.1) }
            .filter(names.contains).map { "\(f.path): \($0)" }
    }
    #expect(named.count <= 5, "the shell names built-ins: \(named.sorted())")
    #expect(named.count >= 5, "fewer now (\(named.count)): lower the ceiling")
}

/// What Kelp draws that floats is a card (`FloatingCard`, `KelpCard`): none of its own is glass or a see-through
/// material, and none opens SwiftUI's `.popover`, which macOS draws in glass with an arrow (`kelpCard` instead). Glass
/// is what macOS draws: menus, tooltips, sheets, alerts.
@Test func whatFloatsIsACard() throws {
    let found = try matches(
        #"NSGlassEffectView|\.popover\(isPresented|\.(ultraThin|thin|regular|thick)Material|material = \.popover"#,
        in: appDirs + ["Sources/DesignKit", "Sources/EditorKit"])
    #expect(found == [])
}

/// The design's values come from DesignKit, not typed in where they're used: a size, a radius, a duration (`Metrics`,
/// `Motion`), a text size (`TextSize`), a fill's opacity (`fillRest` / `fillHover` / `fillSelected` or `fillTint(_:)`).
/// What still types one is counted, and each count is a ceiling that only goes down. What's left: a tile's fixed glyph,
/// an icon row's point size, radii concentric with another (9 in a row, 14 and 16 in glass), the colourful icons that
/// need a weight (`NSImage.symbol` itself is DesignKit's), the glass panels, a row's glow, the backdrop's drift, a
/// duration of 0, a shadow, a stroke, a drawn icon, a grid's own densities, a title, a big number.
/// Settings' pictures draw mock windows and aren't chrome.
@Test func designValuesComeFromDesignKit() throws {
    let chromeDirs = shellDirs + ["Sources/Builtins"]
    func exactly(_ found: [String], _ count: Int, _ what: String) {
        #expect(found.count <= count, "\(what) typed by hand: \(found)")
        #expect(found.count >= count, "\(what): fewer now (\(found.count)): lower the ceiling")
    }
    exactly(try matches(#"\.font\(\.system\(size"#, in: chromeDirs), 0, "system font sizes")
    exactly(try matches(#"cornerRadius( =|:) *[0-9]"#, in: chromeDirs), 0, "corner radii")
    exactly(try matches(#"systemFont\(ofSize"#, in: chromeDirs), 4, "system fonts at a size")   // a tile's letters
    exactly(try matches(#"xRadius: *[0-9]"#, in: chromeDirs), 2, "drawn radii")   // a colourful icon's, a theme swatch
    exactly(
        try matches(#"\.ui(Mono|Digits)?\(\d"#, in: chromeDirs + ["Sources/DesignKit", "Sources/EditorKit"]), 0,
        "text sizes")
    exactly(try matches(#"NSImage\(systemSymbolName"#, in: chromeDirs), 1, "symbols made by hand")
    // The system's text styles stay at their size whatever Text size says: SwiftUI text takes `Font.ui` too.
    exactly(
        try matches(
            #"\.font\(\.(headline|subheadline|caption|footnote|title|body|callout)"#,
            in: chromeDirs + ["Sources/EditorKit"]),
        0, "system text styles")
    exactly(try matches(#"(cornerRadius|[dD]uration) = \d"#, in: chromeDirs), 0, "radii and durations")
    // A gap or an inset of 2 pt or more typed as a number: a constraint's constant, a stack's spacing, a SwiftUI
    // padding, an edge inset (one count a call). A 1-pt step is a hairline's, not a gap. Most equal a token already
    // (`Metrics.gap`, `inset`, `gapTight`…); the rest are a place's own optical fit.
    exactly(
        try matches(
            #"(constant: *-?|(?<!-)\b\w*[sS]pacing(?: =|:) *|\.padding\((?:\.\w+, *)?|EdgeInsets\([^)]*?: *-?)"#
                + #"(?:[2-9]|[1-9]\d+)(?:\.\d+)?\b"#,
            in: chromeDirs),
        133, "gaps and insets")
    // A dev aid's, and key bindings read back: neither is motion.
    exactly(try matches(#"\.now\(\) \+ 0\.\d"#, in: chromeDirs), 2, "delays")
    let pictures = ["SettingPictures", "SettingPreviews", "ThemeGallery", "DockStripPicture"]
    // A view's width or height typed as a number, anywhere outside DesignKit: a SwiftUI frame or column, a constraint
    // to a constant. A measure several places share is a token in `Metrics`; one view's own is a named constant
    // beside it. 0 and 1 aren't sizes (a constraint set later, a line), and the settings' pictures are drawings.
    let outside = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Sources").path)
        .filter { $0 != "DesignKit" && !$0.hasPrefix(".") }.map { "Sources/" + $0 }
    let sizes = try matches(
        #"(\.frame\([^)]*?(?:[wW]idth|[hH]eight): *|\.width\(|[eE]qualToConstant: *)(?:[2-9]|[1-9]\d+)\b"#,
        in: outside)
    // The two left: the commit agent's note logo.
    exactly(sizes.filter { path in !pictures.contains { path.contains($0) } }, 2, "sizes")
    let alphas = try matches(#"withAlphaComponent\(0?\.[0-9]|\.opacity\(0?\.[0-9]"#, in: appDirs)
    exactly(alphas.filter { path in !pictures.contains { path.contains($0) } }, 12, "opacities")
    // The editor's too: a fold's plate and its dots.
    exactly(
        try matches(#"withAlphaComponent\(0?\.[0-9]|\.opacity\(0?\.[0-9]"#, in: ["Sources/EditorKit"]), 2,
        "opacities in the editor")
}
