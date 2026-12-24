import Core
import Foundation

/// Kelp's own program with no window (`KelpApp --service`): launchd runs it, and it runs kelpd.
///
/// A kelpd the app starts itself is in the app's process group for macOS, and a Force Quit from the Dock ends that
/// whole group: a Kelp that hung took every agent along. Under launchd kelpd has a group of its own. It runs under
/// Kelp's program, not by itself, because macOS gives folder access to the program it holds responsible: that stays
/// Kelp.
enum ServiceHost {
    private static let flag = "--service"
    static var isAsked: Bool { CommandLine.arguments.contains(flag) }

    /// Runs kelpd until it ends, and then ends as it did.
    static func run() -> Never {
        let kelpd = Process()
        kelpd.executableURL = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("kelpd")
        signal(SIGTERM, SIG_IGN)   // launchd's word to stop, passed on: kelpd puts its agents away first
        let stop = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
        stop.setEventHandler { kelpd.terminate() }
        do { try kelpd.run() } catch {
            NSLog("Kelp: the background service couldn't start: \(error)")
            exit(1)
        }
        stop.resume()
        kelpd.waitUntilExit()
        exit(kelpd.terminationStatus)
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
