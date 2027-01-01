import Core
import CorePasswords
import Foundation
import os

/// What an app registered for its browser extension: a file in a browser's folder.
struct NativeHost: Decodable {
    var name: String, path: String
    var allowedOrigins: [String]?, allowedExtensions: [String]?

    enum CodingKeys: String, CodingKey {
        case name, path
        case allowedOrigins = "allowed_origins", allowedExtensions = "allowed_extensions"
    }

    /// Where the browsers whose extensions run in Kelp have theirs. An app doesn't know Kelp.
    static let folders: [URL] = {
        let own = NSHomeDirectory() + "/Library/Application Support/"
        let browsers = [
            "Google/Chrome", "Chromium", "Dia/User Data", "Arc/User Data", "BraveSoftware/Brave-Browser",
            "Microsoft Edge", "Vivaldi", "Mozilla"
        ]
        let shared = ["Google/Chrome", "Microsoft/Edge", "Application Support/Chromium", "Application Support/Mozilla"]
        return (browsers.map { own + $0 } + shared.map { "/Library/" + $0 })
            .map { URL(fileURLWithPath: $0 + "/NativeMessagingHosts") }
    }()

    /// The helper of this name that lets `caller` in, and the file that says so.
    static func find(_ name: String, for caller: String, in folders: [URL]) -> (host: NativeHost, file: URL)? {
        guard !caller.isEmpty, name.wholeMatch(of: #/[a-z0-9_]+(\.[a-z0-9_]+)*/#) != nil else { return nil }
        for file in folders.map({ $0.appendingPathComponent(name + ".json") }) {
            guard let data = FileManager.default.contents(atPath: file.path),
                let host = Log.rpc.attempt(
                    "reading \(file.path)", { try JSONDecoder().decode(NativeHost.self, from: data) }),
                host.name == name, host.path.hasPrefix("/"),
                ((host.allowedOrigins ?? []) + (host.allowedExtensions ?? [])).contains(caller)
            else { continue }
            return (host, file)
        }
        return nil
    }
}

/// The helpers one window runs. They end with its connection.
final class NativeHosts: Sendable {
    static let refusal = "Only Kelp's window talks to an extension's app."
    private struct State { var running: [String: NativeHostRun] = [:], over = false }
    private let state = OSAllocatedUnfairLock(initialState: State())

    func open(
        _ call: NativeHostOpen, in folders: [URL], tell: @escaping @Sendable (NativeHostEvent) -> Void
    ) throws {
        guard let (host, file) = NativeHost.find(call.name, for: call.caller, in: folders) else {
            throw RPCError.invalidParams("Specified native messaging host not found.")   // Chrome's words
        }
        // Chrome's helpers are told who calls; Firefox's get the file first.
        let chromes = call.caller.hasPrefix("chrome-extension://")
        let run = try NativeHostRun(host.path, chromes ? [call.caller] : [file.path, call.caller])
        let over = state.withLock { state in
            if !state.over { state.running[call.id] = run }
            return state.over
        }
        if over { return run.end() }   // the window hung up meanwhile
        run.read { [weak self] message in
            if message == nil { self?.close(call.id) }
            tell(NativeHostEvent(id: call.id, message: message))
        }
    }

    func send(_ call: NativeHostSend) throws {
        guard let run = state.withLock({ $0.running[call.id] }) else {
            throw RPCError.invalidParams("Native host has exited.")
        }
        run.send(Data(call.message.utf8))
    }

    func close(_ id: String) { state.withLock { $0.running.removeValue(forKey: id) }?.stop() }
    func endAll() {
        let all = state.withLock { state in
            defer { state = State(over: true) }
            return Array(state.running.values)
        }
        all.forEach { $0.end() }
    }
}

/// One helper's process. It talks in messages both ways: the length in four bytes, then the JSON.
final class NativeHostRun: @unchecked Sendable {   // Process and Pipe aren't Sendable; nothing changes once it runs
    private let process = Process(), to = Pipe(), from = Pipe()
    /// Writes in order and off the caller's thread, because a helper may stop reading.
    private let writes = DispatchQueue(label: "kelp.native-host.stdin")

    init(_ path: String, _ arguments: [String]) throws {
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.filter { key, _ in
            !PTY.scrubbed.contains { key.hasPrefix($0) }
        }
        (process.standardInput, process.standardOutput) = (to, from)
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    /// Gives each message to `heard`, and nil at the end. It has a thread of its own, since it waits all the time.
    func read(_ heard: @escaping @Sendable (String?) -> Void) {
        Thread.detachNewThread { [from] in
            while let message = Self.next(from.fileHandleForReading) { heard(message) }
            heard(nil)
        }
    }
    /// The most a helper may say at once, as in Chrome.
    private static let limit = 1 << 20
    private static func next(_ read: FileHandle) -> String? {
        Log.rpc.attempt("reading from an extension's app") { () -> String? in
            guard let head = try read.read(upToCount: 4), head.count == 4 else { return nil }
            let count = Int(head.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
            guard count > 0, count <= limit, let body = try read.read(upToCount: count), body.count == count
            else { return nil }
            return String(data: body, encoding: .utf8)
        } ?? nil
    }

    func send(_ body: Data) {
        let head = withUnsafeBytes(of: UInt32(body.count)) { Data($0) }
        writes.async { [to] in
            Log.rpc.attempt("writing to an extension's app") {
                try to.fileHandleForWriting.write(contentsOf: head + body)
            }
        }
    }

    /// Lets it read what it was sent: a helper ends when nothing more can come. One that doesn't is ended, as in
    /// Chrome.
    func stop() {
        writes.async { [to] in
            Log.rpc.attempt("closing an extension's app") { try to.fileHandleForWriting.close() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { self.end() }
    }
    func end() { if process.isRunning { process.terminate() } }
}

extension Clients {
    /// The helpers of the window that calls.
    fileprivate func helpers(_ conn: Int) throws -> NativeHosts {
        guard let connection = connection(conn) else { throw RPCError.internalError("The window hung up.") }
        return connection.helpers
    }
}
extension NativeHostOpen: Handled {
    var fence: Fence { Fence(onlyFromKelp: NativeHosts.refusal) }
    func handle(_ clients: Clients, conn: Int) throws -> Done {
        try clients.helpers(conn).open(self, in: clients.helperFolders) { clients.notify($0, to: [conn]) }
        return Done()
    }
}
extension NativeHostSend: Handled {
    static var quick: Bool { true }
    var fence: Fence { Fence(onlyFromKelp: NativeHosts.refusal) }
    func handle(_ clients: Clients, conn: Int) throws -> Done {
        try clients.helpers(conn).send(self)
        return Done()
    }
}
extension NativeHostClose: Handled {
    static var quick: Bool { true }
    var fence: Fence { Fence(onlyFromKelp: NativeHosts.refusal) }
    func handle(_ clients: Clients, conn: Int) throws -> Done {
        try clients.helpers(conn).close(id)
        return Done()
    }
}
extension Methods {
    static let nativeHostMethods: [any Answered.Type] = [
        NativeHostOpen.self, NativeHostSend.self, NativeHostClose.self
    ]
}
