import Core
import Foundation
import Security
import TestSupport
import Testing

@testable import AppTestKit
@_spi(Window) @testable import KelpKit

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

    /// An update puts a new app in the old one's place and deletes the old one. The program above kelpd goes on as the new
    /// one, so macOS can check it again, and kelpd and its agents don't notice.
    @Test func theHostMovesOnToAnUpdate() async throws {
        let kelp = try #require(ProcessInfo.processInfo.environment["KELP_TRAMPOLINE"])
        let built = URL(fileURLWithPath: kelp).deletingLastPathComponent(), files = FileManager.default
        let app = tmp(), old = app.appendingPathExtension("old"), new = app.appendingPathExtension("new"), home = tmp()
        func install(_ folder: URL) throws {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            for name in ["KelpApp", "kelpd"] {
                try files.copyItem(at: built.appendingPathComponent(name), to: folder.appendingPathComponent(name))
            }
            try files.createSymbolicLink(
                at: folder.appendingPathComponent("Sparkle.framework"),
                withDestinationURL: built.appendingPathComponent("Sparkle.framework"))
        }
        try install(app)
        try install(new)
        let host = Process()
        host.executableURL = app.appendingPathComponent("KelpApp")
        host.arguments = ["--service"]
        host.environment = ProcessInfo.processInfo.environment.merging(["KELP_HOME": home.path]) { $1 }
        try host.run()
        defer { if host.isRunning { kill(host.processIdentifier, SIGKILL) } }
        let socket = home.appendingPathComponent("kelp.sock").path
        #expect(try await waitFor { (try? RPCClient(socket: socket)) != nil })
        let daemon = try #require(try RPCClient(socket: socket).daemonPID)
        #expect(Self.macOSCanCheck(host.processIdentifier))

        try files.moveItem(at: app, to: old)
        try files.moveItem(at: new, to: app)
        try files.removeItem(at: old)
        #expect(try await waitFor { Self.macOSCanCheck(host.processIdentifier) })
        #expect(try RPCClient(socket: socket).daemonPID == daemon)
        #expect(Subprocess.parent(daemon) == host.processIdentifier)

        // A stop is still passed on, once the new program has started.
        #expect(
            try await waitFor {
                if host.isRunning { kill(host.processIdentifier, SIGTERM) }
                return !host.isRunning
            })
        #expect(Subprocess.parent(daemon) == nil)
        #expect(host.terminationStatus == 0)
    }
    /// What macOS does before it gives a program what the user allowed it.
    private static func macOSCanCheck(_ pid: pid_t) -> Bool {
        var code: SecCode?
        let which = [kSecGuestAttributePid: pid] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, which, [], &code) == errSecSuccess, let code else { return false }
        return SecCodeCheckValidity(code, [], nil) == errSecSuccess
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
