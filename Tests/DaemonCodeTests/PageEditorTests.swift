import Core
import CryptoKit
import Foundation
import TestSupport
import Testing
import os

@testable import Daemon
@testable import DaemonTestKit

/// The editor of pages from claude.ai, from its download to a comment, with a stand-in for the editor that speaks its
/// protocol (Python, run as Node would run the real one) and a download from a file.
@Suite struct PageEditorTests {
    /// Answers as the editor does, says once a page is greeted that it was saved and commented, and notes its
    /// environment, what it was asked and what it was answered. A test can put another comment in `comment.json`. Told to
    /// stop its server, it ends the process a test named as one.
    static let standIn = """
        import json, os, signal, sys, time
        home = os.environ["OPEN_ARTIFACTS_HOME"]
        if sys.argv[1:] == ["daemon", "stop"]:
            pid = int(open(home + "/server").read())
            os.kill(pid, signal.SIGTERM)
            print(json.dumps({"stopped": pid}, indent=2))
            sys.exit()
        os.makedirs(home, exist_ok=True)
        def say(m): print(json.dumps(dict(m, jsonrpc="2.0")), flush=True)
        json.dump(dict(os.environ, pid=os.getpid(), args=sys.argv[1:]), open(home + "/started.json", "w"))
        name = ""
        heard = open(home + "/heard", "a")
        session = None
        for line in sys.stdin:
            m = json.loads(line)
            if "method" not in m:
                heard.write("answer " + json.dumps(m) + "\\n"); heard.flush()
                continue
            p = m.get("params") or {}
            heard.write(m["method"] + " " + json.dumps(p) + "\\n"); heard.flush()
            answer = {}
            if m["method"] == "hello": name = p["caps"]["agentName"]
            if m["method"] == "session.attach":
                session = p["session"]
                if p["title"] == "Slow": time.sleep(0.5)
            if m["method"] == "tools.call":
                answer = {"url": "open-artifacts://artifact/art_1"}
            if (p.get("arguments") or {}).get("action") == "read":
                answer = {"threads": [{"id": "kept", "n": 1}, {"id": "sent", "n": 2, "agent": {"status": "delivered"}},
                    {"id": "answered", "n": 3, "agent": {"status": "replied"}}]}
            if m["method"] == "view.open": answer = {"view": "v1 " + name, "embed_url": "http://127.0.0.1:1/a/art_1?oa_view=t"}
            say({"id": m["id"], "result": answer})
            if m["method"] == "shell.command":
                say({"id": "d1", "method": "shell.event", "params":
                    {"view": "v1 " + name, "event": {"openArtifacts": "saved", "state": "saving"}}})
                say({"id": "d2", "method": "shell.event", "params":
                    {"view": "v1 " + name, "event": {"openArtifacts": "saved", "state": "saved"}}})
                source = {"from": {"kind": "owner"}, "threads": [], "requests":
                    [{"label": "Comment: The title", "text": "Make it blue (and more)", "userText": "Make it blue"}]}
                if os.path.exists(home + "/comment.json"): source = json.load(open(home + "/comment.json"))
                say({"id": "d3", "method": "wake.deliver", "params":
                    {"session": session, "text": "use its own tools", "source": source}})
        """
    static let python = "/usr/bin/python3"

