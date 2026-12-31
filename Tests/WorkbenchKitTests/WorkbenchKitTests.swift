import Core
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@Test func addPutsTabsInTheFocusedGroup() throws {
    var l = WorkspaceLayout()
    let a = l.add("session:a")   // the first tab makes the first group
    let g = try #require(l.focused)
    let b = l.add("file:///x")
    let c = l.add("file:///y", to: g, at: 0)
    #expect(l.root == .pane(g))
    #expect(l.groups[g]?.tabs == [c, a, b])
    #expect(l.focusedGroup?.selectedTab == c)
    #expect(l.tab(uri: "file:///x") == b)
}

@Test func splitMovesATabIntoANewGroupBeside() throws {
    var l = WorkspaceLayout()
    let a = l.add("a"), b = l.add("b")
    let g = try #require(l.focused)
    l.split(b.id, from: g, vertical: true, before: false)
    let h = try #require(l.group(of: b.id))
    #expect(h != g && l.focused == h)
    #expect(l.root == .split(vertical: true, children: [.pane(g), .pane(h)]))
    #expect(l.groups[g]?.tabs == [a])
    // A group's only tab split off that same group changes nothing.
    let before = l
    l.split(b.id, from: h, vertical: false, before: true)
    #expect(l == before)
}

@Test func edgeDropSpansTheWholeSide() throws {
    var l = WorkspaceLayout()
    _ = l.add("a")
    let b = l.add("b")
    let g = try #require(l.focused)
    l.split(b.id, from: g, vertical: true, before: false)
    let h = try #require(l.focused)
    let c = l.add("c", to: h)
    l.splitRoot(c.id, vertical: false, before: false)
    let k = try #require(l.group(of: c.id))
    #expect(
        l.root
            == .split(vertical: false, children: [.split(vertical: true, children: [.pane(g), .pane(h)]), .pane(k)]))
}

@Test func movingToAGroupThatIsGoneKeepsTheTab() throws {
    var l = WorkspaceLayout()
    let a = l.add("a")
    let g = try #require(l.focused)
    l.move(a.id, to: "no-such-group")   // a drop target from a layout that has changed since
    #expect(l.groups[g]?.tabs == [a])
}

@Test func movingTheLastTabOutRemovesItsGroup() throws {
    var l = WorkspaceLayout()
    let a = l.add("a"), b = l.add("b")
    let g = try #require(l.focused)
    l.split(b.id, from: g, vertical: true, before: false)
    let h = try #require(l.focused)
    l.move(a.id, to: h, index: 0)
    #expect(l.groups[g] == nil)
    #expect(l.root == .pane(h))
    #expect(l.groups[h]?.tabs == [a, b])
    #expect(l.groups[h]?.selected == a.id && l.focused == h)
}

@Test func closingTabsCollapsesSplitsButKeepsTheLastGroup() throws {
    var l = WorkspaceLayout()
    let a = l.add("a"), b = l.add("b"), c = l.add("c")
    let g = try #require(l.focused)
    l.select(b.id)
    l.remove(b.id)
    #expect(l.groups[g]?.selected == c.id)   // the neighbour that took its place
    l.split(c.id, from: g, vertical: false, before: false)
    let h = try #require(l.focused)
    l.remove(c.id)
    #expect(l.groups[h] == nil)
    #expect(l.root == .pane(g) && l.focused == g)
    l.remove(a.id)
    #expect(l.root == .pane(g) && l.allTabs.isEmpty)
}

@Test func fileURIsRoundTrip() {
    let u = TabURI.file("/tmp/my dir/a.swift", line: 12)
    #expect(u == "file:///tmp/my%20dir/a.swift#L12")
    #expect(TabURI.scheme(u) == "file")
    let (path, line) = TabURI.filePath(u)
    #expect(path == "/tmp/my dir/a.swift" && line == 12)
    #expect(TabURI.filePath("/tmp/x").line == nil)
    #expect(TabURI.body("ext:my.ext/view") == "my.ext/view")
}

@Test func diffURIsCarryWhatTheyShow() {
    #expect(TabURI.diff("w1") == "diff:w1")
    #expect(
        TabURI.diff("w1", file: "my dir/a&b.swift", source: .staged)
            == "diff:w1?file=my%20dir/a%26b.swift&source=staged")
    #expect(TabURI.scheme(TabURI.diff("w1", commit: "abc")) == "diff")
}

