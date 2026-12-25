import Core
import Foundation
import TestSupport
import Testing

@testable import KelpKit

/// kelpd outside the app's process group (`ServiceHost`). That launchd starts it and a Force Quit leaves it alone can only
/// be seen with a bundled app: `make dev`.
struct ServiceHostTests {
    /// The program that stays above kelpd passes a stop on, and ends once kelpd did: launchd then lists the job as over.
    @Test(arguments: [true, false]) func theHostLastsAsLongAsItsDaemon(stopsTheHost: Bool) async throws {
        let kelp = try #require(ProcessInfo.processInfo.environment["KELP_TRAMPOLINE"])
        let home = tmp(), host = Process()
        host.executableURL = URL(fileURLWithPath: kelp).deletingLastPathComponent().appendingPathComponent("KelpApp")
        host.arguments = ["--service"]
        host.environment = ProcessInfo.processInfo.environment.merging(["KELP_HOME": home.path]) { $1 }
        try host.run()
        defer { if host.isRunning { kill(host.processIdentifier, SIGKILL) } }
        let socket = home.appendingPathComponent("kelp.sock").path
        #expect(try await waitFor { (try? RPCClient(socket: socket)) != nil })
        let daemon = try #require(try RPCClient(socket: socket).daemonPID)
        #expect(Subprocess.parent(daemon) == host.processIdentifier)
        kill(stopsTheHost ? host.processIdentifier : daemon, SIGTERM)
        #expect(try await waitFor { !host.isRunning })
        #expect(Subprocess.parent(daemon) == nil)
        #expect(host.terminationStatus == 0)
    }

    /// The job names Kelp's own program and this app's home, which launchd's environment doesn't have.
    @Test func theJobRunsKelpsProgramOnItsHome() throws {
        let job = ServiceHost.job(
            label: "dev.kelp.kelpd.service", program: "/Applications/Kelp.app/Contents/MacOS/KelpApp",
            home: URL(fileURLWithPath: "/Users/me/.kelp"))
        let plist = try PropertyListSerialization.propertyList(from: PropertyListEncoder().encode(job), format: nil)
        #expect(
            plist as? NSDictionary == [
                "Label": "dev.kelp.kelpd.service", "RunAtLoad": true, "ProcessType": "Interactive",
                "ProgramArguments": ["/Applications/Kelp.app/Contents/MacOS/KelpApp", "--service"],
                "EnvironmentVariables": ["KELP_HOME": "/Users/me/.kelp"]
            ])
    }

    /// A test, a snapshot or a build run from its folder never adds a job to the user's launchd.
    @Test func onlyABundledAppAsksLaunchd() async { #expect(await !ServiceHost.start()) }
}
