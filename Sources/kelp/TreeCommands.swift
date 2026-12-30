import Core
import Foundation

extension Main {
    /// Runs `tree new|begin|list|show|ok|pause|resume|stop|answer|say|put|drop|ask|tell|name|draft|main|revise` and
    /// `tree approve|about`.
    static func trees(_ sub: String?, _ client: RPCClient) async throws {
        func next(_ what: String) -> String {
            guard let word = args.first, !word.hasPrefix("-") else { fail("tree \(sub ?? ""): \(what) required") }
            args.removeFirst()
            return word
        }
        func tree() async throws -> TaskTree {
            let prefix = next("id (see `kelp tree list`)"), all = try await client.call(TreeList())
            let id = unique(prefix, among: all.map(\.id), "tree") { id in all.first { $0.id == id }?.words ?? "" }
            guard let tree = all.first(where: { $0.id == id }) else { fail("no tree \(prefix)") }
            return tree
        }
        func list(_ name: String) -> [String]? {
            flag(name).map { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
        }
        func turn(_ state: TaskTree.State) async throws {
            show(try await client.call(TreeTurn(id: try await tree().id, state: state)))
        }
        switch sub {
        case "new":
            let repo = try await currentRepoID(client)
            show(try await client.call(TreeNew(repoId: repo, words: next("what you want done"))))
        case "begin":
            let repo = try await currentRepoID(client), title = next("a short name for it")
            guard let words = flag("--words") else { fail("tree begin: --words with what the user wrote") }
            print(try await client.call(TreeBegin(repoId: repo, title: title, words: words)).asText)
        case "list": show(try await client.call(TreeList(repoId: flag("--repo"))))
        case "show": print(try await tree().asText)
        case "ok":
            let id = try await tree().id
            // As `show` printed it, so the OK covers only what the user read.
            guard let seen = Int(next("the number `kelp tree show` ends with")) else { fail("tree ok: a number") }
            print(try await client.call(TreeAllow(id: id, revision: seen)).asText)
        case "pause": try await turn(.paused)
        case "resume": try await turn(.running)
        case "stop": try await turn(.stopped)
        case "answer":
            let id = try await tree().id
            guard let question = Int(next("the question's number")) else { fail("tree answer: a number first") }
            show(try await client.call(TreeAnswer(id: id, question: question, words: next("your answer"))))
        case "put":
            let id = try await tree().id
            let put = TreePut(
                id: id, task: next("a short word for the task"), title: flag("--title"), words: flag("--words"),
                done: flag("--done"), needs: list("--needs"), agent: flag("--agent"), repoId: flag("--repo"),
                lands: flag("--lands").map(landing))
            print(try await client.call(put).asText)
        case "drop":
            let id = try await tree().id
            print(try await client.call(TreeDrop(id: id, task: next("the task"))).asText)
        case "ask":
            let id = try await tree().id, choices = all("--choice"), holds = list("--holds") ?? []
            let ask = TreeAsk(id: id, text: next("the question"), choices: choices, holds: holds)
            print(try await client.call(ask).asText)
        case "tell":
            let id = try await tree().id
            _ = try await client.call(TreeTell(id: id, words: next("what the user has now")))
        case "name":
            let id = try await tree().id
            _ = try await client.call(TreeName(id: id, title: next("its name")))
        case "say":
            let id = try await tree().id
            show(try await client.call(TreeSay(id: id, words: next("what to add or change"), task: flag("--task"))))
        case "draft":
            guard let session = ProcessInfo.processInfo.environment["KELP_SESSION"] else {
                fail("tree draft: only from a chat of Kelp's")
            }
            print(try await client.call(TreeShow(session: session, draft: draft(next("what to look at")))).asText)
        case "prove":
            guard let session = ProcessInfo.processInfo.environment["KELP_SESSION"] else {
                fail("tree prove: only from a chat of Kelp's")
            }
            func file(_ name: String) -> String? {
                flag(name).map { URL(fileURLWithPath: $0).standardizedFileURL.path }
            }
            let proof = TreeProof(before: file("--before"), after: file("--after"), video: file("--video"))
            _ = try await client.call(TreeProve(session: session, proof: proof))
        case "main": try await land(testing: next("the command that tests it"), client)
        case "revise":
            let id = try await tree().id, task = next("the task")
            let words = next("what is to be different")
            print(try await client.call(TreeRevise(id: id, task: task, words: words)).asText)
        case "review":
            let id = try await tree().id
            print(try await client.call(TreeReview(id: id, task: next("the task"))))
        case "judge":
            let id = try await tree().id, task = next("the task"), commit = next("the commit you looked at")
            let word = next("right or wrong")
            guard ["right", "wrong"].contains(word) else { fail("tree judge: right or wrong") }
            let words = next(word == "right" ? "what you saw" : "what has to change")
            let judge = TreeJudge(id: id, task: task, commit: commit, right: word == "right", words: words)
            print(try await client.call(judge).asText)
        case "about": try await about(client)
        case "approve":
            let id = try await tree().id, task = next("the task")
            guard let number = Int(next("the draft's number")) else { fail("tree approve: the draft's number") }
            let approve = TreeApprove(
                id: id, task: task, draft: number, option: flag("--option"), parts: all("--part"))
            print(try await client.call(approve).asText)
        default: misuse("tree", sub)
        }
    }

    /// Prints what the manager knows about a project, once what was given with it is written there. Without a project
    /// it says what each one is.
    private static func about(_ client: RPCClient) async throws {
        if let project = flag("--repo") {
            let know = ProjectKnow(
                repoId: project, what: flag("--what"), places: some("--where"), lands: some("--lands"),
                told: flag("--told"))
            let writes = know.what != nil || know.places != nil || know.lands != nil || know.told != nil
            let page = writes ? try await client.call(know) : try await client.call(ProjectPage(repoId: project))
            return print(page.text)
        }
        for repo in try await client.call(RepoList()) {
            let notes = ProjectNotes(try await client.call(ProjectPage(repoId: repo.id)).text)
            let what = notes[.what].joined(separator: " ")
            print("\(repo.id)  \(repo.name): \(what.isEmpty ? "nothing written down yet" : what)")
        }
    }
    private static func some(_ name: String) -> [String]? {
        let given = all(name)
        return given.isEmpty ? nil : given
    }

    /// Has the work of this chat's task tested together with what the base branch got since, and pushed there. The
    /// tests run as this command's own child, so the agent sees them and is allowed no more than it was.
    private static func land(testing command: String, _ client: RPCClient) async throws {
        guard let session = ProcessInfo.processInfo.environment["KELP_SESSION"] else {
            fail("tree main: only from a chat of Kelp's")
        }
        var tested: String?
        for _ in 0..<5 {
            let now = try await client.call(TreeMain(session: session, tested: tested))
            guard let commit = now.commit else {
                fail(
                    "\(now.base) changed the same lines. Resolve \(now.conflicts.joined(separator: ", ")), commit, and "
                        + "run this again.")
            }
            if now.isIn { return print("It is in \(now.base) and pushed: \(commit.prefix(10))") }
            guard passes(command) else { fail("The tests didn't pass, so nothing went into \(now.base).") }
            tested = commit
        }
        fail("Other work got in first each time. Run this again.")
    }
    /// Runs `command` in a shell. One that fails before a pipe (`swift test | tail`) fails too.
    static func passes(_ command: String) -> Bool {
        fflush(stdout)
        return runHere(["/bin/bash", "-o", "pipefail", "-c", command]) == 0
    }

    private static func landing(_ word: String) -> TreeTask.Landing {
        guard let landing = TreeTask.Landing(rawValue: word) else {
            fail("--lands: \(TreeTask.Landing.allCases.map(\.rawValue).joined(separator: " or "))")
        }
        return landing
    }

    /// The draft that `tree draft`'s flags describe: its pictures belong to the options and then to the views, in their
    /// order. One picture alone is the draft itself.
    private static func draft(_ words: String) -> TreeDraft {
        func file(_ path: String) -> String { URL(fileURLWithPath: path).standardizedFileURL.path }
        // "At the top: people look there first" is the option and why.
        let options = all("--option").map { option in
            let parts = option.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            return TreeDraft.Option(name: parts.first ?? "", why: parts.count > 1 ? parts[1] : nil)
        }
        var views = all("--view").map { TreeDraft.Option(name: $0) }
        let pictures = all("--picture").map(file)
        if options.isEmpty, views.isEmpty, pictures.count == 1 { views = [.init(name: "")] }
        guard pictures.isEmpty || pictures.count == options.count + views.count else {
            fail("tree draft: a --picture for each --option and then for each --view, in the same order")
        }
        var shown = options + views
        for (at, picture) in pictures.enumerated() { shown[at].picture = picture }
        return TreeDraft(
            words: words, options: Array(shown.prefix(options.count)), views: Array(shown.dropFirst(options.count)),
            parts: all("--part").map { .init(name: $0, isOn: true) }
                + all("--part-off").map { .init(name: $0, isOn: false) },
            page: flag("--page").map(file))
    }
}
