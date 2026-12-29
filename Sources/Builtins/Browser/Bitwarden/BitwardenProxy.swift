import Core
import Foundation
import KelpKit
import Network
import os

/// Makes the connections of Bitwarden's tool. On its own the tool gives each address of a server 250 ms, as Node does,
/// and behind a slow VPN it ran out of addresses and said nothing about why. macOS keeps trying them side by side.
/// Only this Mac reaches it, and only with the key the tool was given. It passes bytes on: they are encrypted between
/// the tool and its server.
final class BitwardenProxy: Sendable {
    /// What the tool takes as its `https_proxy`.
    let address: String
    private let listener: NWListener

    static func start() async throws -> BitwardenProxy {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters), login = "kelp:\(UUID().uuidString)"
        let queue = DispatchQueue(label: "dev.kelp.bitwarden-proxy")
        let key = "Basic " + Data(login.utf8).base64EncodedString()
        listener.newConnectionHandler = { tool in
            tool.start(queue: queue)
            Self.read(tool, Data(), key, queue)
        }
        let port = try await withCheckedThrowingContinuation { (ready: CheckedContinuation<UInt16, any Error>) in
            listener.stateUpdateHandler = { [weak listener] state in
                switch state {
                case .ready: ready.resume(returning: listener?.port?.rawValue ?? 0)
                case .waiting(let error), .failed(let error): ready.resume(throwing: error)
                default: return
                }
                listener?.stateUpdateHandler = nil   // answered once
            }
            listener.start(queue: queue)
        }
        return BitwardenProxy(address: "http://\(login)@127.0.0.1:\(port)", listener)
    }

    private init(address: String, _ listener: NWListener) { (self.address, self.listener) = (address, listener) }
    deinit { stop() }

    func stop() { listener.cancel() }

    /// Reads what the tool asks for: "CONNECT vault.bitwarden.com:443". It sends nothing more until it is answered.
    private static func read(_ tool: NWConnection, _ got: Data, _ key: String, _ queue: DispatchQueue) {
        let most = 8 << 10
        tool.receive(minimumIncompleteLength: 1, maximumLength: most) { data, _, done, error in
            let all = got + (data ?? Data()), whole = all.suffix(4) == Data("\r\n\r\n".utf8)
            guard whole || done || error != nil || all.count >= most else { return read(tool, all, key, queue) }
            guard whole, let server = server(in: all, key) else { return tool.cancel() }
            connect(tool, to: server, queue)
        }
    }

    /// The server a request asks for, or nil when it isn't one of the tool's.
    private static func server(in request: Data, _ key: String) -> NWEndpoint? {
        let lines = String(decoding: request, as: UTF8.self).components(separatedBy: "\r\n")
        let asked = lines[0].split(separator: " ")
        guard asked.count == 3, asked[0] == "CONNECT", let colon = asked[1].lastIndex(of: ":"),
            let port = NWEndpoint.Port(String(asked[1][asked[1].index(after: colon)...])),
            lines.contains(where: {
                let header = $0.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                return header.count == 2 && header[0].lowercased() == "proxy-authorization"
                    && header[1] == key
            })
        else { return nil }
        let host = asked[1][..<colon].trimmingCharacters(in: ["[", "]"])
        return .hostPort(host: NWEndpoint.Host(host), port: port)
    }

    private static func connect(_ tool: NWConnection, to server: NWEndpoint, _ queue: DispatchQueue) {
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 20
        let line = NWConnection(to: server, using: NWParameters(tls: nil, tcp: tcp))
        line.stateUpdateHandler = { [weak line] state in
            guard let line else { return }
            switch state {
            case .ready:
                line.stateUpdateHandler = nil
                tool.send(content: Data("HTTP/1.1 200 OK\r\n\r\n".utf8), completion: .idempotent)
                pass(tool, line)
                pass(line, tool)
            case .waiting(let error), .failed(let error):
                line.stateUpdateHandler = nil
                Logger.kelp("browser").error("connecting Bitwarden's tool to \(server.debugDescription): \(error)")
                line.cancel()
                tool.cancel()
            default: break
            }
        }
        line.start(queue: queue)
    }

    private static func pass(_ from: NWConnection, _ to: NWConnection) {
        from.receive(minimumIncompleteLength: 1, maximumLength: 64 << 10) { data, _, done, error in
            to.send(
                content: data,
                completion: .contentProcessed { failed in
                    guard done || error != nil || failed != nil else { return pass(from, to) }
                    from.cancel()
                    to.cancel()
                })
        }
    }
}