@Test func normalizeTakesWhatPeopleType() {
    #expect(TabURI.normalize("Sources/a.swift:12", cwd: "/repo") == "file:///repo/Sources/a.swift#L12")
    #expect(TabURI.normalize("/abs/b.swift", cwd: "/repo") == "file:///abs/b.swift")
    #expect(TabURI.normalize("localhost:3000", cwd: "/repo") == "http://localhost:3000")
    #expect(TabURI.normalize("https://x.dev/a:1", cwd: "/repo") == "https://x.dev/a:1")
    #expect(TabURI.normalize("session:abc", cwd: "/repo") == "session:abc")
}

@Test func keySpecsParseAndFormat() throws {
    #expect(KeySpec("cmd+shift+k") == KeySpec(key: "K", mods: [.command, .shift]))
    #expect(KeySpec("Command+Alt+S") == KeySpec(key: "s", mods: [.command, .option]))
    #expect(KeySpec("opt+cmd+return")?.key == "\r")
    #expect(KeySpec("ctrl+up")?.key == "\u{F700}")
    #expect(KeySpec("cmd+plus")?.key == "+")
    #expect(KeySpec("cmd+") == nil)
    for s in ["shift+cmd+k", "opt+cmd+return", "ctrl+up", "shift+cmd+plus", "ctrl+opt+shift+cmd+left", "cmd+1", "esc"] {
        #expect(KeySpec(s)?.description == s)
    }
    #expect(KeySpec(key: "\u{7f}", mods: [.command]).description == "cmd+delete")
}

@Test func layoutSplitMoveRemove() {
    var l = LayoutNode.pane("a")
    l = l.inserting("b", beside: "a", vertical: true, before: false)
    l = l.inserting("c", beside: "b", vertical: false, before: false)
    #expect(l.sessions == ["a", "b", "c"])
    let moved = l.removing("c")!.inserting("c", beside: "a", vertical: true, before: true)
    #expect(moved.sessions == ["c", "a", "b"])
    #expect(LayoutNode.pane("a").removing("a") == nil)
    #expect(l.removing("a")?.removing("b")?.removing("c") == nil)
}

/// Divider positions are kept per split: the key survives tab changes and changes when the split gets another pane.
@Test func layoutSplitKeys() {
    let l = LayoutNode.pane("a").inserting("b", beside: "a", vertical: true, before: false).inserting(
        "c", beside: "b", vertical: false, before: false)
    #expect(l.splitKeys == ["a,b", "b,c"])
    #expect(LayoutNode.pane("a").splitKeys.isEmpty)
    #expect(l.removing("c")?.splitKeys == ["a,b"])
}

