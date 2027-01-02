import Foundation
import Testing

// More of the rules, read from the sources as ArchitectureTests.swift does (`sources`, `codeOnly`).

/// `@unchecked Sendable` tells the compiler to stop checking: each one is listed with the lock or the thread that makes it
/// safe, and a new one is added here with its own, or it fails. One that goes comes off the list.
@Test func uncheckedSendablesSayWhatGuardsThem() throws {
    let guarded: [String: String] = [
        "Sources/Core/System/FileWatcher.swift: FileWatcher":
            "an FSEventStream, started here and stopped on its own queue",
        "Sources/LSPKit/LSPClient.swift: LSPClient": "Process and Pipe; what changes is under `state`'s lock",
        "Sources/Daemon/Server/NativeHosts.swift: NativeHostRun":
            "Process and Pipe, set up before it runs; one thread reads, `writes` writes",
        "Sources/Daemon/Daemon.swift: Running": "the sources, set up and cancelled under `running`'s lock",
        "Sources/Daemon/Sessions/Live/PTY.swift: PTY":
            "its phases under `phase`'s lock, the read source (set on `queue`) too",
        "Sources/KelpKit/App/FreezeWatch.swift: FreezeWatch": "what changes is touched on its own `queue` alone",
        "Sources/EditorKit/SyntaxHighlighter.swift: Worker":
            "the parser and its tree: the main thread's for a short text, `queue`'s alone once long",
        "Sources/EditorKit/SyntaxHighlighter.swift: Held": "the main thread or `queue`, one after the other: handed on",
        "Sources/EditorKit/SyntaxHighlighter.swift: Text": "an immutable copy of the text, or read under `queue.sync`",
        "Sources/EditorKit/Folding.swift: Folds": "the main thread only: the layout manager asks for glyphs there",
        "Sources/EditorKit/SuggestionGhost.swift: GhostRoom": "the main thread only: the layout manager lays out there",
        "Sources/EditorKit/Page/PageLayout.swift: PageLayout":
            "the main thread only: the layout manager lays out there",
        "Sources/Core/System/HeldRegex.swift: HeldRegex":
            "a regex only matched once made: the program it compiles on first use is stored atomically",
        "Sources/Builtins/Files/FileNode.swift: FileNode":
            "a tree built off the main actor (`FileNode.update`) and handed over whole: read and changed on main only",
        "Sources/SpeechKit/Ears.swift: Ears": "the recognizer's library, called on its own `queue` only",
        "Sources/SpeechKit/Mouth.swift: Mouth": "the voice's library, called on its own `queue` only",
        "Sources/SpeechKit/SoundLine.swift: SoundLine": "the audio engine and all that changes: `queue`'s alone",
        "Sources/SpeechKit/SpeechModel.swift: Watch": "a closure that is Sendable, and nothing that changes"
    ]
    // Up to the declaration's brace, so a conformance wrapped onto a line of its own counts too.
    let declaration = try NSRegularExpression(
        pattern: #"\b(?:class|struct|enum|actor|extension)\s+(\w+)\b[^{]*@unchecked\s+Sendable"#)
    func named(_ re: NSRegularExpression) -> Set<String> {
        Set(
            sources(["Sources"]).flatMap { f in
                let code = codeOnly(f.text)
                return re.matches(in: code, range: NSRange(code.startIndex..., in: code)).compactMap { m in
                    Range(m.range(at: 1), in: code).map { "\(f.path): \(code[$0])" }
                }
            })
    }
    let found = named(declaration)
    #expect(found.subtracting(guarded.keys).sorted() == [], "new: list each with what guards it")
    #expect(Set(guarded.keys).subtracting(found).sorted() == [], "gone: take it off the list")
    // `nonisolated(unsafe)` stops the same checks for one value. The daemon's code has none
    // (`theDaemonKeepsNoProcessGlobals`); the rest's are listed the same way.
    let unsafeGuarded: [String: String] = [
        "Sources/kelpd/main.swift: sources": "top-level code on the main thread; the handlers only keep it alive",
        "Sources/kelp/kelp.swift: args": "the CLI's top-level code, on its one thread",
        "Sources/DesignKit/Glyph.swift: symbolCache": "NSCache is thread-safe; the images it hands out aren't changed",
        "Sources/DesignKit/Formatting.swift: spanFormatters": "NSCache is thread-safe, and so is formatting",
        "Sources/DesignKit/LoadingView.swift: patience": "a test's knob, set and read on the main thread",
        "Sources/DesignKit/LoadingView.swift: held": "a test's knob, set and read on the main thread",
        "Sources/DesignKit/TextSize.swift: truncatingTail": "made once and only read: nothing changes it after",
        "Sources/Builtins/Databases/EnginePresets.swift: text": "made once and only read by the image's drawing block",
        "Sources/Builtins/Browser/PageTranslation.swift: session":
            "macOS makes it for the one closure that uses it, and nothing else keeps it",
        "Sources/KelpKit/Shared/TitleWords.swift: kept":
            "NSCache is thread-safe; the forms it hands out aren't changed",
        "Sources/KelpKit/App/MenuLeaves.swift: bar": "the menu itself, asked for its keys on the main thread",
        "Sources/KelpKit/App/Updates.swift: install":
            "Sparkle's block, called on the main thread where it was handed over",
        "Sources/SpeechKit/SoundLine.swift: left":
            "one piece of sound, which the converter asks for at once and on the thread that called it"
    ]
    let unsafe = named(
        try NSRegularExpression(
            pattern:
                #"nonisolated\(unsafe\)\s+(?:(?:private|fileprivate|public|package|static)\s+)*(?:let|var)\s+(\w+)"#
        ))
    #expect(unsafe.subtracting(unsafeGuarded.keys).sorted() == [], "new: list each with what guards it")
    #expect(Set(unsafeGuarded.keys).subtracting(unsafe).sorted() == [], "gone: take it off the list")
}

/// Every method is called by a test, by its type or its name: one no test calls can break unseen. The ones no test calls
/// yet are listed; the list only shrinks (a new method comes with its test, and one that gets a test comes off it). A
/// call is made in code: `Name(…)` or `Name.name` handed to a function (`c.call(Name(…))`, `vms.create(Name(…))`, a
/// `let` of one handed on), `Name(…).handle(`, or its wire name as a call sends it. One only made
/// (`_ = Name()`), built only for the agent rules' tables (AgentRules*Tests.swift) or to read its `.fence` runs no
/// handler.
@Test func everyMethodIsCalledByATest() throws {
    let untested: Set<String> = []
    let declaration = try NSRegularExpression(
        pattern: #"(?:struct|enum) (\w+): [^{\n]*\b(?:RPCMethod|InternalMethod)\b[^{]*\{"#)
    var methods: [String: String] = [:]   // type → wire name
    for f in sources(coreDirs) {
        for m in declaration.matches(in: f.text, range: NSRange(f.text.startIndex..., in: f.text)) {
            guard let type = Range(m.range(at: 1), in: f.text), let end = Range(m.range, in: f.text) else { continue }
            let name = f.text[end.upperBound...].firstMatch(of: /static let name = "([^"]+)"/).map { String($0.1) }
            methods[String(f.text[type])] = name ?? ""
        }
    }
    #expect(methods.count > 150, "the methods weren't found: \(methods.count)")
    let tests = sources(["Tests"]).filter {
        !$0.path.hasPrefix("Tests/ArchitectureTests/") && !$0.path.hasPrefix("Tests/DaemonTests/AgentRules")
    }
    let handed = #"(?:[\w?!)]\(\s*|\w:\s*)(?:try\s+)?(?:await\s+)?"#   // a call's first argument, or a labelled one
    let made = try NSRegularExpression(
        pattern: handed + #"([A-Z]\w*)(?:\(|\.name\b)|\b([A-Z]\w*)\((?:[^()]|\([^()]*\))*\)\.handle\("#)
    let fenceOnly = try NSRegularExpression(pattern: #"\b[A-Z]\w*\((?:[^()]|\([^()]*\))*\)\.fence\b"#)
    let handedName = try NSRegularExpression(pattern: handed + #"\b(\w+)(?=\s*[,)])"#)
    let names = Set(
        tests.flatMap { f in
            let all = codeOnly(f.text)
            let code = fenceOnly.stringByReplacingMatches(
                in: all, range: NSRange(all.startIndex..., in: all), withTemplate: "")
            let direct = made.matches(in: code, range: NSRange(code.startIndex..., in: code)).compactMap { m in
                [1, 2].lazy.compactMap { Range(m.range(at: $0), in: code) }.first.map { String(code[$0]) }
            }
            // `let add = ArtifactAdd(…)`, then `c.call(add)`: the names handed on, gathered once.
            let handedOn = Set(
                handedName.matches(in: code, range: NSRange(code.startIndex..., in: code)).compactMap {
                    Range($0.range(at: 1), in: code).map { String(code[$0]) }
                })
            let kept = code.matches(of: #/\blet (\w+) = ([A-Z]\w*)\(/#).filter { handedOn.contains(String($0.1)) }
                .map { String($0.2) }
            return direct + kept
        })
    // Strings kept, comments gone (a `//` after a space or at a line's start: not the one in "https://").
    let comment = #"(?m)(^|\s)//.*$"#
    let text = tests.map { $0.text.replacingOccurrences(of: comment, with: "", options: .regularExpression) }
        .joined(separator: "\n")
    // Every wire name a call sends: a call's first argument (`c.call("repo.clone", …)`), a request's `method:` or the
    // `"method":` of a line written by hand. Gathered once (a search of all the tests for each method took seconds).
    // One only quoted elsewhere (a list, a message) calls nothing.
    let quoted = Set(
        try NSRegularExpression(pattern: #"(?:\(\s*|method:\s*|"method":\s*)"([\w./-]+)(?=")"#).matches(
            in: text, range: NSRange(text.startIndex..., in: text)
        )
        .compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } })
    let called = Set(methods.filter { type, name in names.contains(type) || quoted.contains(name) }.keys)
    let uncalled = Set(methods.keys).subtracting(called)
    #expect(uncalled.subtracting(untested).sorted() == [], "no test calls these: add one")
    #expect(untested.subtracting(uncalled).sorted() == [], "called by a test now, or gone: take them off the list")
}

/// Every `RPCEvent` is in `rpcEvents`: one left out is sent by the daemon, dropped by every client and missing from
/// rpc.json, and nothing says so.
@Test func everyEventIsListed() throws {
    let declaration = try NSRegularExpression(pattern: #"\b(?:struct|enum|extension) (\w+):[^{\n]*\bRPCEvent\b"#)
    var declared: Set<String> = []
    for f in sources(coreDirs) {
        for m in declaration.matches(in: f.text, range: NSRange(f.text.startIndex..., in: f.text)) {
            if let type = Range(m.range(at: 1), in: f.text) { declared.insert(String(f.text[type])) }
        }
    }
    let events = try #require(sources(coreDirs).first { $0.path.hasSuffix("/AllEvents.swift") }?.text)
    let list = try #require(events.firstMatch(of: /rpcEvents: \[any RPCEvent\.Type\] = \[([^\]]*)\]/)?.1)
    let listed = Set(list.matches(of: /(\w+)\.self/).map { String($0.1) })
    #expect(declared.count > 20, "the events weren't found: \(declared.count)")
    #expect(declared.subtracting(listed).sorted() == [], "add these to rpcEvents (CoreEvents/AllEvents.swift)")
    #expect(listed.subtracting(declared).sorted() == [], "listed but not an RPCEvent")
}

/// A change to a module compiles again the files that use it. Two things make that far more files, and nothing says so:
/// an extension of a type from outside the module (`extension [Row]` is one of Array), even a private one, and an
/// operator of its own (`<`, `+`, `==`). Each ties the module to every file that uses that type or operator: one
/// `extension [DatabaseRun]` made a line in CoreDatabases compile 1,511 files, not 128. What everyone's types need
/// stands in CoreBasics, where nearly nothing changes. A part of Core extends nothing from outside it.
@Test func sharedModulesReachOnlyThoseWhoUseThem() throws {
    let declaration = /(?m)^ *(?:[a-z()]+ )*(?:struct|enum|class|actor|protocol) (\w+)/
    let extended = /(?m)^ *(?:@\w+ )*(?:[a-z]+ )*extension ([^\s:{]+)/
    let ownOperator = /\bstatic func *[^\w\s(`]+/
    let everyones: Set = [
        "String", "Substring", "StringProtocol", "Character", "Data", "Array", "Dictionary", "Set", "Sequence",
        "Collection", "RandomAccessCollection", "Optional", "Result", "Bool", "Int", "Double", "CGFloat", "Error",
        "Date",
        "URL", "FileManager", "NSString", "NSRange", "NSRect", "NSAttributedString", "Logger", "JSONValue", "Session"
    ]
    let parts = coreDirs.filter { !["Sources/Core", "Sources/CoreBasics", "Sources/CoreEvents"].contains($0) }
    let shared = ["Core", "Agents", "AgentData", "GitKit", "Integrations", "Markdown", "EditorKit"].map {
        "Sources/" + $0
    }
    for module in parts + shared {
        let files = sources([module]).map { (path: $0.path, code: codeOnly($0.text)) }
        #expect(!files.isEmpty, "\(module) wasn't found")
        let own = Set(files.flatMap { $0.code.matches(of: declaration).map { String($0.1) } })
        for f in files {
            let outside = f.code.matches(of: extended).map { String($0.1) }.filter { type in
                let name = String(type.prefix { $0 != "." && $0 != "<" })
                return !own.contains(name)
                    && (parts.contains(module) || type.hasPrefix("[") || everyones.contains(name))
            }
            #expect(
                outside == [],
                "\(f.path) extends a type from outside \(module): a function of the module's own type, or CoreBasics")
            #expect(
                f.code.matches(of: ownOperator).map { String($0.0) } == [],
                "\(f.path) has an operator of its own: a method with a name instead")
        }
    }
}

/// "Is this path in that folder" is `Paths.inside`, which follows links and `..`: by hand (`a == b || a.hasPrefix(b +
/// "/")`, a workspace found by `hasPrefix($0.path + "/")`) a path spelled another way (/tmp for /private/tmp, a link)
/// isn't in its own project. (A `hasPrefix(root + "/")` that then drops the root to show the rest is a string's, not
/// this question, so it isn't counted.)
@Test func pathsAreCheckedForAFolderOneWay() throws {
    let byHand = try NSRegularExpression(
        pattern: #"\.hasPrefix\(\$0\.path \+ \)|\b([\w.$]+) == ([\w.$]+) \|\| \1\.hasPrefix\(\2 \+ \)"#)
    let found = sources(["Sources"]).flatMap { f in
        let code = codeOnly(f.text)
        return byHand.matches(in: code, range: NSRange(code.startIndex..., in: code)).map { m in
            "\(f.path):\(line(of: Range(m.range, in: code)?.lowerBound ?? code.startIndex, in: code))"
        }
    }
    #expect(found == [], "use Paths.inside")
    // Any other `x.hasPrefix(y + "/")`: each file that has one says why it isn't this question, or it fails.
    let spelled: [String: String] = [
        "Sources/Core/System/Paths.swift": "`Paths.relative`, given a root it then drops",
        "Sources/Core/System/RemoteHost.swift": "a host's path, which this Mac can't resolve",
        "Sources/Core/Extensions/ExtensionFiles.swift": "both sides resolved first (`Paths.real`)",
        "Sources/CoreMachines/VMs.swift": "a standardized path against the home folder, then the part below it",
        "Sources/Builtins/Agents/Addons/AddonTexts.swift": "an item's path against folders built from the same root",
        "Sources/Builtins/Browser/BrowserHistory.swift": "addresses, not paths",
        "Sources/Builtins/Files/FilesPanel+Outline.swift": "the file tree's keys, all spelled from its root",
        "Sources/Builtins/Files/FileNode.swift": "the file tree's keys, all spelled from its root",
        "Sources/Daemon/Databases/DatabaseCopy.swift": "both sides resolved first, after `Paths.inside`",
        "Sources/Daemon/Hosts/HostFiles.swift": "a host's path, which this Mac can't resolve",
        "Sources/Daemon/Hosts/ThisMacStats.swift":
            "a command line against the folder Kelp runs from, as ps prints both",
        "Sources/Daemon/Sessions/Live/LiveSessionState+Output.swift": "ids of a program's status records, not paths",
        "Sources/Daemon/Workspaces/DiskUsage+Host.swift": "a host's paths, rebased from one root to another",
        "Sources/Daemon/Workspaces/DiskUsage+Temp.swift": "open files, thousands, as the system resolved them",
        "Sources/Daemon/Workspaces/DiskUsage.swift": "paths of one listing (git's, du's), relative or spelled alike",
        "Sources/KelpKit/Extensions/ExtPages.swift": "both sides resolved first (`resolvingSymlinksInPath`)",
        "Sources/KelpKit/Extensions/ExtWebController.swift": "both sides resolved first (`resolvingSymlinksInPath`)"
    ]
    // The folder may be any expression, a call's result too (`Artifacts.dir(root: x).path + "/"`).
    let prefix = try NSRegularExpression(pattern: #"\.hasPrefix\((?:[^()\n]|\([^()\n]*\))+ \+ "/"\)"#)
    let files = Set(
        sources(["Sources"]).filter { f in
            let code = f.text.replacingOccurrences(of: #"(?m)(^|\s)//.*$"#, with: "", options: .regularExpression)
            return prefix.firstMatch(in: code, range: NSRange(code.startIndex..., in: code)) != nil
        }.map(\.path))
    #expect(files.subtracting(spelled.keys).sorted() == [], "use Paths.inside, or say here why it's not that question")
    #expect(Set(spelled.keys).subtracting(files).sorted() == [], "none left: take it off the list")
}

/// The main window is Workbench's to reach (`Shell/Workbench*.swift`): the rest of the shell asks it (`editors`,
/// `mainWindow`, `showPanel`…), as the built-ins do, so what acts on the window has one way in. The window hands itself
/// over (MainWindow.swift), the one place outside that names it.
@Test func theWindowIsReachedThroughTheWorkbench() throws {
    let reach = try NSRegularExpression(pattern: #"\bworkbench\.window\b(?!\s*=\s*self\b)"#)
    let found = sources(["Sources/KelpKit", "Sources/Builtins"]).filter {
        !(($0.path as NSString).lastPathComponent.hasPrefix("Workbench") && $0.path.contains("/Shell/"))
    }.flatMap { f in
        let code = codeOnly(f.text)
        return reach.matches(in: code, range: NSRange(code.startIndex..., in: code)).map { _ in f.path }
    }
    #expect(found == [], "the window reached around Workbench: \(found)")
}

/// Only TerminalKit touches libghostty, and only the daemon's screen read libghostty-vt: its C API moves with every
/// Ghostty, and a second place that calls it is a second place to fix. (The app's target is given GhosttyKit too, to
/// link it, so the compiler alone doesn't hold this.)
@Test func onlyTerminalKitTouchesGhostty() throws {
    let found = try matches(#"^import Ghostty(?:Kit|Vt)\b|\bghostty_\w+\("#, in: ["Sources"])
    #expect(
        found.filter {
            !$0.hasPrefix("Sources/TerminalKit/") && !$0.hasPrefix("Sources/Daemon/Sessions/ScreenRead.swift:")
        } == []
    )
}

/// State is `@Observable` and AppKit follows it with `track`: a notification of the app's own ("go read X again")
/// reaches whoever remembered to listen, and nothing says who didn't. The system's own (a window resized, the screen
/// locked) aren't these.
@Test func theAppSendsNoNotificationsOfItsOwn() throws {
    let below = ["Sources/DesignKit", "Sources/EditorKit", "Sources/WorkbenchKit"] + coreDirs
    let names = try matches(#"Notification\.Name\((?!"com\.apple\.)"#, in: appDirs + below)
    #expect(names == [])
}

/// `MainActor.assumeIsolated` crashes off the main thread and nothing checks it before it runs: each says, on its line or
/// the one above, which callback of AppKit, WebKit or FileWatcher brought it there. The count is the ones that don't
/// say yet. (TerminalKit's aren't counted: it changes only when asked.)
@Test func anAssumedMainThreadSaysWhoCalled() {
    let bare = sources(["Sources"]).filter { !$0.path.hasPrefix("Sources/TerminalKit/") }.flatMap { f in
        let lines = f.text.components(separatedBy: "\n")
        return lines.indices.filter { i in
            lines[i].contains("MainActor.assumeIsolated") && !lines[i].contains("//")
                && !(i > 0 && lines[i - 1].contains("//"))
        }.map { "\(f.path):\($0 + 1)" }
    }
    #expect(bare.count <= 35, "say which callback delivers it on the main thread: \(bare)")
    #expect(bare.count >= 35, "\(bare.count) say nothing now: lower this")
}

/// UserDefaults holds what one Mac likes to see (a width, a fold, the agent asked last). What names a daemon's record
/// (a workspace, a session, a project) is the daemon's (`UIState`, `state.get|set`), where a second window, the phone
/// and a restored home find it; the daemon and the libraries keep no defaults at all. A budget, not a ratchet: a new
/// per-Mac preference raises it, said in the commit; state that names a record goes to `UIState` instead.
@Test func defaultsHoldOnlyWhatOneMacPrefers() throws {
    // SwiftUI's `@AppStorage` and `@SceneStorage` are UserDefaults by another name.
    let all = try matches(#"\bUserDefaults\b|@AppStorage\b|@SceneStorage\b"#, in: ["Sources"])
    let app = all.filter { f in appDirs.contains { f.hasPrefix($0 + "/") } }
    // +2: reading and saving the commit writer's personal message instructions; neither names a daemon record.
    // +2: noting at quit whether the main window was in full screen, and reading it at launch.
    // +3: where the files on a server's page were left, by its ssh name, which is this Mac's own (~/.ssh/config).
    // +1: what a double-click on a title bar does, the system's own setting (`TitleBarWindow`).
    // +2: the Dock icon last chosen, for the launch before the settings arrive and for the Dock while Kelp is closed.
    // +4: how far a site is zoomed, and the visited pages' names beside their addresses.
    // +1: clearing the pages visited.
    // +2: when each page was visited, beside its address and name.
    // +2: how a site looks: what of it is hidden, and whether it's always dark.
    // +9: which of the window's halves show and where the wall between them is, that the panels are down to their
    // icons, and that a column stood folded, whose narrow width the split view saved.
    // +4: the panel that was open beside the chats, and that the one beside a page was closed.
    // −3: the visited pages are read and written in one place.
    // +2: whether long lines of code wrap in the chats, for a block of code and for changed lines.
    // +2: the language the microphone listens in, as the Mac's own dictation has it.
    #expect(app.count <= 110, "names a workspace, session or project? UIState. A per-Mac preference: raise this")
    #expect(app.count >= 110, "\(app.count) now: lower this")
    #expect(all.count == app.count, "defaults under the app: \(all.filter { !app.contains($0) })")
}

/// A wait (`asyncAfter`) where an event says the thing is ready works on the Mac it was timed on and nowhere slower:
/// follow the event (`track`, a delegate call, a completion); a wait that is motion takes `Motion`'s time through
/// `Debounce` or a timer its owner can cancel. The count is the ones there are; it only goes down.
@Test func theAppWaitsForEventsNotForTime() throws {
    let waits = try matches(#"\.asyncAfter\("#, in: appDirs)
    // +3 that are timers, not waits: a command the user's page holds gives up (`AgentDrive.handedBack`), the strip
    // asks whether to hand a page back that the user left alone (`BrowserTab.remindAfter`), and `kelp artifact export`
    // gives up on a page that never draws (`Builtins.exportPage`).
    #expect(waits.count <= 20, "a wait in place of the event that says it's ready: \(waits)")
    #expect(waits.count >= 20, "\(waits.count) now: lower this")
}

/// A test waits for what it waits on (`waitFor`), not for a time: a sleep guesses how long something takes, too long on
/// a quiet machine and too short on a busy one, and a "nothing happened" after one passes whatever happened later. The
/// count holds both ways: a sleep that goes lowers it. A wait handed to a clock (`asyncAfter`, a timer) is one too.
@Test func testsSleepOnlyWhereTimeIsTheSubject() throws {
    let sleep = try NSRegularExpression(
        pattern: #"Task\.sleep|usleep\(|Thread\.sleep|sleep\(for:|\.asyncAfter\(|\bscheduledTimer\(|\bTimer\("#)
    let count = sources(["Tests"]).map { f in
        let code = codeOnly(f.text)
        return sleep.numberOfMatches(in: code, range: NSRange(code.startIndex..., in: code))
    }.reduce(0, +)
    // +1: how much a process slowed down runs in a while (`ProcessBrake`).
    #expect(count == 26, "sleeps in the tests: wait for the event instead (`waitFor`), or lower the count")
}

/// A test clicks a button with `click(_:)`, never `performClick`: its highlight runs AppKit's own event loop, after
/// which an event from the window server stops the test's main run loop, and the test process quits there with exit
/// code 0 and no summary. On main from 2026-11-29, a third of the one-at-a-time app tests ran neither locally nor in CI
/// that way.
@Test func testsClickWithoutAppKitsEventLoop() throws {
    let found = sources(["Tests"]).filter { codeOnly($0.text).contains(".performClick(") }.map(\.path)
    #expect(found == [], "click(_:) instead: \(found)")
}

/// A test's limit grows with its waits (`.timeLimit(minutes:)` from TestSupport): a fixed one beside waits stretched by
/// KELP_TEST_SLOW failed CI runs whose waits all held.
@Test func testLimitsGrowWithTheirWaits() throws {
    let fixed = try matches(#"\.timeLimit\(\.minutes"#, in: ["Tests"]).filter { !$0.hasPrefix("Tests/TestSupport/") }
    #expect(fixed.isEmpty, "a fixed time limit: use .timeLimit(minutes:) \(fixed)")
}

/// What `try?` drops, spelled out: a `catch {}`, or one that only returns a stand-in (`return`, `return nil`, `[]`,
/// `false`, a string…) or goes on (`continue`, `break`). `failuresAreNotSwallowed` counts the `try?`s. Each module's
/// count is a ceiling that holds both ways.
@Test func emptyCatchesAreCounted() throws {
    // Builtins +1: a frame that no longer answers took its sign-in with it (`BrowserTab.signInShown`).
    // Builtins +1: a wait in the chat view that a newer question ends (`ChatModel.passed`).
    // Builtins +1: a locked Keychain only leaves the user's login out of a given page's line (`BrowserTab.signIns`).
    // Builtins +1: the wait before Bitwarden closes, ended because it was used again or closed (`Bitwarden.used`).
    // Builtins +1: the wait before a host's file is copied for Quick Look, ended by the next file (`HostLooks`).
    let ceilings = [
        "Daemon": 39, "Core": 14, "CoreMachines": 3, "Builtins": 34, "KelpKit": 6, "DesignKit": 4, "EditorKit": 3,
        "kelp": 2, "KelpVM": 2,
        "Agents": 1, "LSPKit": 1, "GitKit": 1, "Integrations": 1
    ]
    let modules = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Sources").path)
        .filter { !$0.hasPrefix(".") }
    // Strings are gone from the code read (`codeOnly`): `return "none"` reads as `return`.
    let emptyCatch = try NSRegularExpression(
        pattern:
            #"catch(?:\s+_|\s+let\s+\w+)?\s*\{\s*(?:(?:return(?:\s+(?:nil|\[\]|\[:\]|false|true|0|\.none))?|continue|break)\s*)?\}"#
    )
    for module in modules {
        let ceiling = ceilings[module] ?? 0
        let n = sources(["Sources/" + module]).map { f in
            let code = codeOnly(f.text)
            return emptyCatch.numberOfMatches(in: code, range: NSRange(code.startIndex..., in: code))
        }.reduce(0, +)
        #expect(n <= ceiling, "empty catches in \(module): \(n), over its ceiling")
        #expect(n >= ceiling, "empty catches in \(module): \(n), under its ceiling \(ceiling): lower it")
    }
}

/// Questions are awaited sheets (`runSheet`): an alert begun by hand skips what every question gets there (no
/// destructive default) and leaves its answer to a callback.
@Test func questionsAreAskedThroughRunSheet() throws {
    let below = ["Sources/DesignKit", "Sources/EditorKit"]
    let byHand = try matches(#"\balert\.(beginSheetModal|runModal)\("#, in: appDirs + below)
    #expect(byHand.filter { !$0.hasPrefix("Sources/DesignKit/Sheets.swift") } == [])
}

/// A popover a click opens grows out of its button, which Reduce Motion stills: each file that shows one makes it with
/// `Popover.make`, or says whether it animates (`false` for one that follows the pointer). The system default animates
/// always.
@Test func popoversSayWhetherTheyAnimate() {
    let still = sources(appDirs + ["Sources/DesignKit", "Sources/EditorKit"]).filter {
        let code = codeOnly($0.text)
        return code.contains("popover.show(relativeTo:") && !code.contains("popover.animates =")
            && !code.contains("Popover.make(")
    }.map(\.path)
    #expect(still == [], "make it with Popover.make, or set popover.animates before it shows")
}

/// An agent's screen is read five times a second while it writes, row by row. A pattern written where it is used is
/// parsed again each time (`HeldRegex`): a look at a long answer took 40 ms that way, and takes 5 with them held.
@Test func whatReadsAScreenHoldsItsPatterns() throws {
    let loose = try matches(#"(?:of: |(?<!HeldRegex)\()/[^/*]"#, in: ["Sources/Agents"]).filter {
        $0.hasPrefix("Sources/Agents/Drawn")
    }
    #expect(loose == [], "in a HeldRegex: \(loose)")
}
