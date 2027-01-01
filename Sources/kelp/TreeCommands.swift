import Core
import Foundation

extension Main {
    /// Runs `tree new|begin|list|show|ok|pause|resume|stop|answer|say|put|drop|ask|tell|name|draft|main|revise` and
    /// `tree approve|about|suggest`.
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
            do {
                let draft = try TreeFlags.draft(args, path: whole)
                print(try await client.call(TreeShow(session: session, draft: draft)).asText)
            } catch let wrong as BrowserWords.Wrong { fail(wrong.message) }
        case "prove":
            guard let session = ProcessInfo.processInfo.environment["KELP_SESSION"] else {
                fail("tree prove: only from a chat of Kelp's")
            }
            _ = try await client.call(TreeProve(session: session, proof: TreeFlags.proof(args, path: whole)))
        case "main": try await land(testing: next("the command that tests it"), client)
        case "revise":
            let id = try await tree().id, task = next("the task")
            let words = next("what is to be different")
            print(try await client.call(TreeRevise(id: id, task: task, words: words)).asText)
        case "review":
            let id = try await tree().id
            let part = flag("--part").flatMap { Int($0) }
            print(try await client.call(TreeReview(id: id, task: next("the task"), part: part)))
        case "judge":
            let id = try await tree().id, task = next("the task"), commit = next("the commit you looked at")
            let word = next("right or wrong")
            guard ["right", "wrong"].contains(word) else { fail("tree judge: right or wrong") }
            let words = next(word == "right" ? "what you saw" : "what has to change")
            let judge = TreeJudge(id: id, task: task, commit: commit, right: word == "right", words: words)
            print(try await client.call(judge).asText)
        case "suggest":
            guard let repo = flag("--repo"), let why = flag("--why") else { fail("tree suggest: --repo and --why") }
            let suggest = OverviewSuggest(
                repoId: repo, title: next("a short title"), why: why, words: flag("--words"),
                pulls: list("--pull")?.compactMap { Int($0.drop { $0 == "#" }) })
            for idea in try await client.call(suggest) { print("\(idea.title): \(idea.why)") }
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
    private static func whole(_ path: String) -> String { URL(fileURLWithPath: path).standardizedFileURL.path }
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
            if let words = now.words {
                guard now.isIn else { fail(words) }
                return print(words)
            }
            guard passes(command) else { fail("The tests didn't pass, so nothing went into \(now.base).") }
            tested = now.commit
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
}