@Test func languageForAPath() throws {
    let json = #"""
        [{ "id": "python", "extensions": ["py"],
           "server": { "command": "pyright-langserver", "args": ["--stdio"], "install": "npm i -g pyright" } },
         { "id": "dockerfile", "extensions": [], "fileNames": ["Dockerfile"] }]
        """#
    let specs = try JSONDecoder().decode([LanguageSpec].self, from: Data(json.utf8))
    #expect(
        try #require(specs.first)
            == LanguageSpec(
                id: "python", extensions: ["py"],
                server: .init(command: "pyright-langserver", args: ["--stdio"], install: "npm i -g pyright")))
    #expect(LanguageSpec.find("/a/b/main.PY", in: specs)?.id == "python")
    #expect(LanguageSpec.find("/a/Dockerfile", in: specs)?.id == "dockerfile")
    #expect(LanguageSpec.find("/a/b/main.rb", in: specs) == nil)
    #expect(LanguageSpec.find("/a/b/Makefile", in: specs) == nil)
    // A later language with the same id replaces the earlier one, files and server.
    let mine = LanguageSpec(id: "python", extensions: ["pyi"], server: .init(command: "pylsp"))
    #expect(LanguageSpec.find("x.pyi", in: specs + [mine])?.server?.command == "pylsp")
    #expect(LanguageSpec.find("x.py", in: specs + [mine]) == nil)
}

/// A language's servers: its own first, then those beside it; the user's settings for one replace the manifest's.
@Test func aLanguagesServersAndTheUsersSettingsForThem() throws {
    let json = #"""
        { "id": "python", "extensions": ["py"], "server": { "command": "pyright-langserver" },
          "servers": [{ "command": "ruff", "args": ["server"], "optional": true, "settings": { "lineLength": 100 } }] }
        """#
    let py = try JSONDecoder().decode(LanguageSpec.self, from: Data(json.utf8))
    #expect(py.allServers.map(\.command) == ["pyright-langserver", "ruff"])
    #expect(py.allServers[1].optional == true && py.allServers[1].settings == .object(["lineLength": .int(100)]))
    #expect(LanguageSpec(id: "c", extensions: ["c"]).allServers.isEmpty)
    let mine = py.allServers[1].with(.object(["options": .object(["a": .int(1)])]))
    #expect(mine.options == .object(["a": .int(1)]) && mine.settings == .object(["lineLength": .int(100)]))
    #expect(py.allServers[1].with(nil) == py.allServers[1])
}

@Test func languageCommands() throws {
    let json =
        #"{ "id": "python", "extensions": ["py"], "run": "python3 ${file}", "test": "pytest ${file} -k ${symbol}", "format": "ruff format -" }"#
    let py = try JSONDecoder().decode(LanguageSpec.self, from: Data(json.utf8))
    #expect(
        py
            == LanguageSpec(
                id: "python", extensions: ["py"], run: "python3 ${file}", test: "pytest ${file} -k ${symbol}",
                format: "ruff format -"))
    #expect(py[command: "test"] == "pytest ${file} -k ${symbol}" && py[command: "lint"] == nil)
    // Values arrive as one argument each, spaces and quotes included; unknown names stay for the shell.
    let vars = ["file": "/My Code/it's.py", "symbol": "", "line": "12"]
    let cmd = ShellTemplate.fill("printf '<%s>' ${file} -k ${symbol} ${HOME} '${line}' # ${line}") { vars[$0] }
    #expect(try sh("/bin/zsh", cmd) == "</My Code/it's.py><-k><><\(NSHomeDirectory())><12>")
}

private func sh(_ shell: String, _ cmd: String) throws -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: shell)
    p.arguments = ["-c", cmd]
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    try p.run()
    p.waitUntilExit()
    return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
}

/// Wherever a template puts a placeholder (bare, in quotes, in $(…), in a comment, in a here-document), a value with
/// $(…), backticks, quotes or a newline never runs, in zsh (Shell.run) or sh.
@Test func aValueInAShellTemplateNeverRuns() throws {
    let marker = tmp().path + "/kelp-pwned-\(UUID().uuidString.prefix(6))"
    let evil = "x\nEOF\ntouch \(marker)\n$(touch \(marker)) `touch \(marker)`; touch \(marker) \" ' \\ end"
    let templates = [
        "printf %s ${v}", "printf %s \"${v}\"", "printf %s '${v}'", "printf %s \"PR: ${v}!\"",
        "printf %s \"$(printf %s ${v})\"", "printf %s ${v}#${v}", "# don't\nprintf %s ${v}", "true # ${v}",
        "cat <<EOF\n${v}\nEOF", "cat <<'EOF'\n${v}\nEOF", "cat <<-EOF\n${v}\nEOF",
        "printf %s '$(' && (true) && printf %s ${v}"   // a $( in quotes opens nothing, so its ) closes nothing
    ]
    for shell in ["/bin/zsh", "/bin/sh"] {
        for t in templates {
            let printed = try sh(shell, ShellTemplate.fill(t) { $0 == "v" ? evil : nil })
            #expect(!FileManager.default.fileExists(atPath: marker), "\(shell) ran from \(t.debugDescription)")
            if !t.contains("#"), !t.contains("'EOF'") {
                #expect(printed.contains(evil), "\(shell) \(t.debugDescription): \(printed.debugDescription)")
            }
        }
    }
}

/// A value in a string another shell runs as code (`sh -c '…'`, eval, a here-document fed to sh, ssh's command for the
/// host, python -c) stays data there too: that shell expands it from the environment, quoted, instead of reading it as
/// its own code.
@Test func aValueInANestedShellStaysData() throws {
    func fill(_ template: String, _ value: String) -> String {
        ShellTemplate.fill(template, named: ["title": value]) { $0 == "title" ? value : nil }
    }
    let shapes = [
        #"sh -c 'printf %s ${title}'"#, #"bash -lc 'printf %s ${title}'"#, #"eval 'printf %s ${title}'"#,
        #"/bin/sh -c 'printf %s ${title}'"#, #"env bash -c 'printf %s ${title}'"#, #"sh -c "printf %s ${title}""#,
        #"/bin/bash -c "printf %s ${title}""#, "sh <<EOF\nprintf %s ${title}\nEOF",
        "cat <<EOF | sh\nprintf %s ${title}\nEOF",
        #"ssh -o x=y host 'printf %s ${title}'"#, #"ssh host "printf %s ${title}""#, #"ssh host printf %s ${title}"#,
        #"ssh -o x=y host 'cd /' \; printf %s ${title}"#,
        #"printf %s "$KELP_title""#, #"sh -c 'printf %s "$KELP_title"'"#,
        #"python3 -c 'import os; print(os.environ["KELP_title"], end="")'"#
    ]
    // ssh is a stand-in that joins the words after the host into one command line for sh, as ssh does for a host.
    let shim = "ssh() { [ \"$1\" = -o ] && shift 2; shift; sh -c \"$*\"; }; "
    for template in shapes {
        #expect(try sh("/bin/zsh", shim + fill(template, "x$(echo PWNED)")) == "x$(echo PWNED)", "\(template)")
    }
    // Bare after `sh -c` or `eval`, the value is the script's one word, not its code.
    for template in ["sh -c ${title}", "eval ${title}"] {
        #expect(try !sh("/bin/zsh", fill(template, "echo PWNED")).contains("PWNED"), "\(template)")
    }
    // An ordinary single-quoted string still reads the value as text in it.
    #expect(fill("echo 'Issue: ${title}'", "x").hasSuffix(#"echo 'Issue: '"${KELP_V1}"''"#))
}

@Test func reorderingInsideAGroupDropsWhereTheBarShows() throws {
    var l = WorkspaceLayout()
    let a = l.add("session:a"), b = l.add("session:b"), c = l.add("session:c")
    let g = try #require(l.focused)
    l.move(a.id, to: g, index: 2)   // the gap before c, counted with a still in place
    #expect(l.groups[g]?.tabs == [b, a, c])
    l.move(c.id, to: g, index: 0)
    #expect(l.groups[g]?.tabs == [c, b, a])
    l.move(c.id, to: g)   // no index: the end
    #expect(l.groups[g]?.tabs == [b, a, c])
}

@Test func tilingGivesEachPickedTabAPaneAndTheRestOneMore() throws {
    var l = WorkspaceLayout()
    let a = l.add("session:a"), f = l.add("file:///x"), b = l.add("session:b")
    l.tile([a.id, b.id])
    let ga = try #require(l.group(of: a.id)), gb = try #require(l.group(of: b.id)), gf = try #require(l.group(of: f.id))
    #expect(l.root == .split(vertical: true, children: [.pane(ga), .pane(gb), .pane(gf)]))
    #expect(l.focused == gb)   // b was selected
    #expect(l.groups.count == 3)
    let tiled = l
    l.tile([a.id, b.id])
    #expect(l == tiled)   // the same panes: their views and dividers stay
    l.tile([])
    #expect(l.root == .pane(gb) && l.groups[gb]?.tabs == [a, b, f] && l.groups[gb]?.selected == b.id)
    l.tile([a.id, b.id])
    // Four panes make a 2×2 grid, five a row of three over a row of two.
    let files = try #require(l.group(of: f.id))
    let c = l.add("session:c", to: files), d = l.add("session:d", to: files)
    l.tile([a.id, b.id, c.id, d.id])
    guard case .split(false, let rows)? = l.root else {
        Issue.record("not in rows")
        return
    }
    #expect(rows.map(\.sessions.count) == [3, 2])
    l.remove(f.id)
    l.tile([a.id, b.id, c.id, d.id])
    guard case .split(false, let grid)? = l.root else {
        Issue.record("not in rows")
        return
    }
    #expect(grid.map(\.sessions.count) == [2, 2])
}

/// Back and Forward walk the workspaces as shown, skip closed ones and the one on screen, and a new visit after going
/// back drops what was ahead (a browser's history).
@Test func backAndForwardWalkTheWorkspacesShown() throws {
    var h = WorkspaceHistory()
    for id in ["a", "b", "c", "d"] { h.visit(id) }
    let open: Set = ["a", "b", "d"]   // c was closed
    let exists = { (place: WorkspaceHistory.Place) in open.contains(place.workspace) }
    let back = try #require(h.target(-1, current: .init("d"), exists: exists))
    #expect(h.visits[back] == "b")
    #expect(h.go(to: back).workspace == "b")
    #expect(h.visits[try #require(h.target(1, current: .init("b"), exists: exists))] == "d")
    #expect(h.target(-1, current: .init("b"), exists: exists).map { h.visits[$0] } == "a")
    h.visit("e")
    #expect(h.visits == ["a", "b", "e"])
    #expect(h.target(1, current: .init("e"), exists: { _ in true }) == nil)
    for i in 0..<60 { h.visit("w\(i)") }
    #expect(h.visits.count == 50 && h.visits.last == "w59")
}

/// Back also steps between the tabs chosen in a workspace: from a file ⌘-clicked in an agent's output back to the agent.
/// A tab closed since is skipped, and a workspace noted without a tab is where you are, whatever tab is in front. Each
/// place is "workspace tab".
@Test(arguments: [
    (["w agent", "w file"], "w file", "w agent"),
    (["w agent", "x main", "w file"], "w file", "x main"),
    (["w agent", "w gone", "w file"], "w file", "w agent"),
    (["w", "w file"], "w file", nil)
])
func backStepsBetweenTabsToo(noted: [String], current: String, back: String?) {
    func place(_ text: String) -> WorkspaceHistory.Place {
        let words = text.split(separator: " ").map(String.init)
        return .init(words[0], tab: words.count > 1 ? words[1] : nil)
    }
    var h = WorkspaceHistory()
    for p in noted.map(place) { h.visit(p.workspace, tab: p.tab) }
    #expect(h.target(-1, current: place(current)) { $0.tab != "gone" }.map { h.places[$0] } == back.map(place))
}

/// Selecting the tab Back went to notes nothing new, so Forward still goes where you came from.
@Test func theTabBackSelectsKeepsForward() throws {
    var h = WorkspaceHistory()
    h.visit("w", tab: "agent")
    h.visit("w", tab: "file")
    let back = try #require(h.target(-1, current: .init("w", tab: "file")) { _ in true })
    #expect(h.go(to: back) == .init("w", tab: "agent"))
    h.visit("w", tab: "agent")
    #expect(
        h.target(1, current: .init("w", tab: "agent")) { _ in true }.map { h.places[$0] } == .init("w", tab: "file"))
}

/// A new chat stays where you are: only from another project does it go to that project's own screen.
@Test func aNewChatStaysOnTheScreenYoureOn() {
    let a = Repo(name: "a", path: "/a"), b = Repo(name: "b", path: "/b"), t = Date(timeIntervalSince1970: 0)
    let own = Worktree(repoId: a.id, branch: "main", path: "/a", createdAt: t)
    let group = Worktree(repoId: a.id, branch: "main", path: "/a", createdAt: t + 1)
    let other = Worktree(repoId: b.id, branch: "main", path: "/b", createdAt: t)
    let rows = [own, group, other]
    #expect(newChatScreen(in: a, current: group, rows: rows) == group)
    #expect(newChatScreen(in: a, current: own, rows: rows) == own)
    #expect(newChatScreen(in: a, current: other, rows: rows) == own)
    #expect(newChatScreen(in: a, current: nil, rows: rows) == own)
    let branch = Worktree(repoId: a.id, branch: "feat", path: "/wt", createdAt: t)
    #expect(newChatScreen(in: a, current: nil, rows: [branch]) == branch)   // no workspace: still somewhere
    let shelved = Worktree(repoId: a.id, branch: "old", path: "/old", archived: true, createdAt: t)
    #expect(newChatScreen(in: a, current: nil, rows: [shelved, branch]) == branch)   // never an archived one
}

/// Closing several workspaces: a project whose every open workspace was picked keeps its oldest; workspaces (in the project's
/// folder) are removed, workspaces on a branch of their own archived; a project with others open loses only the picked.
@Test func closingSeveralWorkspacesKeepsOnePerProject() {
    let a = Repo(name: "a", path: "/a"), b = Repo(name: "b", path: "/b")
    let t = Date(timeIntervalSince1970: 0)
    let a1 = Worktree(repoId: a.id, branch: "main", path: "/a", createdAt: t)
    let a2 = Worktree(repoId: a.id, branch: "main", path: "/a", createdAt: t + 1)
    let a3 = Worktree(repoId: a.id, branch: "feat", path: "/wt/a3", createdAt: t + 2)
    let b1 = Worktree(repoId: b.id, branch: "main", path: "/b", createdAt: t),
        b2 = Worktree(repoId: b.id, branch: "x", path: "/wt/b2", createdAt: t + 1)
    let plan = WorkspaceClosing(picked: [a3, a2, a1, b2], open: [a1, a2, a3, b1, b2], repos: [a, b])
    #expect(plan.remove == [a2.id])   // a workspace
    #expect(plan.archive == [a3.id, b2.id])   // their own branches
    #expect(plan.keptSome)   // a1, the oldest of a, stays
    let one = WorkspaceClosing(picked: [b2], open: [a1, b1, b2], repos: [a, b])
    #expect(one.ids == [b2.id] && !one.keptSome)
    #expect(WorkspaceClosing(picked: [b1], open: [b1], repos: [b]).ids.isEmpty)   // a project's last workspace stays
    #expect(WorkspaceClosing.afterLastTab(of: a2, rows: [a1, a2, a3], repos: [a, b]) == a3)   // a group goes: the row under it
    #expect(WorkspaceClosing.afterLastTab(of: a2, rows: [a1, a2], repos: [a, b]) == a1)   // the last one: the row over it
    #expect(WorkspaceClosing.afterLastTab(of: a3, rows: [a1, a2, a3], repos: [a, b]) == a2)   // on a branch too: whether it may is the app's to ask
    #expect(WorkspaceClosing.afterLastTab(of: a1, rows: [a1, a2], repos: [a, b]) == nil)   // and so does a project's own screen
}

@Test func replacePutsTheNewURIInTheOldTabsPlace() {
    var l = WorkspaceLayout()
    let a = l.add("session:a"), b = l.add("file:///x")
    #expect(l.replace("session:a", with: "session:b")?.id == a.id)
    #expect(l.focusedGroup?.tabs.map(\.uri) == ["session:b", "file:///x"] && l.focusedGroup?.tabs.last == b)
    #expect(l.replace("session:gone", with: "session:c") == nil)
    // The new one already got a tab of its own (its event came first): one tab, in the old one's place.
    l.add("session:d", select: false)
    #expect(l.replace("session:b", with: "session:d")?.id == a.id)
    #expect(l.allTabs.map(\.uri) == ["session:d", "file:///x"])
}

/// A child stands on its parent's row; on another screen it keeps a row of its own.
@Test func childrenLiveOnTheirParentsRow() {
    let r = Repo(id: "r", name: "a", path: "/a")
    let w = Worktree(id: "w", repoId: "r", branch: "main", path: "/a"),
        other = Worktree(id: "o", repoId: "r", branch: "b", path: "/b")
    let parent = Session(
        id: "p", worktreeId: "w", cwd: "/a", command: "x", agent: "claude", status: .working, title: "Graph")
    var kid = Session(
        id: "k", worktreeId: "w", cwd: "/a", command: "x", agent: "codex", status: .waiting, title: "reviewer")
    var away = Session(id: "f", worktreeId: "o", cwd: "/b", command: "x", agent: "codex", status: .done, title: "far")
    kid.parent = "p"
    away.parent = "p"
    func agents(_ t: SidebarTree) -> [String] {
        func walk(_ i: SidebarItem) -> [String] {
            (({ if case .agent(let a) = i.kind { [a] } else { [] } })()) + i.children.flatMap(walk)
        }
        return t.build().flatMap(walk)
    }
    #expect(agents(SidebarTree(projects: [r], workspaces: [w, other], sessions: [parent, kid, away])) == ["p", "f"])
}

/// A tab added without selecting waits behind what's shown, and the focus stays; in an empty pane it's what there is to show.
@Test func aTabAddedBehindMovesNothing() {
    var l = WorkspaceLayout()
    let a = l.add("session:a")
    let g = l.newGroup(beside: l.group(of: a.id), vertical: true)
    let b = l.add("session:b", to: g, select: false)
    #expect(l.groups[g]?.selected == b.id)
    let f = l.focused
    let c = l.add("session:c", to: g, select: false)
    #expect(l.groups[g]?.selected == b.id && l.focused == f && l.group(of: c.id) == g)
}

/// A template keeps the panes, what they show and what ran in them as what runs again, each in its own tab (two
/// Claudes stay two); a moment's tab goes, and so does a pane it leaves empty. Used, each run's session takes its tab,
/// and the group's own addresses (its database's and changes' tabs, its files) are the new group's.
@Test func aTemplateKeepsThePanesAndStartsWhatRanInThem() throws {
    var l = WorkspaceLayout()
    let a = l.add("session:a"), b = l.add("session:b"), page = l.add("http://localhost:3000/docs?x=1")
    let g = try #require(l.focused)
    l.split(page.id, from: g, vertical: true, before: false)
    let right = try #require(l.focused)
    _ = l.add("db:old/app_dev?table=users", to: right)
    _ = l.add(TabURI.file("/w/old dir/src/app.tsx", line: 3), to: right)
    _ = l.add("diff:old?file=a.swift", to: right)
    _ = l.add("agentweb:http://localhost:3000", to: right)
    let untitled = l.add("untitled:1", to: right)
    l.split(untitled.id, from: right, vertical: false, before: false)
    let from = LayoutTemplate.Place(workspace: "old", folder: "/w/old dir")
    let t = LayoutTemplate(name: "Frontend", from: l, in: from, ownWindow: true, ports: ["session:a": 3000]) {
        ["session:a": "agent:claude", "session:b": "agent:claude"][$0]
    }
    #expect(t.layout.root?.sessions.count == 2 && t.runs.map(\.id) == [a.id, b.id])
    let used = t.filled([a.id: "session:x"], in: .init(workspace: "new", folder: "/w/new"))
    #expect(
        used.allTabs.map(\.uri) == [
            "session:x", LayoutTemplate.waiting(page), "db:new/app_dev?table=users",
            TabURI.file("/w/new/src/app.tsx", line: 3),
            "diff:new?file=a.swift"
        ])
    // The page a run served is that run's page: it waits, blank, for the new run's port; with no run, it's left out.
    #expect(t.pages.map(\.run) == [a.id] && t.pages.first?.path == "/docs?x=1")
    #expect(!t.filled([:], in: from).allTabs.contains { $0.id == page.id })
}

/// A project's template as its .kelp.yaml writes it: panes side by side and one under another, each tab an agent, a
/// command by name, that command's page, the group's changes or a file in its folder.
@Test func aTemplateIsReadFromOneLine() throws {
    let t = LayoutTemplate(
        name: "Frontend", spec: "claude, src/my app.tsx | page / run, changes", agents: ["claude"],
        commands: ["run"])
    guard case .split(true, let columns)? = t.layout.root, case .split(false, let right) = columns[1] else {
        Issue.record("\(String(describing: t.layout.root))")
        return
    }
    #expect(columns.count == 2 && right.count == 2 && t.layout.focused == columns[0].sessions.first)
    let run = try #require(t.runs.last)
    #expect(t.runs.map(\.uri) == ["agent:claude", "terminal:?script=run&title=run"])
    #expect(t.layout.manual == true)   // as written: not tiled again
    #expect(t.pages.map(\.run) == [run.id])
    let used = t.filled([run.id: "session:r"], in: .init(workspace: "g", folder: "/w/g"))
    #expect(
        used.allTabs.map(\.uri) == [
            TabURI.file("/w/g/src/my app.tsx"), LayoutTemplate.waiting(t.pages[0].tab), "session:r", "diff:g"
        ])
    // A page with no command to serve it isn't a tab.
    #expect(
        LayoutTemplate(name: "x", spec: "page | shell", agents: [], commands: []).layout.allTabs.map(\.uri) == [
            "terminal:"
        ])
}

/// A shortcut reads only as modifiers and then one key: a misspelt modifier, two keys or no key doesn't, so settings.json
/// can name it instead of taking it for another key.
@Test(arguments: [
    ("cmd+shift+k", true), ("Command+Alt+S", true), ("ctrl+up", true), ("cmd+plus", true), ("k", true),
    ("cmd+sihft+k", false), ("cmd+kk", false), ("cmd+shift", false), ("cmd+", false), ("cmd+f5", false)
])
func aShortcutReadsOnlyAsModifiersAndOneKey(spec: String, readable: Bool) {
    #expect(KeySpec.readable(spec) == readable)
}

/// The pane on a pane's right: the first of what follows it side by side, at any depth; none past the right edge or in
/// a stack.
@Test(
    arguments: [
        (LayoutNode.pane("a"), "a", nil),
        (.split(vertical: true, children: [.pane("a"), .pane("b")]), "a", "b"),
        (.split(vertical: true, children: [.pane("a"), .pane("b")]), "b", nil),
        (.split(vertical: false, children: [.pane("a"), .pane("b")]), "a", nil),
        (
            .split(vertical: true, children: [.split(vertical: false, children: [.pane("a"), .pane("b")]), .pane("c")]),
            "b", "c"
        ),
        (
            .split(vertical: true, children: [.pane("a"), .split(vertical: false, children: [.pane("b"), .pane("c")])]),
            "a", "b"
        ),
        (
            .split(vertical: true, children: [.pane("a"), .split(vertical: true, children: [.pane("b"), .pane("c")])]),
            "b", "c"
        )
    ] as [(LayoutNode, String, String?)])
func thePaneOnTheRight(layout: LayoutNode, of pane: String, right: String?) {
    #expect(layout.pane(rightOf: pane) == right)
}

/// A page an agent works in stands in no pane: arranging the panes leaves it alone, it is kept with the layout, and a
/// restarted chat keeps it.
@Test func aSmallPageStandsInNoPane() throws {
    var layout = WorkspaceLayout()
    let chats = ["a", "b"].map { layout.add(TabURI.session($0)) }
    let page = layout.addSmall("about:blank#1", by: "a")
    #expect(layout.paneTabs == chats && layout.allTabs == chats + [page] && layout.group(of: page.id) == nil)
    layout.tile(chats.map(\.id))
    let tiled = layout
    layout.fold(from: tiled)
    layout.unfold()
    #expect(layout.paneTabs == chats && layout.smallPages(of: "a") == [page] && layout.smallPages(of: "b").isEmpty)

    layout.follow(page.id, to: "about:blank#2")
    layout.replace(TabURI.session("a"), with: TabURI.session("c"))
    let back = try JSONDecoder().decode(WorkspaceLayout.self, from: JSONEncoder().encode(layout))
    #expect(back.smallPages(of: "c").map(\.uri) == ["about:blank#2"])

    layout.split(page.id, from: try #require(layout.group(of: chats[1].id)), vertical: true, before: false)
    #expect(!layout.isSmall(page.id) && layout.group(of: page.id) != nil && layout.small == nil)
}

/// Files lie over a chat only while it has company, and still do when the chats come one by one, as at a launch.
@Test func filesLieOverAChatWithCompany() throws {
    var layout = WorkspaceLayout()
    let one = layout.add(TabURI.session("a")).id, two = layout.add(TabURI.session("b")).id
    let file = layout.add(TabURI.file("/p/c")).id
    layout.over = two
    func panes() -> Set<Set<String>> { Set(layout.groups.values.map { Set($0.tabs.map(\.id)) }) }
    for (awake, expected) in [
        ([one, two], [[one], [two, file]]), ([two], [[two], [one, file]]), ([], [[one, two, file]]),
        ([one], [[one], [two, file]]), ([one, two], [[one], [two, file]])
    ] as [([String], Set<Set<String>>)] {
        layout.tile(awake)
        #expect(panes() == expected && layout.over == two)
    }
    layout.remove(two)
    layout.tile([one])
    #expect(panes() == [[one], [file]] && layout.over == nil)
}
