import Foundation
import Network
import Testing
import os

/// The made-up OpenBot's door for programs on this Mac: a server of its own on 127.0.0.1 that answers as OpenBot's Local
/// scripts API does and writes down what it was asked, with the files that say where it is.
public final class StandInDoor: Sendable {
    private struct State {
        var asked: [String] = [], waits: [String: (kind: String, request: String)] = [:], refusal: (Int, String)?
        var meanwhile: (@Sendable () -> Void)?
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let server: NWListener, folder: URL, token = UUID().uuidString

    /// Opens it for `openbot`. It is closed with `close`, or when the test is over.
    public init(_ openbot: StandInOpenBot) async throws {
        let here = NWParameters.tcp
        here.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        server = try NWListener(using: here)
        folder = openbot.folder.appendingPathComponent("automation")
        server.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .global())
            self?.read(connection, Data())
        }
        server.start(queue: .global())
        try await waitFor { self.server.port.map { $0.rawValue != 0 } == true }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try token.write(to: folder.appendingPathComponent("token"), atomically: true, encoding: .utf8)
        try "http://127.0.0.1:\(server.port?.rawValue ?? 0)\n"
            .write(to: folder.appendingPathComponent("url"), atomically: true, encoding: .utf8)
    }
    deinit { server.cancel() }

    /// OpenBot quits, or crashes and leaves its files there.
    public func close(crash: Bool = false) throws {
        server.cancel()
        if !crash { try FileManager.default.removeItem(at: folder) }
    }

    /// What it was asked but for what the bots wait for, which is asked all the time: `POST ada/messages {"text":…}`.
    public var asked: [String] { state.withLock { $0.asked } }

    /// `bot` waits for the user: `request` is one of the `kind` ("prompts", "approvals", "browserTakeovers") as OpenBot
    /// gives it. nil: it doesn't wait.
    public func waits(_ bot: String, _ request: String?, _ kind: String = "prompts") {
        state.withLock { $0.waits[bot] = request.map { (kind, $0) } }
    }
    /// Every message and answer from now on is refused with this status and these words. nil: none is.
    public func refuse(_ status: Int?, _ words: String = "") {
        state.withLock { $0.refusal = status.map { ($0, words) } }
    }

    /// Does this once, while it is asked what a bot waits for.
    public func meanwhile(_ act: @escaping @Sendable () -> Void) { state.withLock { $0.meanwhile = act } }

    private func read(_ connection: NWConnection, _ had: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] more, _, over, _ in
            guard let self else { return connection.cancel() }
            let all = had + (more ?? Data())
            guard let end = all.range(of: Data("\r\n\r\n".utf8)) else {
                return over ? connection.cancel() : read(connection, all)
            }
            let head = String(decoding: all[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            func field(_ name: String) -> String? {
                head.first { $0.lowercased().hasPrefix(name + ": ") }.map { String($0.dropFirst(name.count + 2)) }
            }
            let body = all[end.upperBound...]
            guard body.count >= field("content-length").flatMap(Int.init) ?? 0 else { return read(connection, all) }
            let (status, said) =
                field("authorization") == "Bearer " + token
                ? answer(head[0], String(decoding: body, as: UTF8.self)) : (401, #"{"error":"wrong token"}"#)
            connection.send(
                content: Data(
                    ("HTTP/1.1 \(status) -\r\nContent-Type: application/json\r\nConnection: close\r\n"
                        + "Content-Length: \(said.utf8.count)\r\n\r\n" + said).utf8),
                completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    /// `line` is the request's first: "GET /v1/agents/ada/pending HTTP/1.1".
    private func answer(_ line: String, _ body: String) -> (Int, String) {
        let words = line.split(separator: " "), path = words[1].split(separator: "/").dropFirst(2).map(String.init)
        if path.last == "pending" { state.withLock { $0.meanwhile.take() }?() }
        return state.withLock { state in
            if path.last == "pending" {
                let wait = state.waits[path[0]], kinds = ["prompts", "approvals", "browserTakeovers"]
                let all = kinds.map { #""\#($0)":[\#(wait?.kind == $0 ? wait?.request ?? "" : "")]"# }
                return (200, "{\(all.joined(separator: ","))}")
            }
            state.asked.append("\(words[0]) \(path.joined(separator: "/")) \(body)")
            if let refusal = state.refusal { return (refusal.0, #"{"error":"\#(refusal.1)"}"#) }
            if path.last == "messages" {
                return (202, #"{"messageId":"m","deliveries":[{"id":"d\#(state.asked.count)","status":"queued"}]}"#)
            }
            if ["answer", "respond"].contains(path.last) {
                guard state.waits.removeValue(forKey: path[0]) != nil else { return (409, #"{"error":"expired"}"#) }
            }
            return (200, #"{"ok":true}"#)
        }
    }
}
