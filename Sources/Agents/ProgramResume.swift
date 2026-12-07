import CryptoKit
import Foundation

/// OSC 7577: a program tells the terminal the command that brings it back after the terminal ended, proven with the
/// token Kelp gave the terminal (`OSC7577_TOKEN`), which raw output and remote hosts don't have. Kelp offers the
/// command as Run Again (`Session.runAgain`) and never runs it by itself.
/// Spec: https://www.superlogical.com/rex/docs/build/program-resume
public enum ProgramResume {
    public static let prefix = "\u{1B}]7577;"
    public static let tokenVariable = "OSC7577_TOKEN"
    /// How far a report's time may be from Kelp's clock.
    public static let window: TimeInterval = 60

    /// A report whose hash and time passed.
    public enum Report: Equatable, Sendable {
        /// The program `pid` comes back with `argv` (each element one argument, never shell text), in `cwd` if it said.
        case resume(pid: Int32, time: Int, argv: [String], cwd: String?)
        /// The program `pid` shouldn't come back any more.
        case clear(pid: Int32, time: Int)
        /// Not taken (a relative folder, a key it needs that Kelp doesn't know…): the program's record goes too.
        case rejected(pid: Int32?)
    }

    /// A new random token for a terminal, from the system's secure source: 32 of `[A-Za-z0-9_-]`, 192 bits.
    public static func token() -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        var random = SystemRandomNumberGenerator()
        return String((0..<32).map { _ in chars[Int(random.next(upperBound: UInt64(chars.count)))] })
    }

    /// The bodies of the reports in a chunk of output; `carry` keeps one cut off at the end of a read for the next.
    public static func scan(_ chunk: String, carry: inout String) -> [String] {
        oscBodies(chunk, starts: [prefix], limit: 4096, carry: &carry)
    }

    /// Reads a report's body. nil when it is ignored: no `mac` last, a `mac` that isn't the hash of the rest with
    /// `token`, or a `time` missing or further than `window` from `now`.
    public static func read(_ body: String, token: String, now: Date = Date()) -> Report? {
        guard let cut = body.range(of: ":mac=", options: .backwards) else { return nil }
        let mac = body[cut.upperBound...], signed = body[..<cut.lowerBound]
        let hash = SHA256.hash(data: Data((signed + ":" + token).utf8)).map { String(format: "%02x", $0) }.joined()
        guard mac.count == 64, String(mac) == hash else { return nil }
        let pairs = signed.split(separator: ":", omittingEmptySubsequences: false).map {
            $0.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        }
        guard let time = pairs.first(where: { $0.first == "time" })?.last.flatMap(number),
            abs(now.timeIntervalSince1970 - Double(time)) <= window
        else { return nil }
        let pid = pairs.first { $0.first == "pid" }?.last.flatMap(number).flatMap { Int32(exactly: $0) }
        var keys: [String: String] = [:]
        for pair in pairs {
            guard pair.count == 2, !pair[0].isEmpty, pair[0].allSatisfy(("a"..."z").contains), keys[pair[0]] == nil,
                pair[1].allSatisfy(valueCharacters.contains)
            else { return .rejected(pid: pid) }
            keys[pair[0]] = pair[1]
        }
        let known: Set = ["pid", "time", "argv", "cwd", "clear", "need"]
        let needs = keys["need"]?.split(separator: ",", omittingEmptySubsequences: false).map(String.init) ?? []
        guard let pid, needs.allSatisfy(known.contains), (keys["argv"] == nil) != (keys["clear"] == nil) else {
            return .rejected(pid: pid)
        }
        if let clear = keys["clear"] { return clear == "1" ? .clear(pid: pid, time: time) : .rejected(pid: pid) }
        let parts = keys["argv"]?.split(separator: ",", omittingEmptySubsequences: false) ?? []
        let argv = parts.compactMap { text(String($0)) }
        guard argv.count == parts.count, let first = argv.first, program(first) else { return .rejected(pid: pid) }
        guard let said = keys["cwd"] else { return .resume(pid: pid, time: time, argv: argv, cwd: nil) }
        guard let cwd = text(said), cwd.hasPrefix("/") else { return .rejected(pid: pid) }
        return .resume(pid: pid, time: time, argv: argv, cwd: cwd)
    }

    private static let valueCharacters = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_.,+/=-")

    /// `[1-9][0-9]*`, nil past what an Int holds.
    private static func number(_ text: String) -> Int? {
        guard let first = text.first, first != "0", text.allSatisfy(\.isASCII) else { return nil }
        return Int(text)
    }

    /// Standard base64 (padding optional, and right when there) of UTF-8 text without control characters.
    private static func text(_ base64: String) -> String? {
        let bare = base64.prefix { $0 != "=" }, pad = base64.count - bare.count
        guard bare.count % 4 != 1, base64.dropFirst(bare.count).allSatisfy({ $0 == "=" }),
            pad == 0 || (bare.count + pad) % 4 == 0
        else { return nil }
        let padded = bare + String(repeating: "=", count: (4 - bare.count % 4) % 4)
        guard let data = Data(base64Encoded: String(padded)), let text = String(data: data, encoding: .utf8),
            !text.unicodeScalars.contains(where: { $0.value < 0x20 || (0x7F...0x9F).contains($0.value) })
        else { return nil }
        return text
    }

    /// A program to start: an absolute path, or a bare name looked up on PATH that isn't an option or an assignment.
    private static func program(_ first: String) -> Bool {
        first.hasPrefix("/")
            || (!first.isEmpty && !first.contains("/") && !first.hasPrefix("-") && !first.contains("="))
    }
}
