import Core
import Darwin
import Foundation

extension DaemonDiskAccess: Handled {
    /// A refused open answers at once, and asks nobody anything.
    func handle(_: NoService) throws -> Result { DiskAccess.read() }
}

/// Whether macOS lets kelpd into the folders it protects (Mail, Messages, other apps' data), and which app it asks
/// about: macOS gives privacy permissions to the app it holds responsible for a process.
enum DiskAccess {
    private typealias Responsible = @convention(c) (pid_t) -> pid_t
    /// A libSystem function missing from its headers: the process macOS holds responsible for another (`Usage`).
    private static let responsible = dlsym(dlopen(nil, RTLD_NOW), "responsibility_get_pid_responsible_for_pid")
        .map { unsafeBitCast($0, to: Responsible.self) }
    /// macOS's own list of privacy permissions, which only Full Disk Access opens. Full Disk Access is never asked
    /// for, so a refused open shows nobody a question.
    static let probe = "/Library/Application Support/com.apple.TCC/TCC.db"

    static func read(probe: String = probe) -> DaemonDiskAccess.Result {
        let me = getpid(), holder = responsible?(me) ?? me
        let path = Unix.executable(holder > 0 ? holder : me) ?? Bundle.main.executablePath ?? "kelpd"
        return DaemonDiskAccess.Result(app: app(of: path), granted: opens(probe))
    }

    /// Whether `path` opens for reading. Only a refusal says no: a file that isn't there says nothing of the access.
    static func opens(_ path: String) -> Bool {
        let fd = open(path, O_RDONLY)
        guard fd < 0 else {
            close(fd)
            return true
        }
        return ![EPERM, EACCES].contains(errno)
    }

    /// The name the Full Disk Access list shows for the program at `path`: its app's, when it is that app's own
    /// program (Kelp for Kelp.app/Contents/MacOS/KelpApp), and otherwise its own (kelpd, signed on its own inside
    /// Kelp.app).
    static func app(of path: String) -> String {
        let program = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        let bundle = program.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard bundle.pathExtension == "app",
            Bundle(url: bundle)?.executableURL?.resolvingSymlinksInPath() == program
        else { return program.lastPathComponent }
        return bundle.deletingPathExtension().lastPathComponent
    }
}
