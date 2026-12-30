import Core
import Foundation
import os

/// Lists an archive, takes one file out of it and unpacks it (`files.archive` and its kin), all with the bsdtar that
/// macOS has. An archive may come from anywhere, so what it says of its sizes and paths isn't trusted: a file is read
/// only up to the size a tab opens, bsdtar writes nothing outside the folder it runs in, and that folder is a temporary
/// one until all of it is there.
enum ArchiveFiles {
    /// How long a listing may take: a big tar.gz is read to its end for it.
    private static let patience: TimeInterval = 300
    /// How long unpacking may take, on a slow disk.
    private static let unpackTime: TimeInterval = 12 * 3600
    /// How much of a listing is read: some 200,000 entries.
    private static let listLimit = 16 << 20

    /// Months as C has them, which `ArchiveListing` reads, and names in UTF-8. bsdtar runs `zstd` from the login
    /// shell's PATH.
    private static var env: [String: String] {
        ["LANG": "C", "LC_CTYPE": "en_US.UTF-8", "PATH": Sessions.childPath]
    }

    static func list(_ path: String) throws -> FilesArchive.Result {
        _ = try version(path)
        return ArchiveListing.read(
            try Subprocess.run(
                ["/usr/bin/bsdtar", "-tvvf", path], cwd: "/", env: env, timeLimit: patience, limit: listLimit))
    }

    /// The version of the archive at `path`. Only a file has one: a pipe would hold bsdtar forever.
    private static func version(_ path: String) throws -> FileStamp {
        guard path.hasPrefix("/"), let stamp = FileService.stamp(path) else {
            throw RPCError.invalidParams("It isn't on this Mac any more (moved or deleted).")
        }
        let kind = try FileManager.default.attributesOfItem(atPath: Paths.realNearest(path))[.type]
        guard kind as? FileAttributeType == .typeRegular else { throw Unopenable.special.error }
        return stamp
    }

    // MARK: one file

    /// Writes one file of the archive to `$4`, and stops after `$3` bytes. The name comes in ASCII (`pattern`).
    private static let takeOne = [
        #"set -o pipefail; a=$1 p=$(printf "$2") n=$3 o=$4; shift 4; exec 3>&1"#,
        #"/usr/bin/bsdtar -xOqf "$a" "$@" -- "$p" 2>&3 3>&- | head -c "$n" 3>&- > "$o""#
    ].joined(separator: "\n")

