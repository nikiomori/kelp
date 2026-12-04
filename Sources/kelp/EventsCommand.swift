import Core
import Foundation

extension Main {
    /// `events [--session id] [--json]`: the daemon's events as they come, a line each, for a script to follow. It only
    /// listens, so nothing wakes or changes. Limit: it ends when the connection does (an update of the service), and
    /// a script that wants more starts it again.
    static func events(_ c: RPCClient) async throws {
        let json = has("--json")
        var target = flag("--session")
        if let named = target { target = try await session(c, named) }
        let only = target
        let lines = AsyncStream<String> { out in
            c.onNotification = { name, params in
                guard only == nil || about(name, params) == only else { return }
                out.yield(json ? line(.object(["event": .string(name), "params": params])) : "\(name) \(line(params))")
            }
            c.onClose = { out.finish() }
        }
        _ = try await c.call(ClientEvents(events: true))   // from now on this connection hears them
        for await text in lines {
            print(text)
            if fflush(stdout) != 0 { return }   // the reader went away (`| head -1`)
        }
        fail("Kelp's service closed the connection")
    }

    /// The session an event is about: its `session`, or a session's own record (`event.session`).
    static func about(_ name: String, _ params: JSONValue) -> String? {
        params["session"]?.string ?? (name == Session.name ? params["id"]?.string : nil)
    }
}