    /// The stand-in packed as npm packs one, to be downloaded from this Mac.
    static func packed(sum: String? = nil) async throws -> PageEditorTool.Piece {
        let folder = tmp(), script = folder.appendingPathComponent("package/scripts/open-artifacts.mjs")
        try FileManager.default.createDirectory(
            at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(standIn.utf8).write(to: script)
        let archive = folder.appendingPathComponent("editor.tgz")
        let made = try await Subprocess.run(
            ["/usr/bin/tar", "-czf", archive.path, "-C", folder.path, "package"], cwd: "/", env: [:], timeLimit: 60)
        #expect(made.status == 0)
        let bytes = try Data(contentsOf: archive)
        return .init(
            name: "open-artifacts-9.9.9", file: "scripts/open-artifacts.mjs", address: archive.absoluteString,
            sha512: sum ?? Data(SHA512.hash(data: bytes)).base64EncodedString(), bytes: bytes.count)
    }

    /// What clients heard.
    final class Heard: Sendable {
        let events = OSAllocatedUnfairLock<[any RPCEvent]>(initialState: [])
        func tell(_ event: any RPCEvent) { events.withLock { $0.append(event) } }
        func kinds(_ folder: String) -> [PageEditorEvent.Kind] {
            events.withLock { $0.compactMap { $0 as? PageEditorEvent }.filter { $0.folder == folder }.map(\.kind) }
        }
    }

    static func editor(_ home: URL, _ piece: PageEditorTool.Piece, _ heard: Heard) -> PageEditor {
        var tool = PageEditorTool(home: home, package: piece)
        tool.systemNode = { python }
        return PageEditor(home: home, tool: tool, offloads: Slots(4)) { heard.tell($0) }
    }

    /// Has the stand-in in `home` tell of this as left on a page, in place of its comment. By default it's nothing.
    static func leave(_ source: String = #"{"from":{"kind":"owner"}}"#, in home: URL) throws {
        let own = home.appendingPathComponent("data/home/editor")
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        try Data(source.utf8).write(to: own.appendingPathComponent("comment.json"))
    }

    /// The artifact's folder of a page published on claude.ai, with these files beside it.
    static func page(
        _ root: URL, _ html: String, type: String, title: String = "Plan", others: [String: String] = [:]
    ) throws -> URL {
        let sent = tmp()
        var files: [String: String] = [:]
        for (name, text) in others {
            let file = sent.appendingPathComponent(name.replacingOccurrences(of: "/", with: "-"))
            try Data(text.utf8).write(to: file)
            files[name] = file.path
        }
        let main = sent.appendingPathComponent("main.html")
        try Data(html.utf8).write(to: main)
        var page = PublishedPage.file(main.path)
        if !files.isEmpty { page.others = files }
        _ = try Artifacts.addNative(
            url: "https://claude.ai/artifact/abc", title: title, type: type, root: root.path, session: nil, page: page)
        let slug = try #require(Artifacts.list(root: root.path).first?.slug)
        return Artifacts.dir(root: root.path).appendingPathComponent(slug)
    }
    static let boards = #"{"boards":{"Main.dc.html":{"x":0,"y":0},"Tab.dc.html":{"x":900,"y":0}}}"#

    @Test func theEditorIsDownloadedOnceAndAnOlderOneGoes() async throws {
        let home = tmp(), heard = Heard(), piece = try await Self.packed()
        let editor = Self.editor(home, piece, heard)
        #expect(try await PageEditorCheck().handle(editor) == .init(ready: false, bytes: piece.bytes))
        for left in ["open-artifacts-1.0.0", "new-cut-short", "data/pages"] {
            try FileManager.default.createDirectory(
                at: home.appendingPathComponent(left), withIntermediateDirectories: true)
        }
        async let first = PageEditorGet().handle(editor)
        async let second = PageEditorGet().handle(editor)
        _ = try await (first, second)
        #expect(try await PageEditorCheck().handle(editor) == .init(ready: true, bytes: 0))
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.path).sorted() == ["data", piece.name])
        #expect(FileManager.default.fileExists(atPath: home.appendingPathComponent("data/pages").path))
    }

    /// The editor goes once its server has saved and ended. What the user changed and didn't send is there again when
    /// the editor is.
    @Test func theEditorIsRemovedAndTheUsersChangesStay() async throws {
        let home = tmp(), heard = Heard(), piece = try await Self.packed()
        let editor = Self.editor(home, piece, heard)
        try await editor.get()
        try Self.leave(in: home)
        let folder = try Self.page(tmp(), "<p>one</p>", type: "design", others: ["canvas.json": Self.boards]).path
        let request = PageEditorOpen(folder: folder, agent: "Codex", dark: true)
        _ = try await editor.open(request)
        let pages = home.appendingPathComponent("data/pages"), own = home.appendingPathComponent("data/home/editor")
        let file = try #require(PageChanges.files(in: pages).first { $0.hasSuffix("page/project/Main.dc.html") })
        // A server that takes a moment to save, and notes whether the editor's files were still there.
        let server = Process(), saved = own.appendingPathComponent("saved"), up = Pipe()
        server.executableURL = URL(fileURLWithPath: Self.python)
        server.arguments = [
            "-c",
            """
            import os, signal, sys, time
            def save(*_):
                time.sleep(0.5)
                open(sys.argv[1], "w").write("mine")
                open(sys.argv[2], "w").write(str(os.path.exists(sys.argv[3])))
                sys.exit()
            signal.signal(signal.SIGTERM, save)
            print("up", flush=True)
            while True: signal.pause()
            """, pages.appendingPathComponent(file).path, saved.path,
            home.appendingPathComponent(piece.name).path
        ]
        server.standardOutput = up
        try server.run()
        _ = up.fileHandleForReading.availableData
        try Data("\(server.processIdentifier)".utf8).write(to: own.appendingPathComponent("server"))

        _ = try await PageEditorRemove().handle(editor)
        #expect(try String(contentsOf: saved, encoding: .utf8) == "True")
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.path) == ["data"])
        #expect(try await PageEditorCheck().handle(editor) == .init(ready: false, bytes: piece.bytes))
        #expect(!heard.kinds(folder).contains(.ended))   // Kelp ended it

        try await editor.get()
        let again = try await editor.open(request).news
        #expect(again.changes.count == 1 && again.message.hasSuffix("to:\nmine"))
        editor.stop()
    }

    @Test func aDownloadThatIsntTheFileNamedIsRemoved() async throws {
        let home = tmp(), editor = Self.editor(home, try await Self.packed(sum: "c29tZXRoaW5nIGVsc2U="), Heard())
        await #expect(throws: RPCError.self) { try await editor.get() }
        #expect(try await !editor.check().ready)
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.path) == [])
    }

    @Test(arguments: [
        ("v24.24.0\n", true), ("v22.18.0", true), ("v22.17.9", false), ("v20.19.0", false), ("v100.0.0", true),
        ("", false), ("not node", false)
    ])
    func onlyANewEnoughNodeRunsIt(version: String, runs: Bool) {
        #expect(PageEditorTool.isNewEnough(version) == runs)
    }

    @Test func aCommentReachesKelpAndTheEditorGoesWithTheLastPage() async throws {
        let home = tmp(), heard = Heard(), editor = Self.editor(home, try await Self.packed(), heard)
        try await editor.get()
        let folder = try Self.page(tmp(), "<p>one</p>", type: "page")
        let open = try await editor.open(.init(folder: folder.path, agent: "Claude Code", dark: true))
        #expect(open.view == "v1 Claude Code" && open.address.hasSuffix("?oa_view=t") && open.news.isEmpty)
        try await waitFor { heard.kinds(folder.path) == [.waits, .comment] }
        let comment = heard.events.withLock { $0.compactMap { ($0 as? PageEditorEvent)?.text } }
        #expect(comment.count == 1 && comment.first?.contains("1. On “The title”: Make it blue\n") == true)

        _ = try await PageEditorAnswer(folder: folder.path, text: "It is blue now.").handle(editor)
        _ = try await PageEditorLook(view: open.view, dark: false).handle(editor)
        let own = home.appendingPathComponent("data/home")
        let asked = try String(contentsOf: own.appendingPathComponent("editor/heard"), encoding: .utf8)
        // Only the comment that waits for the chat's agent is answered.
        let answers = asked.split(separator: "\n").filter { $0.contains(#""action": "reply""#) }
        #expect(
            answers.count == 1 && answers[0].contains(#""thread_id": "sent""#), "\(answers)")
        #expect(answers.first?.contains(#""text": "It is blue now.""#) == true)
        #expect(asked.contains(#""agentName": "Claude Code""#) && asked.contains(#""scheme": "light""#))
        let started = try JSONDecoder().decode(
            JSONValue.self, from: Data(contentsOf: own.appendingPathComponent("editor/started.json")))
        #expect(started["HOME"]?.string == own.path)
        #expect(started["OPEN_ARTIFACTS_STATISTICS"]?.string == "off")
        #expect(started["args"]?.array?.prefix(3) == ["harness", "--stdio", "--harness"])
        // Its server would copy the whole editor to this place if it weren't there.
        let link = own.appendingPathComponent("editor/runtime/9.9.9")
        #expect(FileManager.default.fileExists(atPath: link.path + "/scripts/open-artifacts.mjs"))
        #expect(try link.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true)
        let pid = pid_t(try #require(started["pid"]?.int))
        _ = try await PageEditorClose(view: open.view).handle(editor)
        try await waitFor { kill(pid, 0) != 0 || Subprocess.isZombie(pid) }
        #expect(!heard.kinds(folder.path).contains(.ended))   // Kelp ended it
    }

    /// The editor calls an agent what its connection says, so the pages of two agents have one each.
    @Test func eachAgentIsCalledByItsName() async throws {
        let home = tmp(), heard = Heard(), editor = Self.editor(home, try await Self.packed(), heard)
        try await editor.get()
        let note = home.appendingPathComponent("data/home/editor/started.json")
        func open(_ agent: String) async throws -> (view: String, folder: String, pid: pid_t) {
            let folder = try Self.page(tmp(), "<p>one</p>", type: "page").path
            let view = try await editor.open(.init(folder: folder, agent: agent, dark: false)).view
            let started = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: note))
            return (view, folder, pid_t(try #require(started["pid"]?.int)))
        }
        let one = try await open("Claude Code"), two = try await open("the Agent")
        #expect(one.view == "v1 Claude Code" && two.view == "v1 the Agent" && one.pid != two.pid)
        _ = try await PageEditorClose(view: one.view).handle(editor)
        try await waitFor { kill(one.pid, 0) != 0 || Subprocess.isZombie(one.pid) }
        try await editor.look(two.view, dark: true)   // the other agent's page goes on
        #expect(!heard.kinds(two.folder).contains(.ended))
        editor.stop()
    }

    /// The editor stays for a page that is still opening when the last open one closes.
    @Test func aPageOpensWhileTheLastOneCloses() async throws {
        let home = tmp(), editor = Self.editor(home, try await Self.packed(), Heard())
        try await editor.get()
        let first = try Self.page(tmp(), "<p>one</p>", type: "page").path
        let slow = try Self.page(tmp(), "<p>two</p>", type: "page", title: "Slow").path
        let open = try await editor.open(.init(folder: first, agent: "Codex", dark: true))
        async let second = editor.open(.init(folder: slow, agent: "Codex", dark: true))
        try await waitFor {
            try String(contentsOfFile: home.path + "/data/home/editor/heard", encoding: .utf8).contains("Slow")
        }
        editor.close(open.view)
        #expect(try await second.view == "v1 Codex")
        editor.stop()
    }

    @Test func aPageHearsThatTheEditorStoppedAndOpensAgain() async throws {
        let home = tmp(), heard = Heard(), editor = Self.editor(home, try await Self.packed(), heard)
        try await editor.get()
        let folder = try Self.page(tmp(), "<p>one</p>", type: "page")
        let request = PageEditorOpen(folder: folder.path, agent: "Codex", dark: false)
        _ = try await editor.open(request)
        let note = home.appendingPathComponent("data/home/editor/started.json")
        let started = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: note))
        kill(pid_t(try #require(started["pid"]?.int)), SIGKILL)
        try await waitFor { heard.kinds(folder.path).contains(.ended) }
        #expect(try await editor.open(request).view == "v1 Codex")
        editor.stop()
    }

    /// The user's changes outlive every version an agent publishes, until they are sent.
    @Test func unsentChangesAreNeverWrittenOver() throws {
        let root = tmp(), data = tmp()
        let others = ["canvas.json": Self.boards, "Tab.dc.html": "<p>tab</p>"]
        let folder = try Self.page(root, "<p>one</p>", type: "design", others: others)
        let copy = PageEditorCopy(source: folder, root: root.path, data: data)
        let main = copy.page.appendingPathComponent("project/Main.dc.html")
        func text() throws -> String { try String(contentsOf: main, encoding: .utf8) }
        #expect(try !copy.prepare())
        #expect(try copy.changes() == [])

        _ = try Self.page(root, "<p>two</p>", type: "design", others: others)
        #expect(try !copy.prepare())   // nothing unsent: the newer version is taken at once
        #expect(try text() == "<p>two</p>")

        try Data("<p>mine</p>".utf8).write(to: main)
        _ = try Self.page(root, "<p>three</p>", type: "design", others: others)
        #expect(try copy.prepare())   // a newer version waits
        #expect(try text() == "<p>mine</p>")
        let mine = try copy.changes()
        #expect(
            mine == [.init(file: "project/Main.dc.html", part: "line 1", words: "from:\n<p>two</p>\nto:\n<p>mine</p>")])

        try copy.showNewer()
        #expect(try text() == "<p>three</p>")
        #expect(try !copy.prepare())
        #expect(try copy.changes() == mine)   // put aside, still to be sent
        try copy.sent()
        #expect(try copy.changes() == [])
    }

    /// The tab counts the changes, shows the newer version when asked to, and has the message for the agent.
    @Test func unsentChangesAreToldToTheirAgent() async throws {
        let home = tmp(), root = tmp(), editor = Self.editor(home, try await Self.packed(), Heard())
        try await editor.get()
        let others = ["canvas.json": Self.boards]
        try Self.leave(in: home)
        let folder = try Self.page(root, "<p>one</p>", type: "design", others: others).path
        #expect(try await PageEditorOpen(folder: folder, agent: "Codex", dark: true).handle(editor).news.isEmpty)
        let pages = home.appendingPathComponent("data/pages")
        let file = try #require(PageChanges.files(in: pages).first { $0.hasSuffix("page/project/Main.dc.html") })
        try Data("<p>mine</p>".utf8).write(to: pages.appendingPathComponent(file))
        let mine = try await PageEditorChanges(folder: folder).handle(editor)
        #expect(mine.changes.count == 1 && !mine.newer)
        #expect(mine.message.contains("“Plan” (https://claude.ai/artifact/abc)"))
        #expect(mine.message.hasSuffix("1. project/Main.dc.html, line 1: from:\n<p>one</p>\nto:\n<p>mine</p>"))
        #expect(!mine.message.contains("newer version"))

        _ = try Self.page(root, "<p>two</p>", type: "design", others: others)
        let older = try await PageEditorChanges(folder: folder).handle(editor)
        #expect(older.changes.count == 1 && older.newer && older.message.contains("newer version"))
        _ = try await PageEditorShowNewer(folder: folder).handle(editor)
        let aside = try await PageEditorChanges(folder: folder).handle(editor)
        #expect(aside.changes.count == 1 && !aside.newer && aside.message.contains("newer version"))
        // Changed after the user read the changes: the agent wasn't told of that, so nothing counts as sent.
        try Data("<p>two, mine</p>".utf8).write(to: pages.appendingPathComponent(file))
        _ = try await PageEditorSent(folder: folder, changes: aside.changes).handle(editor)
        let all = try await PageEditorChanges(folder: folder).handle(editor)
        #expect(all.changes.count == 2)
        _ = try await PageEditorSent(folder: folder, changes: all.changes).handle(editor)
        #expect(try await PageEditorChanges(folder: folder).handle(editor).isEmpty)
        editor.stop()
    }

    /// What was sent stays on screen until the agent has published it.
    @Test func whatWasSentStaysUntilTheNextVersion() throws {
        let root = tmp(), others = ["canvas.json": Self.boards]
        let folder = try Self.page(root, "<p>one</p>", type: "design", others: others)
        let copy = PageEditorCopy(source: folder, root: root.path, data: tmp())
        let main = copy.page.appendingPathComponent("project/Main.dc.html")
        _ = try copy.prepare()
        try Data("<p>mine</p>".utf8).write(to: main)
        try copy.sent()
        #expect(try !copy.prepare() && copy.changes() == [])
        #expect(try String(contentsOf: main, encoding: .utf8) == "<p>mine</p>")
        _ = try Self.page(root, "<p>mine, merged</p>", type: "design", others: others)
        #expect(try !copy.prepare())
        #expect(try String(contentsOf: main, encoding: .utf8) == "<p>mine, merged</p>")
    }

    /// An ordinary page's copy keeps what the editor put beside it (the comments), and finds its uploads there.
    @Test func aPagesCommentsStayWithItsNextVersion() throws {
        let root = tmp(), folder = try Self.page(root, #"<img src="/_blob/a1">"#, type: "page")
        let blobs = Artifacts.blobs(root: root.path)
        try FileManager.default.createDirectory(at: blobs, withIntermediateDirectories: true)
        try Data("png".utf8).write(to: blobs.appendingPathComponent("a1"))
        let copy = PageEditorCopy(source: folder, root: root.path, data: tmp())
        #expect(try !copy.prepare())
        func read(_ name: String) throws -> String {
            try String(contentsOf: copy.page.appendingPathComponent(name), encoding: .utf8)
        }
        #expect(try read("index.html") == #"<img src="_blob/a1">"# && read("_blob/a1") == "png")
        try Data("[]".utf8).write(to: copy.page.appendingPathComponent("comments.json"))
        _ = try Self.page(root, "<p>two</p>", type: "page")
        #expect(try !copy.prepare())
        #expect(try read("index.html") == "<p>two</p>" && read("comments.json") == "[]")
        #expect(try copy.changes() == [])
    }

    @Test(arguments: [
        // Moved: the file is laid out anew, and only the numbers that changed are told.
        (
            "canvas.json", #"{"boards":{"A":{"x":0,"y":1}}}"#, "{\n  \"boards\": {\"A\": {\"y\": 1, \"x\": 6}}\n}",
            ["project/canvas.json, boards A: x 0 → 6"]
        ),
        (
            "canvas.json", #"{"boards":{"A":{"x":0,"y":1}},"zoom":1}"#,
            #"{"boards":{"A":{"x":2,"y":3},"B":{"x":5}},"zoom":1}"#,
            ["project/canvas.json, boards A: x 0 → 2, y 1 → 3", #"project/canvas.json, boards B: nothing → {"x":5}"#]
        ),
        (
            "A.dc.html", "a\nb\nc\nd\n", "a\nB\nc\nd\ne\n",
            [
                "project/A.dc.html, line 2: from:\nb\nto:\nB", "project/A.dc.html, line 5: from:\n\nto:\ne"
            ]
        ),
        (
            "A.dc.html", #"<img src="_blob/a1">"#, #"<img src="_blob/a1" alt="">"#,
            ["project/A.dc.html, line 1: from:\n<img src=\"/_blob/a1\">\nto:\n<img src=\"/_blob/a1\" alt=\"\">"]
        ),
        ("A.dc.html", "same", "same", [])
    ])
    func anAgentIsToldWhatChanged(file: String, old: String, new: String, told: [String]) throws {
        let (before, after) = (tmp(), tmp())
        try Data(old.utf8).write(to: before.appendingPathComponent(file))
        try Data(new.utf8).write(to: after.appendingPathComponent(file))
        #expect(try PageChanges.between(before, after).map(\.line) == told)
    }

    @Test func aCommentIsToldByItsPlaceItsWordsAndItsPicture() throws {
        let record = ArtifactRecord(
            type: "page", title: "Plan", created: Date(), url: "https://claude.ai/artifact/abc")
        func told(_ json: String) throws -> String {
            let source = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
            let thread = #"{"messages":[{"text":"Bold"},{"text":"Red"},{"author":{"kind":"agent"},"text":"Done"}]}"#
            let threads = [7: try JSONDecoder().decode(JSONValue.self, from: Data(thread.utf8))]
            return PageNews(record, comments: PageNews.comments(in: source, threads: threads).map(\.comment)).message
        }
        let both = try told(
            #"{"from":{"kind":"owner"},"threads":[{"where":"Total","text":"Wrong sum","picture":"/tmp/a.png"}],"#
                + #""requests":[{"label":"Comment: The title","text":"Shorter (read it with …)","userText":"Shorter"}]}"#
        )
        #expect(both.contains("“Plan” (https://claude.ai/artifact/abc)"))
        #expect(both.contains("1. On “Total”: Wrong sum (picture: /tmp/a.png)"))
        #expect(both.contains("2. On “The title”: Shorter\n"))
        // The editor says only which comment it is.
        let named = #"{"label":"Comment: Total","text":"A thread was sent to you. Read it","n":7}"#
        #expect(try told(#"{"from":{"kind":"owner"},"requests":[\#(named)]}"#).contains("1. On “Total”: Red\n"))
        #expect(try told(#"{"from":{"kind":"collaborator"},"threads":[{"where":"a","text":"b"}]}"#).isEmpty)
        #expect(try told(#"{"from":{"kind":"owner"},"threads":[],"requests":[]}"#).isEmpty)
    }

    /// A page that keeps data on claude.ai works only there. One that only lets the site reload it works from a copy.
    @Test(arguments: [
        ("const db = await window.claude?.use?.('db')", true), ("claude.use('sample')", true),
        ("window.claude.complete(q)", true), ("window.claude?.hot?.snapshot?.(() => g)", false),
        ("<p>Claude. Use it well</p>", false)
    ])
    func aPageWithDataOnTheSiteNeedsIt(script: String, needs: Bool) throws {
        let root = tmp(), folder = try Self.page(root, "<script>\(script)</script>", type: "page")
        let record = try #require(Artifacts.record(in: folder))
        let item = Artifacts.item(folder.lastPathComponent, record, root: root.path)
        #expect((item.needsSite == true) == needs)
    }

    /// A canvas is whole without the runtime every board loads, which claude.ai adds itself.
    @Test(arguments: [("./support.js", ArtifactCopy.full), ("../support.js", .full), ("./chart.js", .partial)])
    func theSitesOwnRuntimeIsNotMissed(script: String, copy: ArtifactCopy) throws {
        let root = tmp(), html = "<script src=\"\(script)\"></script><p>one</p>"
        let folder = try Self.page(root, html, type: "design", others: ["canvas.json": Self.boards])
        #expect(Artifacts.copyState(folder: folder, root: root.path) == copy)
    }

    /// A whole board on one line isn't sent whole for a word.
    @Test func aLongLineIsToldByThePartThatChanged() throws {
        let long = String(repeating: "x", count: 5000)
        let told = try #require(PageChanges.lines(long + "one" + long, long + "two" + long).first)
        #expect(told.words.contains("one") && told.words.contains("two") && told.words.count < 700)
    }
}
