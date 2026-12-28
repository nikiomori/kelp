import Core
import Foundation

/// Kelp's end of a private socket to a running `bw serve`, which speaks HTTP over it. Nothing listens on a port, so no
/// other program can ask it anything, and the tool ends when this end closes.
final class BitwardenLine: Sendable {
    /// The tool is gone or doesn't answer: Bitwarden has to be opened again.
    struct Gone: Error {}
    /// The tool's own words, such as "Invalid master password.".
    struct Said: LocalizedError {
        let errorDescription: String?
    }

    private let socket: Int32, queue = DispatchQueue(label: "bitwarden")

    /// Takes over `socket`. An answer that takes longer than `patience` counts as none.
    init(_ socket: Int32, patience: Int = 40) {
        self.socket = socket
        var on: Int32 = 1, time = timeval(tv_sec: patience, tv_usec: 0)
        setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout.size(ofValue: on)))
        setsockopt(socket, SOL_SOCKET, SO_RCVTIMEO, &time, socklen_t(MemoryLayout.size(ofValue: time)))
    }
    deinit { close(socket) }

    /// Asks one thing at a time, in order, and returns the answer's `data`.
    func request(_ method: String, _ path: String, _ body: JSONValue? = nil) async throws -> JSONValue {
        try await withCheckedThrowingContinuation { answer in
            queue.async { answer.resume(with: Result { try self.ask(method, path, body) }) }
        }
    }

    private func ask(_ method: String, _ path: String, _ body: JSONValue?) throws -> JSONValue {
        let content = try body.map { try JSONEncoder().encode($0) } ?? Data()
        let head =
            "\(method) \(path) HTTP/1.1\r\nHost: localhost:8087\r\nContent-Type: application/json\r\n"
            + "Content-Length: \(content.count)\r\n\r\n"
        try send(Data(head.utf8) + content)
        var got = Data()
        while true {
            if let answer = try Self.body(of: got) {
                let said = try JSONDecoder().decode(JSONValue.self, from: answer)
                guard said["success"]?.bool == true else {
                    throw Said(errorDescription: said["message"]?.string)
                }
                return said["data"] ?? .null
            }
            got += try receive()
        }
    }

    /// The body of an HTTP answer, once all of it is there.
    static func body(of answer: Data) throws -> Data? {
        guard let split = answer.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: answer[..<split.lowerBound], as: UTF8.self)
        guard let length = head.firstMatch(of: /(?i)\r\ncontent-length: *(\d+)/).flatMap({ Int($0.1) }) else {
            throw Gone()
        }
        let body = answer[split.upperBound...]
        return body.count >= length ? Data(body.prefix(length)) : nil
    }

    private func send(_ data: Data) throws {
        var rest = data[...]
        while !rest.isEmpty {
            let sent = rest.withUnsafeBytes { write(socket, $0.baseAddress, $0.count) }
            guard sent > 0 else { throw Gone() }
            rest = rest.dropFirst(sent)
        }
    }

    private func receive() throws -> Data {
        var bytes = [UInt8](repeating: 0, count: 65_536)
        let count = read(socket, &bytes, bytes.count)
        guard count > 0 else { throw Gone() }
        return Data(bytes[..<count])
    }
}
