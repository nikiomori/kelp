import Core
import Foundation

/// `kelp tree draft`, `prove` and `main` from an agent on a host: what a goal's task has to tell Kelp. The files it
/// names are on the host, so they are read there first.
extension HostBrowser {
    /// The exit code that names a commit to test, which the script on the host does (`kelp-on-host.sh`).
    static let test: Int32 = 3
    /// As large as a file that is kept with a task (`Trees.keep`).
    private static let largest = 16 << 20

    func tree(_ session: String, _ request: Request, _ say: Say) -> Int32 {
        guard let channel = channel(session) else {
            say.error("This session has ended in Kelp: kelp tree works again once it runs there.")
            return 1
        }
        let words = Array(request.words.dropFirst()), whole = { Self.path($0, in: request.cwd) }
        do {
            switch request.words.first {
            case "draft":
                var draft = try TreeFlags.draft(words, path: whole)
                let tree = try bringing(channel.remote) { here in
                    for at in draft.options.indices { draft.options[at].picture = try here(draft.options[at].picture) }
                    for at in draft.views.indices { draft.views[at].picture = try here(draft.views[at].picture) }
                    draft.page = try here(draft.page)
                    return try call(session, TreeShow(session: session, draft: draft), page: nil)
                }
                say.out(try tree.decode(TaskTree.self).asText)
            case "prove":
                var proof = TreeFlags.proof(words, path: whole)
                _ = try bringing(channel.remote) { here in
                    (proof.before, proof.after) = (try here(proof.before), try here(proof.after))
                    proof.video = try here(proof.video)
                    return try call(session, TreeProve(session: session, proof: proof), page: nil)
                }
            case "main":
                let now = try call(session, TreeMain(session: session, tested: words.first), page: nil)
                    .decode(TreeMain.Result.self)
                guard let said = now.words else {
                    say.out(now.commit ?? "")
                    return Self.test
                }
                guard now.isIn else {
                    say.error(said)
                    return 1
                }
                say.out(said)
            default:
                say.error("On this host kelp tree knows draft, prove and main.")
                return 2
            }
            return 0
        } catch let wrong as BrowserWords.Wrong { say.error(wrong.message) } catch {
            say.error("error: " + error.rpcMessage)
        }
        return 1
    }

    /// Runs `work` with what copies a file of the host's here. The copies go after it, when Kelp has its own.
    private func bringing<T>(
        _ remote: RemoteHost, _ work: (_ here: (String?) throws -> String?) throws -> T
    ) throws -> T {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("kelp-from-host-" + UUID().uuidString)
        try files.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { Log.session.attempt("removing what came from \(remote.host)") { try files.removeItem(at: folder) } }
        var count = 0
        return try work { path in
            guard let path else { return nil }
            let data = try remote.run("head -c \(Self.largest + 1) < " + ShellQuote.word(path))
            guard data.count <= Self.largest else { throw BrowserWords.Wrong("\(path) is larger than 16 MB.") }
            count += 1
            let to = folder.appendingPathComponent("\(count)")
                .appendingPathExtension(URL(fileURLWithPath: path).pathExtension)
            try data.write(to: to)
            return to.path
        }
    }
}
