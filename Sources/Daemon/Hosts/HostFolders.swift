import Core
import Foundation
import os

/// A server's folders and files, read for the server's page (`host.folders`, `host.file`, `host.download`). Everything
/// goes over the host's shared connection and only while it is open, as the user ssh signs in as: nothing is written
/// there, and nothing asks for more rights.
enum HostFolders {
    /// How long a listing may take. A slow disk or a folder of 100,000 files takes a few seconds.
    private static let patience: TimeInterval = 30
    /// How long a download may take: a big backup over a slow line.
    private static let downloadTime: TimeInterval = 12 * 3600

    /// Throws unless `remote`'s connection is open, and gives it back.
    static func open(_ remote: RemoteHost) throws -> RemoteHost {
        guard remote.connection != nil else {
            throw RPCError.invalidParams("Kelp has no connection to \(remote.host) open.")
        }
        return remote
    }

    // MARK: listing

    /// The sh that lists a folder, and with `above` each folder over it. It prints `\035@<user>`, the full path asked
    /// for, then for each folder `\035<path>` and a record for each entry after `\036`: "mode<TAB>bytes<TAB>seconds
    /// <TAB>owner<TAB>group<TAB>./name", ">mode<TAB>bytes<TAB>./name" for what a link leads to, "-./name" for what
    /// the user can't open, and "!" for a folder they can't look into. `stat` is GNU's or busybox's (`-c`) or BSD's
    /// (`-f`); both print the mode in hex here.
    static func script(_ path: String, above: Bool) -> String {
        [
            "p=\(RemoteHost.cdArg(path)); t=$(printf '\\t'); r=$(printf '\\036')",
            #"if [ ! -e "$p" ] && [ ! -L "$p" ]; then echo missing; exit 0; fi"#,
            #"if [ -d "$p" ]; then d=$p; f=; else d=$(dirname -- "$p"); f=$(basename -- "$p"); fi"#,
            #"w=$(cd -- "$d" 2>/dev/null && pwd) && d=$w"#,
            #"printf '\035@%s\n%s\n' "$(id -un)" "${f:+${d%/}/}${f:-$d}""#,
            "if stat -c %s / >/dev/null 2>&1; then c=-c m=%f a=\"$r%f$t%s$t%Y$t%U$t%G$t%n\" b=\"$r>%f$t%s$t%n\"",
            "else c=-f a=\"$r%Xp$t%z$t%m$t%Su$t%Sg$t%N\" b=\"$r>%Xp$t%z$t%N\"; fi",
            "l() {",
            #"  printf '\035%s\n' "$1""#,
            #"  if ! cd -- "$1" 2>/dev/null || [ ! -r . ]; then printf '\036!\n'; return; fi"#,
            #"  find . ! -name . -prune -exec stat "$c" "$a" {} + 2>/dev/null"#,
            #"  find . ! -name . -prune -type l -exec stat -L "$c" "$b" {} + 2>/dev/null"#,
            #"  for n in * .[!.]* ..?*; do [ -e "$n" ] || continue"#,
            #"    if [ ! -r "$n" ] || { [ -d "$n" ] && [ ! -x "$n" ]; }; then printf '\036-./%s\n' "$n"; fi; done"#,
            "}",
            above ? #"while l "$d"; [ "$d" != / ]; do d=$(dirname -- "$d"); done"# : #"l "$d""#,
            "exit 0"
        ].joined(separator: "\n")
    }

    static func list(_ remote: RemoteHost, _ path: String, above: Bool) throws -> HostListing {
        let out = String(
            decoding: try open(remote).run(script(path, above: above), timeLimit: patience), as: UTF8.self)
        if let listing = parse(out) { return listing }
        throw RPCError.invalidParams("There’s no \(path) on \(remote.host).")
    }

    /// Reads what `script` printed. nil when there was nothing at the path.
    /// Limit: a folder with a line break in its own name can't be listed, and a name that isn't UTF-8 can't be opened.
    static func parse(_ out: String) -> HostListing? {
        // What the login shell printed before the first mark (a greeting) is dropped with it.
        var parts = out.components(separatedBy: "\u{1D}").dropFirst()
        guard let head = parts.popFirst(), head.hasPrefix("@") else { return nil }
        let lines = head.dropFirst().split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.count > 1 else { return nil }
        return HostListing(path: lines[1], user: lines[0], folders: parts.compactMap(folder))
    }

    private static func folder(_ part: String) -> HostListing.Folder? {
        var records = part.components(separatedBy: "\u{1E}").map { $0.hasSuffix("\n") ? String($0.dropLast()) : $0 }
        let path = records.removeFirst()
        guard path.hasPrefix("/") else { return nil }
        guard records.first != "!" else { return .init(path: path, entries: nil) }
        var entries: [String: HostListing.Entry] = [:], links: [String: Int] = [:], locked: Set<String> = []
        for record in records {
            if record.hasPrefix("-./") {
                locked.insert(String(record.dropFirst(3)))
                continue
            }
            let link = record.hasPrefix(">")
            let fields = record.split(separator: "\t", maxSplits: link ? 2 : 5, omittingEmptySubsequences: false)
            guard fields.count == (link ? 3 : 6), let last = fields.last, last.hasPrefix("./"),
                let mode = Int(fields[0].drop { $0 == ">" }, radix: 16), let bytes = Int(fields[1])
            else { continue }
            let name = String(last.dropFirst(2))
            if link {
                links[name] = mode
                entries[name]?.bytes = bytes
                continue
            }
            entries[name] = .init(
                name: name, kind: kind(mode), bytes: bytes, modified: Double(fields[2]) ?? 0, owner: String(fields[3]),
                group: String(fields[4]), mode: mode & 0o7777)
        }
        // A link is what it leads to, with that one's permissions: its own say nothing (lrwxrwxrwx).
        for (name, mode) in links {
            entries[name]?.kind = kind(mode)
            entries[name]?.mode = mode & 0o7777
        }
        for name in locked { entries[name]?.readable = false }
        return .init(path: path, entries: sorted(Array(entries.values)))
    }

