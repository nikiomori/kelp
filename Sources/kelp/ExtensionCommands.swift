import Core
import Foundation

extension Main {
    static func ext(_ sub: String?, _ rpc: RPCClient) async throws {
        switch sub {
        case "list":
            for ext in try await ExtensionFiles.extensions(client: rpc, dir: Paths.extensions) {
                let tags = [
                    ext.builtin ? "(built-in)" : nil, ext.enabled ? nil : "(disabled)",
                    ext.waiting == true ? "(waiting to be allowed)" : nil, ext.error.map { "error: \($0)" }
                ].compactMap { $0 }
                print(([ext.id, ext.name] + tags).joined(separator: "\t"))
            }
        case "new":
            let name = flag("--name"), description = flag("--description")
            guard let id = args.first else { fail("ext new <id> [--name N] [--description D]") }
            let folder = try ExtensionFiles.scaffoldExtension(
                id: id, name: name, description: description, in: Paths.extensions)
            print(
                "created \(folder.path)\nguide:   \(folder.deletingLastPathComponent().appendingPathComponent("EXTENSIONS.md").path)"
            )
        case "enable", "disable":
            guard let id = args.first else { fail("ext enable|disable <id>") }
            try await ExtensionFiles.setExtension(id, enabled: sub == "enable", client: rpc)
        case "reload": reported(try await ExtensionFiles.reload(client: rpc))
        case "path": print(Paths.extensions.path)
        case "search":
            for ext in try await rpc.call(ExtensionLibrary()) where ext.matches(args.joined(separator: " ")) {
                print([ext.id, ext.version, ext.name, ext.description ?? ""].joined(separator: "\t"))
            }
        case "install":
            guard let what = args.first else { fail("ext install <id | github-url | ./folder>") }
            var dir: ObjCBool = false
            if what.contains("/"), FileManager.default.fileExists(atPath: what, isDirectory: &dir), dir.boolValue {
                let src = URL(fileURLWithPath: what).standardizedFileURL
                installed(try ExtensionFiles.installExtension(src, as: src.lastPathComponent, in: Paths.extensions))
            } else if what.contains("/") {
                installed(try await fetch(what, as: nil, rpc, review: !args.contains("--yes")))
            } else {
                guard let entry = try await rpc.call(ExtensionLibrary()).first(where: { $0.id == what }) else {
                    fail("no \(what) in the library (kelp ext search)")
                }
                // An extension found by its topic was never reviewed, so what it runs is shown first, as for any
                // repository.
                installed(
                    try await fetch(
                        entry.source, as: nil, rpc, review: entry.reviewed == false && !args.contains("--yes"),
                        files: entry.files))
            }
        case "update":
            let library = try await rpc.call(ExtensionLibrary())
            var found = false
            for folder in FileManager.default.items(in: Paths.extensions) {
                guard let source = ExtensionFiles.extensionSource(folder), let id = manifest(folder)["id"]?.string,
                    args.first.map({ $0 == id }) ?? true
                else { continue }
                found = true
                // An extension from elsewhere on GitHub may have moved on its branch, so it is fetched again.
                let entry = library.first { $0.id == id }, latest = entry?.source
                // A pinned (reviewed) commit says whether the extension changed. A repository found by its topic is a
                // branch, so it is fetched again.
                if latest == source, entry?.reviewed != false {
                    print("\(id) is up to date")
                    continue
                }
                // The library's pinned commit was reviewed, while a branch elsewhere may hold anything its owner pushed
                // since. Either way, the user is asked about commands the extension didn't run before.
                installed(
                    try await fetch(
                        latest ?? source, as: folder.lastPathComponent, rpc,
                        review: (latest == nil || entry?.reviewed == false)
                            && !args.contains("--yes"), files: entry?.files,
                        before: args.contains("--yes") ? nil : folder))
            }
            if !found {
                print(
                    args.first.map { "\($0) wasn't installed from GitHub" } ?? "nothing here was installed from GitHub")
            }
        default: misuse("ext", sub)
        }
    }

    /// Says which extensions didn't load (exiting 1) and which wait for the user to allow them in Kelp.
    private static func reported(_ extensions: [ShownUI.Extension]) {
        let on = extensions.filter(\.enabled)
        for ext in on where ext.waiting == true {
            print("\(ext.id)\twaits for the user to allow it in Kelp (Settings › Extensions)")
        }
        let failed = on.filter { $0.error != nil }
        guard !failed.isEmpty else { return }
        fail(failed.map { "\($0.id)\terror: \($0.error ?? "")" }.joined(separator: "\n"))
    }

    /// Downloads an extension through the daemon and moves it in as `name` (or else its id). With `review`, what it can
    /// run is shown first and asked about in a terminal. With no terminal to ask in, it is refused (`--yes` says yes).
    /// `files` holds the library's SHA-256 of each file, which the download must match. `before` is the version
    /// installed now. Commands the new version runs that the old one didn't are asked about, even when the rest needs
    /// no review.
    static func fetch(
        _ source: String, as name: String?, _ client: RPCClient, review: Bool = false, files: [String: String]? = nil,
        before: URL? = nil
    ) async throws -> URL {
        let folder = URL(fileURLWithPath: try await client.call(ExtensionFetch(source: source, files: files)).folder)
        let had = before.map { ExtensionFiles.commandsIn(manifest($0)) }
        var (commands, pages) = ExtensionFiles.commandsIn(manifest(folder))
        if !review, let had {   // An update: only what is new needs a yes.
            commands = commands.filter { !had.commands.contains($0) }
            pages = pages.filter { !had.pages.contains($0) }
        }
        if review || had != nil {
            if !commands.isEmpty || !pages.isEmpty {
                print(had != nil && !review ? "\(source) now also runs:" : "\(source) can run:")
                commands.forEach { print("  \($0)") }
                pages.forEach { print("  \($0) (a web page, which can run any command)") }
                guard isatty(STDIN_FILENO) == 1 else {
                    fail("not installed: run it again with --yes to install it as it is")
                }
                print("Install it? [y/N] ", terminator: "")
                guard readLine()?.lowercased().hasPrefix("y") == true else { fail("not installed") }
            }
        }
        return try ExtensionFiles.installExtension(
            folder, as: name ?? folder.lastPathComponent, in: Paths.extensions, move: true)
    }

    static func manifest(_ folder: URL) -> JSONValue {
        (try? JSONDecoder().decode(
            JSONValue.self, from: Data(contentsOf: folder.appendingPathComponent("extension.json")))) ?? .null
    }

    /// Prints what was installed and what it can run, the CLI's version of the review the app shows before
    /// installing.
    static func installed(_ dest: URL) {
        let info = manifest(dest), (commands, pages) = ExtensionFiles.commandsIn(info)
        print(
            "installed \(info["id"]?.string ?? dest.lastPathComponent) \(info["version"]?.string ?? "") → \(dest.path)")
        if !commands.isEmpty || !pages.isEmpty { print("it can run:") }
        for x in commands { print("  \(x)") }
        for p in pages { print("  \(p) (a web page, which can run any command)") }
    }
}
