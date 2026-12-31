import Foundation

/// JSON-RPC 2.0 messages, sent one per line over a Unix socket.
public struct RPCRequest: Codable, Sendable {
    public var jsonrpc = "2.0"
    public var id: Int?
    public var method: String
    public var params: JSONValue?
    public init(id: Int?, method: String, params: JSONValue? = nil) {
        self.id = id
        self.method = method
        self.params = params
    }
}

extension Error {
    /// The error in words, for a panel or a terminal: an RPC error's message, Foundation's own sentence for its errors
    /// (printed, they are a dump of domain, code and user info), or else the error as it describes itself.
    public var rpcMessage: String {
        if let error = self as? RPCError { return error.message }
        return isFoundations ? localizedDescription : "\(self)"
    }
    private var isFoundations: Bool {
        type(of: self) is NSError.Type || self is CocoaError || self is POSIXError || self is URLError
    }
}

public struct RPCError: Codable, Error, Sendable, Equatable {
    public var code: Int
    public var message: String
    /// Data for programs to read, while `message` is for people (JSON-RPC's `data`). An example is an `Unopenable`.
    public var data: JSONValue?
    public init(code: Int, message: String, data: JSONValue? = nil) {
        self.code = code
        self.message = message
        self.data = data
    }
    public static func invalidParams(_ message: String) -> RPCError { .init(code: -32602, message: message) }
    public static func internalError(_ message: String) -> RPCError { .init(code: -32603, message: message) }
    /// The error for a call the caller isn't allowed to make (`Daemon.allow`). Its `data` is "refused", which tells it
    /// apart from a bad call for tests and tools.
    public static func refused(_ message: String) -> RPCError {
        .init(code: -32602, message: message, data: .string("refused"))
    }
    public var isRefusal: Bool { data == .string("refused") }
    /// The error for text to send while the user has typed part of a line in the agent's prompt. Its `data` tells the
    /// app which it is, so it can say so in its own words.
    public static func halfTyped(_ message: String) -> RPCError {
        .init(code: -32602, message: message, data: .string("halfTyped"))
    }
    public var isHalfTyped: Bool { data == .string("halfTyped") }
    /// The error for a stop when only the agents that `agent` started work: no key of its own ends them.
    public static func agentsWork(of agent: String) -> RPCError {
        .init(
            code: -32602, message: "Only \(agent) can stop the agents it started: ask it to.",
            data: .string("agentsWork"))
    }
    public var isAgentsWork: Bool { data == .string("agentsWork") }
    /// The error for a chat that can't be opened again, because something its agent started still runs and would end.
    public static func stillRuns(_ message: String) -> RPCError {
        .init(code: -32602, message: message, data: .string("stillRuns"))
    }
    public var isStillRuns: Bool { data == .string("stillRuns") }
    /// The error for a chat whose agent, opened again, ended at once. `why` is in its own words, and the chat is back
    /// as it was.
    public static func notStarted(_ why: String) -> RPCError {
        .init(code: -32602, message: why, data: .string("notStarted"))
    }
    public var isNotStarted: Bool { data == .string("notStarted") }
    public static let methodNotFound = RPCError(code: -32601, message: "method not found")
    /// The error from a kelpd that is being replaced. The next kelpd will answer.
    public static let updating = internalError("Kelp's background service is updating; try again in a moment.")
    /// The error when the connection ended with no reply, or had already ended.
    public static let connectionClosed = internalError("connection closed")
    public static func noReply(_ method: String, in seconds: TimeInterval) -> RPCError {
        internalError("no reply to \(method) in \(Int(seconds)) s")
    }
    public var isNoReply: Bool { message.hasPrefix("no reply to ") }
}

/// A method declared as a type (Methods.swift) and shared by the app, the CLI and the daemon, like Zed's proto
/// messages. A misspelled key or a wrong result shape doesn't compile. The type's fields are the request's params,
/// exactly the JSON the method takes when written by hand, so untyped callers (older apps, scripts) keep working.
public protocol RPCMethod: Codable, Sendable {
    associatedtype Result: Codable & Sendable
    static var name: String { get }
    /// How long a call waits for the reply before it fails. nil waits forever, for a method that takes as long as it
    /// takes.
    static var timeout: TimeInterval? { get }
}

extension RPCMethod {
    /// The default is longer than the daemon's own limit on any git, gh or ssh run (300 s, `Git.run`), so only a reply
    /// that never comes ends here.
    public static var timeout: TimeInterval? { 330 }
}

extension RPCMethod {
    /// Returns the request's params: the type's fields, or nil for a method without fields (as hand-written calls send
    /// it).
    public func params() throws -> JSONValue? {
        let fields = try JSONValue.from(self)
        return fields == .object([:]) ? nil : fields
    }
}

/// A method for Kelp's own window and tools. `kelp schema` lists it as internal, and other people's clients get no
/// promise about it. Its name and shape still don't change, for the sake of older apps (rpc.json).
public protocol InternalMethod: RPCMethod {}

/// The result of a method that answers null.
public struct Done: Codable, Sendable {
    public init() {}
    public init(from decoder: Decoder) {}
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encodeNil()
    }
}

public enum Wire {
    public static func line<T: Encodable>(_ value: T) throws -> Data {
        var data = try JSONEncoder().encode(value)
        data.append(0x0A)
        return data
    }
}

/// Accumulates bytes and yields complete newline-terminated lines.
public struct LineBuffer: Sendable {
    private var buf = Data()
    public init() {}
    /// Only the new bytes are searched, and the consumed lines are dropped in one go. A multi-MB reply arrives in 8 KB
    /// reads, and rescanning (and shifting) the whole buffer on each read was quadratic. The search uses memchr,
    /// because `firstIndex(of:)` went byte by byte through Data's indices and took 36 ms for a 5 MB line in a debug
    /// build.
    public mutating func append(_ data: Data) -> [Data] {
        let from = buf.count   // The bytes already in the buffer hold no newline.
        buf.append(data)
        var ends: [Int] = []
        buf.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            guard let base = bytes.baseAddress else { return }
            var at = from
            while at < bytes.count, let hit = memchr(base + at, 0x0A, bytes.count - at) {
                at = base.distance(to: UnsafeRawPointer(hit)) + 1
                ends.append(at - 1)
            }
        }
        guard !ends.isEmpty else { return [] }
        let origin = buf.startIndex
        var out: [Data] = [], start = 0
        for end in ends {
            out.append(buf[(origin + start)..<(origin + end)])
            start = end + 1
        }
        buf = Data(buf[(origin + start)...])
        return out
    }
    /// The number of bytes still waiting for the end of their line.
    public var pending: Int { buf.count }
    /// Returns the bytes received after the last complete line, which a connection switching to a raw stream keeps.
    public mutating func takeRemainder() -> Data {
        defer { buf = Data() }
        return buf
    }
}
