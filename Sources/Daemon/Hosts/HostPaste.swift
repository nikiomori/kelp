import Agents
import Core
import Foundation

/// Files from this Mac copied to a remote session's host (`host.paste`), into `paste` in Kelp's folder there, each
/// under its own name, or a numbered one when that is taken. Each copy first removes what was put there over a week
/// ago.
enum HostPasting {
    /// The sh that writes stdin to the first free name of `name` in the folder and prints the path it wrote. `folder`
    /// is the sh that makes Kelp's folder there, `$d`.
    static func script(_ name: String, folder: String = HostKelp.folder) -> String {
        let names = (1...20).map {
            ShellQuote.word((FileService.named("/" + name, word: nil, $0) as NSString).lastPathComponent)
        }
        return folder + "\n" + #"p="$d/paste"; mkdir -p "$p" || exit 1"# + "\n"
            + #"find "$p" -mindepth 1 -maxdepth 1 -mtime +7 -exec rm -rf {} + 2>/dev/null"# + "\n"
            + "for n in \(names.joined(separator: " ")); do t=\"$p/$n\"; [ -e \"$t\" ] || break; done\n"
            + #"[ -e "$t" ] && { echo "paste is full of $n" >&2; exit 1; }"# + "\n"
            + #"cat > "$t" && printf %s "$t""#
    }

    /// The files to copy there for `agent`, which reads them itself: of a picture it doesn't take, a copy it does. A
    /// terminal gets every file as it is.
    static func files(_ paths: [String], for agent: String?) -> [String] {
        guard Session.isAgent(agent) else { return paths }
        let limits = PictureLimits.of(agent)
        return paths.map { SentPictures.isOne($0) ? PictureCopy.fit($0, limits) ?? $0 : $0 }
    }

    /// Copies each file to the host and returns the paths there. It never dials: without the host's shared connection
    /// open, nothing is copied.
    /// Limit: a file is read whole into memory to go over ssh's stdin.
    static func copy(_ paths: [String], to remote: RemoteHost, folder: String = HostKelp.folder) throws -> [String] {
        guard remote.connection != nil else {
            throw RPCError.invalidParams("Not pasted: Kelp has no connection to \(remote.host) open.")
        }
        return try paths.map { path in
            let name = (path as NSString).lastPathComponent
            guard let data = FileManager.default.contents(atPath: path) else {
                throw RPCError.invalidParams("Not pasted: Kelp couldn't read “\(name)”.")
            }
            do {
                let out = try remote.run(script(name, folder: folder), stdin: data, timeLimit: 120)
                return String(decoding: out, as: UTF8.self)
            } catch let error as ProgramError {
                let why = ProgramError.firstSentence(error.stderr).map { ": " + $0 } ?? "."
                throw RPCError.invalidParams("Not pasted: Kelp couldn't copy “\(name)” to \(remote.host)\(why)")
            }
        }
    }
}

extension HostPaste: Handled {
    func handle(_ processes: SessionProcesses) throws -> [String] {
        guard let session = try processes.store.session(sessionId), let wid = session.worktreeId,
            let (_, remote) = processes.remote(wid)
        else {
            throw RPCError.invalidParams("This session isn't on a host.")
        }
        return try HostPasting.copy(HostPasting.files(paths, for: session.agent), to: remote)
    }
}

extension Methods {
    static let hostPasteMethods: [any Answered.Type] = [HostPaste.self]
}
