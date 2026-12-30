import Core
import Foundation

// process.*: the login shell's PATH and lookups, and a command an extension runs.

extension ProcessRefreshPath: Handled {
    func handle(_: NoService) throws -> Done {
        LoginPath.reread()
        return Done()
    }   // runs the user's shell, so it isn't `quick` and runs on an offload thread
}

extension ProcessWhich: Handled {
    static let agents = AgentAccess.reads
    func handle(_: NoService) throws -> Result {
        Dictionary(commands.compactMap { c in LoginPath.find(c).map { (c, $0) } }) { a, _ in a }
    }
}

extension ProcessRun: Handled {
    func handle(_ setup: SessionSetup) throws -> Result {
        guard argv.first?.isEmpty == false else { throw RPCError.invalidParams("Nothing to run.") }
        if let extensionId { try setup.requireEnabledExtension(extensionId) }
        // The environment sessions get (PATH with `kelp` on it, this home), minus the markers of whatever started the
        // daemon.
        var env = ProcessInfo.processInfo.environment.filter { k, _ in !PTY.scrubbed.contains { k.hasPrefix($0) } }
        env["PATH"] = Sessions.childPath
        env["KELP_HOME"] = setup.root.path
        env["KELP_SOCKET"] = setup.socketPath
        var dir = cwd.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil } ?? NSHomeDirectory()
        // A remote project's folder here holds only its marker (its git would walk up into another repository). So the
        // command runs from the home folder and is told where the project is, for a command that goes there (`ssh
        // "$KELP_REMOTE_HOST"`).
        let remotes = setup.remotes
        if let cwd, let remote = remotes.of(cwd) ?? remotes.containing(cwd)?.remote {
            env["KELP_REMOTE_HOST"] = remote.host
            env["KELP_REMOTE_PATH"] = remotes.containing(cwd)?.remotePath ?? remote.path
            dir = NSHomeDirectory()
        }
        let result = try Subprocess.run(
            argv, cwd: dir, env: env, stdin: stdin.map { Data($0.utf8) },
            timeLimit: max(0.1, min(timeLimit ?? 60, 86400)),
            limit: Self.outputLimit)
        // Cut-off output isn't passed on as if it were all of it, because a formatter's output would replace the file's
        // text.
        guard !result.truncated else {
            let name = ((argv.first ?? "") as NSString).lastPathComponent
            throw RPCError.internalError(
                "\(name) printed more than \(Self.outputLimit >> 20) MB, more than Kelp reads.")
        }
        // Lossy on purpose: a tool's output with a stray byte should still show.
        return Result(
            code: result.status, stdout: String(decoding: result.stdout, as: UTF8.self),
            stderr: String(decoding: result.stderr, as: UTF8.self),
            timedOut: result.timedOut)
    }

    /// The most read of each stream. The reply carries both, JSON-escaped (a control byte takes six), and must stay
    /// under a connection's `backlogLimit`.
    static let outputLimit = 16 << 20
}

extension SessionSetup {
    /// Throws unless the extension is installed and on (Settings › Extensions), because its commands run only then. A
    /// page or a list left open after turning it off can't run them any more. `id` is the extension's folder name; the
    /// manifest has its real id.
    func requireEnabledExtension(_ id: String) throws {
        struct Manifest: Decodable {
            var id: String
            var name: String?
        }
        let file = Paths.extensions(in: root).appendingPathComponent(id).appendingPathComponent(
            "extension.json")
        guard !id.isEmpty, (id as NSString).lastPathComponent == id, id != "..", id != ".",
            let data = FileManager.default.contents(atPath: file.path),
            let manifest = try? JSONDecoder().decode(Manifest.self, from: data)
        else { throw RPCError.invalidParams("No extension \"\(id)\".") }
        // Limit: unset means none of the user's extensions is off (the app's default-off list names built-ins only).
        let off = Set(settings[SettingKeys.disabledExtensions] ?? [])
        let name = manifest.name ?? manifest.id
        guard !off.contains(manifest.id) else {
            throw RPCError.invalidParams("The extension “\(name)” is turned off.")
        }
        guard trustsExtension(id) else {
            throw RPCError.invalidParams(
                "The extension “\(name)” waits to be allowed as it is now: in Settings › Extensions."
            )
        }
    }

    /// Whether the user allowed the extension in folder `name` to run commands as its files are now
    /// (`ExtensionFiles.extensionTrustKey`, which only Kelp's window writes). Without a record, no extension is
    /// allowed. The window records what was installed before it asked (`ExtensionTrust.adopt`) and asks about the rest.
    /// `read` is the folder's files as just read, whose manifest the caller runs from
    /// (`ExtensionFiles.extensionFiles`), so what was checked is what runs.
    func trustsExtension(_ name: String, read: [String: Data]? = nil) -> Bool {
        guard
            let state = Log.store.attempt(
                "reading the allowed extensions",
                { try store.daemonState(ExtensionFiles.extensionTrustKey, as: JSONValue.self) })
                ?? nil
        else { return false }
        let now =
            read.map { ExtensionFiles.extensionDigest($0) }
            ?? ExtensionFiles.extensionDigest(Paths.extensions(in: root).appendingPathComponent(name))
        return state[name]?.string == now
    }

    /// The installed extensions that are on and allowed as their files are now, with the part of the manifest that
    /// `Part` reads, in folder order. `wanted` says whether an extension has anything of interest. The manifests are
    /// read from disk each time, so what's installed takes effect without a reload. It blocks, so never call it on a
    /// session's queue or a reader.
    func allowedExtensions<Part: ExtensionPart>(
        _ part: Part.Type, _ wanted: (Part) -> Bool
    ) -> [(folder: URL, manifest: Part)] {
        let off = Set(settings[SettingKeys.disabledExtensions] ?? [])
        func manifest(_ data: Data?, _ folder: URL) -> Part? {
            guard let data else { return nil }
            return Log.session.attempt("reading \(folder.path)/extension.json") {
                try JSONDecoder().decode(Part.self, from: data)
            }
        }
        let folders = FileManager.default.items(in: Paths.extensions(in: root))
        return folders.sorted { $0.path < $1.path }.compactMap { folder in
            // A first read checks whether the extension is of interest at all. What runs then comes from the same read
            // as the digest checked against what the user allowed, so a manifest swapped in between runs nothing
            // unseen.
            // Limit: a script in the folder that a command runs is read again when it runs.
            let file = folder.appendingPathComponent("extension.json")
            guard let first = manifest(FileManager.default.contents(atPath: file.path), folder), wanted(first) else {
                return nil
            }
            let read = ExtensionFiles.extensionFiles(folder)
            guard let manifest = manifest(read["/extension.json"], folder), wanted(manifest),
                !off.contains(manifest.id)
            else { return nil }
            guard trustsExtension(folder.lastPathComponent, read: read) else {
                Log.session.info(
                    "\(manifest.id, privacy: .public) waits to be allowed in Settings › Extensions")
                return nil
            }
            return (folder, manifest)
        }
    }
}

/// The part of an extension.json that one feature of the daemon reads.
protocol ExtensionPart: Decodable {
    var id: String { get }
}

extension Methods {
    static let processMethods: [any Answered.Type] = [
        ProcessRefreshPath.self, ProcessWhich.self, ProcessRun.self, SessionRunningStop.self
    ]
}
