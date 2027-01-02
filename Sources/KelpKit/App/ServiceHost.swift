import Core
import Foundation

/// Kelp's own program with no window (`KelpApp --service`): launchd runs it, and it runs kelpd.
///
/// A kelpd the app starts itself is in the app's process group for macOS, and a Force Quit from the Dock ends that
/// whole group: a Kelp that hung took every agent along. Under launchd kelpd has a group of its own. It runs under
/// Kelp's program, not by itself, because macOS gives folder access to the program it holds responsible: that stays
/// Kelp.
@_spi(Window) public enum ServiceHost {
    private static let flag = "--service"
    package static var isAsked: Bool { CommandLine.arguments.contains(flag) }

    /// Runs kelpd until it ends, and then ends as it did. Past an update it goes on with the kelpd it had (`moveOn`).
    package static func run() -> Never {
        signal(SIGTERM, SIG_IGN)   // launchd's word to stop, passed on: kelpd puts its agents away first
        let started = Process(), kept = CommandLine.arguments.firstIndex(of: keeping)
        if kept == nil {
            started.executableURL = Bundle.main.executableURL?.deletingLastPathComponent()
                .appendingPathComponent("kelpd")
            do { try started.run() } catch {
                NSLog("Kelp: the background service couldn't start: \(error)")
                exit(1)
            }
        }
        let kelpd = kept.flatMap { pid_t(CommandLine.arguments[$0 + 1]) } ?? started.processIdentifier
        let stop = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
        stop.setEventHandler { kill(kelpd, SIGTERM) }
        stop.resume()
        let ended = withExtendedLifetime((stop, moveOn(with: kelpd))) {
            guard kept != nil else {
                started.waitUntilExit()
                return started.terminationStatus
            }
            var status: Int32 = 0
            while waitpid(kelpd, &status, 0) < 0 && errno == EINTR {}
            return status & 0x7F == 0 ? status >> 8 & 0xFF : 1
        }
        exit(ended)
    }
    private static let keeping = "--keeping"

    /// Once an update has removed this program's file, runs the new one in this same process: kelpd stays its child,
    /// and the agents don't notice. macOS can't check a program whose file is gone, and would refuse everything that
    /// runs under this one what the user allowed Kelp: their folders, another app.
    /// Limit: launchd's word to stop is lost in the moment the new program takes to start.
    private static func moveOn(with kelpd: pid_t) -> DispatchSourceFileSystemObject? {
        guard let program = Bundle.main.executableURL else { return nil }
        let file = open(program.path, O_EVTONLY | O_CLOEXEC)
        guard file >= 0 else { return nil }
        let gone = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: file, eventMask: .delete, queue: .global())
        gone.setEventHandler {
            // The new one can still be on its way, copied in file by file. After 5 minutes Kelp was removed.
            var seconds = 0
            while !isWhole(program) {
                guard seconds < 300 else { return }
                sleep(1)
                seconds += 1
            }
            var none = sigset_t()
            sigemptyset(&none)
            // This queue's thread holds signals back, and the new program would start that way.
            pthread_sigmask(SIG_SETMASK, &none, nil)
            let arguments = [program.path, flag, keeping, String(kelpd)].map { strdup($0) } + [nil]
            execv(program.path, arguments)
            NSLog("Kelp: the background service couldn't move on to the update: \(String(cString: strerror(errno)))")
        }
        gone.resume()
        return gone
    }

    /// Whether the app is all there: its signature covers each of its files.
    private static func isWhole(_ program: URL) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(program as CFURL, [], &code) == errSecSuccess, let code else { return false }
        return SecStaticCodeCheckValidity(code, [], nil) == errSecSuccess
    }

    /// Has launchd start it. False when it can't, and then the app starts kelpd itself: outside a bundle, or when the
    /// user turned Kelp off in Login Items, as they don't want it to stay.
    ///
    /// The job is one of its own, for this login. The Login Items entry has one too, but macOS holds that to the exact
    /// build first registered, and refuses to start it after an update.
    static func start() async -> Bool {
        guard BackgroundItem.bundled, let program = Bundle.main.executablePath, await !BackgroundItem.blocked else {
            return false
        }
        let label = BackgroundItem.label + ".service"
        let job = job(label: label, program: program, home: Paths.root)
        return await Task.detached(priority: .userInitiated) { () -> Bool in
            let domain = "gui/\(getuid())"
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(label + ".plist")
            do {
                try PropertyListEncoder().encode(job).write(to: file)
                _ = try launchctl("bootout", domain + "/" + label)   // the last one, which stays listed once it ended
                // On a restart the last kelpd may still be putting its agents away (up to 3 s). launchd takes no new
                // job until it's gone, and one the app started instead would end with the app.
                for _ in 0..<20 {
                    if try launchctl("bootstrap", domain, file.path) == 0 { return true }
                    try await Task.sleep(for: .milliseconds(250))
                }
                return false
            } catch {
                NSLog("Kelp: launchd wasn't asked for the background service: \(error)")
                return false
            }
        }.value
    }

    /// What launchd is told of a job, under its own names.
    struct Job: Codable, Equatable {
        var Label: String, ProgramArguments: [String], EnvironmentVariables: [String: String]
        var RunAtLoad = true, ProcessType = "Interactive"   // agents aren't held back as background work
    }
    static func job(label: String, program: String, home: URL) -> Job {
        Job(Label: label, ProgramArguments: [program, flag], EnvironmentVariables: ["KELP_HOME": home.path])
    }

    private static func launchctl(_ arguments: String...) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }
}