    private static func kind(_ mode: Int) -> HostListing.Entry.Kind {
        switch mode_t(mode & 0xFFFF) & S_IFMT {
        case S_IFDIR: .folder
        case S_IFREG: .file
        default: .other
        }
    }

    /// Folders first, then by name whatever its case, as the Files panel has them.
    private static func sorted(_ entries: [HostListing.Entry]) -> [HostListing.Entry] {
        entries.map { (key: ($0.kind == .folder ? 0 : 1, $0.name.lowercased(), $0.name), entry: $0) }
            .sorted { $0.key < $1.key }.map(\.entry)
    }

    // MARK: downloading

    /// The downloads on their way, by the caller's id, so Cancel can stop one's ssh.
    typealias Downloads = OSAllocatedUnfairLock<[String: pid_t]>

    /// Writes the file at `path` on the host to `to`. The bytes go straight from ssh to a file beside it, which takes
    /// its place once all of them are here, so a file of any size stays out of memory and a download that fails or is
    /// cancelled leaves what was there.
    static func download(_ remote: RemoteHost, _ path: String, to: String, id: String, _ downloads: Downloads) throws {
        guard to.hasPrefix("/"), path.hasPrefix("/") else { throw RPCError.invalidParams("Not a full path.") }
        let url = URL(fileURLWithPath: to), name = url.lastPathComponent, fm = FileManager.default
        let part = url.deletingLastPathComponent().appendingPathComponent(".\(name).\(id.prefix(8)).part")
        defer {   // it's gone once it took its place
            if fm.fileExists(atPath: part.path) {
                Log.session.attempt("removing an unfinished download") { try fm.removeItem(at: part) }
            }
        }
        defer { downloads.withLock { $0[id] = nil } }
        let file = ShellQuote.word(path)
        let ssh =
            try [open(remote).ssh] + remote.sshArgs(tty: false)
            + [
                "sh -c "
                    + ShellQuote.word("[ -f \(file) ] || { echo \"It isn’t a file.\" >&2; exit 1; }; cat < \(file)")
            ]
        do {
            _ = try Subprocess.checked(
                ["/bin/sh", "-c", #"o=$1; shift; exec "$@" > "$o""#, "sh", part.path] + ssh, cwd: NSHomeDirectory(),
                timeLimit: downloadTime, started: { pid in downloads.withLock { $0[id] = pid } })
        } catch let error as ProgramError {
            let why = ProgramError.firstSentence(error.stderr).map { ": " + $0 } ?? "."
            throw RPCError.invalidParams("“\(name)” wasn’t downloaded from \(remote.host)\(why)")
        }
        _ = try fm.replaceItemAt(url, withItemAt: part)
    }
}

extension FileService {
    /// Copies a file to show it (`host.file`): all of it, or with `tail` its last bytes, from the first line that is
    /// whole. Says whether an editor can show it as text.
    func show(_ remote: RemoteHost, _ path: String, tail: Int?) throws -> HostFileRead.Result {
        var data = try remoteBytes(remote, path, tail: tail)
        // As many bytes as asked for: the file goes on before them, so the first line is the end of one.
        if let tail, data.count >= tail, let cut = data.firstIndex(of: 0x0A) { data = Data(data[(cut + 1)...]) }
        let text = !data.contains(0) && String(data: data, encoding: .utf8) != nil
        return .init(copy: try keep(data, of: remote, path, part: tail != nil), text: text)
    }
}

extension HostFoldersRead: Handled {
    func handle(_ processes: SessionProcesses) throws -> HostListing {
        try HostFolders.list(processes.server(host), path, above: above == true)
    }
}
extension HostFileRead: Handled {
    func handle(_ processes: SessionProcesses) throws -> Result {
        let remote = try HostFolders.open(processes.server(host))
        return try FileService(remotes: processes.remotes).show(remote, path, tail: tail)
    }
}
extension HostDownload: Handled {
    func handle(_ processes: SessionProcesses) throws -> Done {
        try HostFolders.download(processes.server(host), path, to: to, id: id, processes.downloads)
        return Done()
    }
}
extension HostDownloadCancel: Handled {
    static var quick: Bool { true }
    func handle(_ processes: SessionProcesses) throws -> Done {
        if let pid = processes.downloads.withLock({ $0[id] }) { Subprocess.stopTree(pid) }
        return Done()
    }
}

extension SessionProcesses {
    /// The host by the name people type after ssh.
    fileprivate func server(_ host: String) throws -> RemoteHost {
        guard RemoteHost.isHost(host) else {
            throw RPCError.invalidParams("Enter the host, as you'd type it after ssh.")
        }
        return remotes.host(host, path: "~")
    }
}

extension Methods {
    static let hostFolderMethods: [any Answered.Type] = [
        HostFoldersRead.self, HostFileRead.self, HostDownload.self, HostDownloadCancel.self
    ]
}
