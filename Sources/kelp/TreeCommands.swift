import Core
import Foundation

extension Main {
    /// Runs `tree new|begin|list|show|ok|pause|resume|stop|answer|say|put|drop|ask|tell|name`.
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
                done: flag("--done"), needs: list("--needs"), agent: flag("--agent"), repoId: flag("--repo"))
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
            show(try await client.call(TreeSay(id: id, words: next("what to add or change"))))
        default: misuse("tree", sub)
        }
    }
}
