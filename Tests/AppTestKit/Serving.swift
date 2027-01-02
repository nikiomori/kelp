import Foundation
import Network
import TestSupport
import Testing

@_spi(Window) @testable import KelpKit

func http(_ body: String, status: String = "200 OK", more: String = "") -> String {
    "HTTP/1.1 \(status)\r\nContent-Type: text/html\r\nContent-Length: \(body.utf8.count)\r\n\(more)"
        + "Connection: close\r\n\r\n"
        + body
}

/// A server on this Mac that answers each path with what `reply` says for the request. An answer to a path in `slow`
/// never ends.
func serving(slow: String? = nil, _ reply: @escaping @Sendable (String) -> String) async throws -> (NWListener, String)
{
    let server = try NWListener(using: .tcp, on: .any)
    server.newConnectionHandler = { connection in
        connection.start(queue: .global())
        connection.receive(minimumIncompleteLength: 1, maximumLength: 10_000) { data, _, _, _ in
            let asked = String(decoding: data ?? Data(), as: UTF8.self), ends = slow.map(asked.contains) != true
            connection.send(
                content: Data(reply(asked).utf8),
                completion: .contentProcessed { _ in if ends { connection.cancel() } })
        }
    }
    server.start(queue: .global())
    #expect(try await waitFor { server.port.map { $0.rawValue != 0 } == true })
    return (server, "http://localhost:\(try #require(server.port).rawValue)")
}

/// A site of its own on this Mac: a port is one. It answers every address with `html`.
func served(_ html: String) async throws -> (server: NWListener, address: String) {
    let server = try NWListener(using: .tcp, on: .any)
    server.newConnectionHandler = { connection in
        connection.start(queue: .global())
        connection.receive(minimumIncompleteLength: 1, maximumLength: 10_000) { _, _, _, _ in
            let head = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: \(html.utf8.count)\r\n"
            connection.send(
                content: Data((head + "Connection: close\r\n\r\n" + html).utf8),
                completion: .contentProcessed { _ in connection.cancel() })
        }
    }
    server.start(queue: .global())
    #expect(try await waitFor { server.port.map { $0.rawValue != 0 } == true })
    return (server, "localhost:\(try #require(server.port).rawValue)")
}

/// Runs `sql` on the SQLite file at `path` through sqlite3, as the statements would run, and returns what it printed.
func run(_ path: String, _ sql: String) throws -> String {
    let sqlite = Process(), out = Pipe()
    sqlite.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
    sqlite.arguments = [path, sql]
    sqlite.standardOutput = out
    try sqlite.run()
    sqlite.waitUntilExit()
    return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)
}
