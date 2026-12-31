import Core
import Foundation
import os

/// One run of the editor's bridge (`open-artifacts harness --stdio`): JSON-RPC both ways, an object a line. The bridge
/// starts the editor's server, or joins the one that runs. It ends when its input ends, and the server a minute after
/// nothing is connected to it.
final class PageEditorBridge: Sendable {
    private struct State {
        var next = 1, ended = false
        var waiting: [Int: CheckedContinuation<JSONValue, Error>] = [:]
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let process = Process()
    private let input = Pipe(), output = Pipe()
    /// Writes in order and off the caller's thread, which a bridge that stops reading must not hold.
    private let writes = DispatchQueue(label: "kelp.pageEditor.stdin")
    /// What the editor asks of Kelp, answered at once; and the end of the bridge, however it comes.
    private let asked: @Sendable (String, JSONValue) -> JSONValue, ended: @Sendable () -> Void

    /// `argv` is the whole command, and `env` its whole environment.
    init(
        _ argv: [String], cwd: String, env: [String: String],
        asked: @escaping @Sendable (String, JSONValue) -> JSONValue, ended: @escaping @Sendable () -> Void
    ) throws {
        self.asked = asked
        self.ended = ended
        process.executableURL = URL(fileURLWithPath: argv[0])
        process.arguments = Array(argv.dropFirst())
        process.environment = env
        process.currentDirectoryURL = URL(fileURLWithPath: cwd)
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice   // the editor keeps a log of its own
        try process.run()
        // A write to a dead bridge fails alone.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let reading = output.fileHandleForReading
        Thread.detachNewThread { [weak self] in
            var left = Data(), buffer = [UInt8](repeating: 0, count: 1 << 16)
            while case let count = read(reading.fileDescriptor, &buffer, buffer.count),
                count > 0 || (count < 0 && errno == EINTR)
            {
                guard count > 0 else { continue }
                left.append(contentsOf: buffer[0..<count])
                while let end = left.firstIndex(of: 0x0A) {
                    self?.heard(Data(left[left.startIndex..<end]))
                    left = Data(left[(end + 1)...])
                }
            }
            withExtendedLifetime(reading) { self?.finish() }
        }
    }
    deinit { stop() }

    var isRunning: Bool { state.withLock { !$0.ended } }

    /// Ends the bridge. With `now` it is gone before this returns, for a kelpd about to exit.
    func stop(now: Bool = false) {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        // Only the bridge: the server it started leaves by itself, and saves what it holds first.
        kill(pid, SIGTERM)
        if now { process.waitUntilExit() }
    }

    func call(_ method: String, _ params: JSONValue, within limit: Duration = .seconds(30)) async throws -> JSONValue {
        try await withCheckedThrowingContinuation { continuation in
            let id = state.withLock { state -> Int? in
                guard !state.ended else { return nil }
                defer { state.next += 1 }
                state.waiting[state.next] = continuation
                return state.next
            }
            guard let id else { return continuation.resume(throwing: Self.gone) }
            write(["jsonrpc": "2.0", "id": .int(id), "method": .string(method), "params": params])
            Task { [weak self] in
                try await Task.sleep(for: limit)
                self?.state.withLock { $0.waiting.removeValue(forKey: id) }?.resume(throwing: Self.gone)
            }
        }
    }
    private static let gone = RPCError.internalError(String(localized: "The page editor stopped answering."))

    private func write(_ message: [String: JSONValue]) {
        let handle = input.fileHandleForWriting   // not self: a blocked write mustn't keep the bridge
        writes.async {
            Log.rpc.attempt("writing to the page editor") {
                try handle.write(contentsOf: try JSONEncoder().encode(JSONValue.object(message)) + [0x0A])
            }
        }
    }

    private func heard(_ line: Data) {
        let read = Log.rpc.attempt("reading the page editor") { try JSONDecoder().decode(JSONValue.self, from: line) }
        guard let message = read else { return }
        if let method = message["method"]?.string {
            let answer = asked(method, message["params"] ?? .null)
            if let id = message["id"], id != .null { write(["jsonrpc": "2.0", "id": id, "result": answer]) }
            return
        }
        guard let id = message["id"]?.int else { return }
        let waiting = state.withLock { $0.waiting.removeValue(forKey: id) }
        if let error = message["error"], error != .null {
            waiting?.resume(throwing: RPCError.internalError(error["message"]?.string ?? "page editor: error"))
        } else {
            waiting?.resume(returning: message["result"] ?? .null)
        }
    }

    private func finish() {
        let left = state.withLock { state in
            state.ended = true
            defer { state.waiting = [:] }
            return state.waiting
        }
        left.values.forEach { $0.resume(throwing: Self.gone) }
        ended()
    }
}