    static func open(_ call: FilesArchiveOpen, _ downloads: HostFolders.Downloads) throws -> String? {
        let fm = FileManager.default, archive = (call.path as NSString).lastPathComponent
        let parts = ArchiveListing.parts(call.member)
        guard let name = parts.last(where: { $0 != ".." }) else { throw RPCError.invalidParams("Not a file’s path.") }
        // One folder for each file of each version of the archive, so a copy that is there is the one asked for.
        let key = Data("\(call.path)\n\(try version(call.path))\n\(call.member)".utf8).sha256.prefix(16)
        let folder = ArchiveCopies.folder.appendingPathComponent(String(key))
        // A path that climbs would put the copy outside its folder: such a file is kept by its name.
        let copy = ([archive] + (parts.contains("..") ? [name] : parts)).reduce(folder) {
            $0.appendingPathComponent($1)
        }
        if fm.fileExists(atPath: copy.path) { return copy.path }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let part = folder.appendingPathComponent("\(call.id.prefix(8)).part")
        defer { remove(part) }
        let ended = try run(
            takeOne, [call.path, pattern(call.member), String(Unopenable.openLimit + 1), part.path],
            password: call.password, id: call.id, downloads)
        // A run stopped to ask for a password may not have made the file yet.
        let isThere = fm.fileExists(atPath: part.path)
        let bytes = isThere ? try fm.attributesOfItem(atPath: part.path)[.size] as? Int ?? 0 : 0
        guard bytes <= Unopenable.openLimit else { throw Unopenable.tooBig(bytes).error }
        switch ended {
        case .locked: return nil
        case .failed(let why): throw RPCError.invalidParams("“\(name)” wasn’t taken out of \(archive): \(why)")
        case .done: break
        }
        passOnQuarantine(from: call.path, to: part)
        // Read only on disk too: another app would save into the copy, and nothing would reach the archive.
        try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: part.path)
        try fm.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Two clicks may have run at once.
        if !fm.fileExists(atPath: copy.path) { try fm.moveItem(at: part, to: copy) }
        return copy.path
    }

    /// The pattern that only `member` matches, for bsdtar, which reads names as globs. It is written for sh's `printf`,
    /// in ASCII with every other byte in octal, because Foundation takes accents apart in a program's arguments ("й"
    /// becomes two characters), and a name matches only as it was listed. What wasn't UTF-8 in the name is a `*`.
    static func pattern(_ member: String) -> String {
        let plain = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789/_.".unicodeScalars)
        let special = Set(#"\*?[]^$"#.unicodeScalars)
        let octal = { (byte: UInt8) -> String in
            let digits = String(byte, radix: 8)
            return "\\" + String(repeating: "0", count: 3 - digits.count) + digits
        }
        return member.unicodeScalars.map { scalar -> String in
            if scalar == "\u{FFFD}" { return "*" }
            if plain.contains(scalar) { return String(scalar) }
            return (special.contains(scalar) ? #"\134"# : "") + String(scalar).utf8.map(octal).joined()
        }.joined() + #"\044"#   // "$": the name ends here, so a folder's files don't match
    }

    // MARK: unpacking

    /// Unpacks into the folder `$2`, without what macOS packs for itself.
    private static let unpackAll = [
        #"cd -- "$2" || exit; a=$1; shift 2"#,
        #"exec /usr/bin/bsdtar -xf "$a" --exclude __MACOSX --exclude '._*' "$@" 2>&1"#
    ].joined(separator: "\n")

    static func unpack(_ call: FilesArchiveUnpack, _ downloads: HostFolders.Downloads) throws -> String? {
        _ = try version(call.path)
        let fm = FileManager.default, archive = URL(fileURLWithPath: call.path), name = archive.lastPathComponent
        let beside = archive.deletingLastPathComponent()
        guard access(beside.path, W_OK) == 0 else {
            throw RPCError.invalidParams("Kelp can’t write in “\(beside.lastPathComponent)”, where \(name) is.")
        }
        try checkRoom(call.bytes, for: name, in: beside)
        // On the archive's own disk, so the folder is moved to its place in one step.
        let temporary = try fm.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: beside, create: true)
        defer { remove(temporary) }
        let all = temporary.appendingPathComponent("all")
        try fm.createDirectory(at: all, withIntermediateDirectories: false)
        switch try run(unpackAll, [call.path, all.path], password: call.password, id: call.id, downloads) {
        case .locked: return nil
        case .failed(let why): throw RPCError.invalidParams("\(name) wasn’t unpacked: \(why)")
        case .done: break
        }
        let names = fm.names(in: all.path)
        guard let first = names.first else { throw RPCError.invalidParams("\(name) wasn’t unpacked: it’s empty.") }
        // As Finder does, an archive that is one folder unpacks to that folder.
        let only = all.appendingPathComponent(first), type = try fm.attributesOfItem(atPath: only.path)[.type]
        let isOne = names.count == 1 && type as? FileAttributeType == .typeDirectory
        let made = isOne ? only : all
        passOnQuarantine(from: call.path, to: made)
        return try move(made, to: free(isOne ? first : ArchiveName.stem(name) ?? name, in: beside)).path
    }

    /// Throws when the disk `folder` is on has no room for `bytes`.
    /// Limit: a ZIP may give smaller sizes than its files have. The disk then fills up before unpacking fails, and is
    /// emptied again.
    private static func checkRoom(_ bytes: Int, for name: String, in folder: URL) throws {
        let found = try folder.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey
        ])
        // Some disks answer only one of the two. A disk that answers neither isn't known to be full.
        let free = max(Int(found.volumeAvailableCapacityForImportantUsage ?? 0), found.volumeAvailableCapacity ?? 0)
        guard free > 0, bytes >= free else { return }
        let size = { (count: Int) in ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file) }
        throw RPCError.invalidParams("\(name) needs \(size(bytes)) unpacked, and the disk has \(size(free)) free.")
    }

    /// The first of "name", "name 2", "name 3"… that nothing in `folder` is called.
    private static func free(_ name: String, in folder: URL) -> URL {
        var place = folder.appendingPathComponent(name), number = 2
        while FileManager.default.fileExists(atPath: place.path) {
            place = folder.appendingPathComponent("\(name) \(number)")
            number += 1
        }
        return place
    }

    /// Moves the folder to `place`, where nothing is. A folder can only be moved to another one while it can be written
    /// in, so one the archive made read only is read only again afterwards.
    private static func move(_ made: URL, to place: URL) throws -> URL {
        let fm = FileManager.default
        let mode = try fm.attributesOfItem(atPath: made.path)[.posixPermissions] as? Int ?? 0o755
        try fm.setAttributes([.posixPermissions: mode | 0o700], ofItemAtPath: made.path)
        try fm.moveItem(at: made, to: place)
        try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: place.path)
        return place
    }

    // MARK: bsdtar

    private enum Ended { case done, locked, failed(String) }
    private static let prompt = "Enter passphrase:"

    /// Runs `script` with `args`, then with what tells bsdtar the password. What bsdtar says comes on stdout.
    ///
    /// A password goes to bsdtar's stdin, where no other program can see it. bsdtar reads one there only when it has no
    /// terminal to ask on, which is so for a kelpd that launchd started.
    /// Limit: under a kelpd started from a terminal, the password is an argument, which the user's other programs can
    /// see while bsdtar runs.
    private static func run(
        _ script: String, _ args: [String], password: String?, id: String, _ downloads: HostFolders.Downloads
    ) throws -> Ended {
        let hasTerminal = Subprocess.terminal(getpid()) != nil
        let typed = hasTerminal ? nil : password.map { Data(($0 + "\n").utf8) }
        // With none known, a wrong one keeps bsdtar from asking on the terminal.
        let flags = hasTerminal ? ["--passphrase", password ?? " "] : []
        let asked = OSAllocatedUnfairLock(initialState: 0), answers = typed == nil ? 0 : 1
        defer { downloads.withLock { $0[id] = nil } }
        let result = try Subprocess.run(
            ["/bin/bash", "-c", script, "bash"] + args + flags, cwd: "/", env: env, stdin: typed,
            timeLimit: unpackTime, started: { pid in downloads.withLock { $0[id] = pid } },
            heard: { said in
                // With no right password it asks again, 10,000 times, which takes 15 seconds of a strong cipher.
                let times = asked.withLock { count -> Int in
                    count += said.ranges(of: Data(prompt.utf8)).count
                    return count
                }
                if times > answers, let pid = downloads.withLock({ $0[id] }) { Subprocess.stopTree(pid) }
            })
        if result.status == 0 { return .done }
        let said = String(decoding: result.stdout, as: UTF8.self).replacing(prompt, with: "")
        // ZIP's old cipher takes one wrong password in 256 for the right one, and then the file makes no sense.
        let isGarbled = (password != nil || hasTerminal) && said.contains(": ZIP ")
        if asked.withLock({ $0 }) > answers || isGarbled || said.localizedCaseInsensitiveContains("passphrase") {
            return .locked
        }
        let first = ProgramError.firstSentence(said.replacing("bsdtar: ", with: "")) ?? "it was stopped."
        return .failed(first.replacing(#/: (Unknown|Undefined) error: -?\d+$/#, with: ""))
    }

    /// Marks what came out of an archive as downloaded (`com.apple.quarantine`) when the archive is, so macOS checks an
    /// app in it before it first opens. bsdtar doesn't do it, as Finder does.
    private static func passOnQuarantine(from archive: String, to made: URL) {
        let name = "com.apple.quarantine", size = getxattr(archive, name, nil, 0, 0, 0)
        guard size > 0 else { return }
        var mark = [UInt8](repeating: 0, count: size)
        guard getxattr(archive, name, &mark, size, 0, 0) == size else { return }
        let inside = FileManager.default.enumerator(atPath: made.path)?.compactMap { $0 as? String } ?? []
        for path in [made.path] + inside.map({ made.path + "/" + $0 }) {
            guard setxattr(path, name, mark, size, 0, XATTR_NOFOLLOW) != 0, errno == EACCES else { continue }
            // A read-only file takes no mark until it can be written.
            var info = stat()
            guard lstat(path, &info) == 0 else { continue }
            chmod(path, info.st_mode | S_IWUSR)
            setxattr(path, name, mark, size, 0, XATTR_NOFOLLOW)
            chmod(path, info.st_mode)
        }
    }

    /// Removes what is left of an opening or an unpacking. What is in a folder the archive made read only can't be
    /// removed until the folder can be written in.
    private static func remove(_ left: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: left.path) else { return }
        Log.session.attempt("removing what an archive left") {
            do { try fm.removeItem(at: left) } catch {
                try Subprocess.output(["/bin/chmod", "-R", "u+rwX", left.path], cwd: "/")
                try fm.removeItem(at: left)
            }
        }
    }
}

extension FilesArchive: Handled {
    func handle(_ processes: SessionProcesses) throws -> Result { try ArchiveFiles.list(path) }
}
extension FilesArchiveOpen: Handled {
    func handle(_ processes: SessionProcesses) throws -> String? { try ArchiveFiles.open(self, processes.downloads) }
}
extension FilesArchiveUnpack: Handled {
    func handle(_ processes: SessionProcesses) throws -> String? { try ArchiveFiles.unpack(self, processes.downloads) }
}
extension FilesArchiveCancel: Handled {
    static var quick: Bool { true }
    func handle(_ processes: SessionProcesses) throws -> Done {
        if let pid = processes.downloads.withLock({ $0[id] }) { Subprocess.stopTree(pid) }
        return Done()
    }
}

extension Methods {
    static let archiveMethods: [any Answered.Type] = [
        FilesArchive.self, FilesArchiveOpen.self, FilesArchiveUnpack.self, FilesArchiveCancel.self
    ]
}
