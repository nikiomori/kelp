import Foundation

// How the rules read the sources: each folder once a run, each file's code once.

/// The shell (KelpKit), and the window above it and the built-ins (KelpWindow).
let shellDirs = ["Sources/KelpKit", "Sources/KelpWindow"]
/// The app: its target (main.swift and the list of built-ins), the shell and the built-ins' modules.
let appDirs = shellDirs + ["Sources/KelpApp", "Sources/Builtins"]
/// What the app and the daemon say to each other: the core, and the parts of it few need (Package.swift).
let coreDirs = [
    "Sources/Core", "Sources/CoreDatabases", "Sources/CoreEvents", "Sources/CoreMachines", "Sources/CorePasswords",
    "Sources/CorePhone", "Sources/CoreUsage"
]
/// The daemon and the modules it is built from.
let daemonDirs =
    coreDirs + [
        "Sources/Daemon", "Sources/GitKit", "Sources/LSPKit", "Sources/Agents", "Sources/AgentData",
        "Sources/Integrations"
    ]

/// Every .swift file under these folders (relative to the repo), with its text. Each folder is read once a run: the
/// rules read the same ones again and again.
func sources(_ dirs: [String]) -> [(path: String, text: String)] {
    dirs.flatMap { dir in
        memo.withLock {
            if let read = $0.sources[dir] { return read }
            let base = root.appendingPathComponent(dir)
            let files =
                FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }
                ?? []
            let read = files.filter { $0.pathExtension == "swift" }.compactMap { u in
                (try? String(contentsOf: u, encoding: .utf8)).map { (dir + u.path.dropFirst(base.path.count), $0) }
            }
            $0.sources[dir] = read
            return read
        }
    }
}

/// What `sources` and `codeOnly` worked out already, shared by the tests (they run side by side).
private let memo = Memo()
private final class Memo: @unchecked Sendable {   // everything under `lock`
    private let lock = NSLock()
    private var state = (sources: [String: [(path: String, text: String)]](), code: [String: String]())
    func withLock<T>(_ body: (inout (sources: [String: [(path: String, text: String)]], code: [String: String])) -> T)
        -> T
    {
        lock.withLock { body(&state) }
    }
}

func matches(_ pattern: String, in dirs: [String]) throws -> [String] {
    let re = try NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
    return sources(dirs).flatMap { f in
        re.matches(in: f.text, range: NSRange(f.text.startIndex..., in: f.text)).map { m in
            "\(f.path):\(line(of: Range(m.range, in: f.text)?.lowerBound ?? f.text.startIndex, in: f.text))"
        }
    }
}

/// A Swift file's code without its comments and string literals (their words could be any name); lines stay where they were.
func codeOnly(_ s: String) -> String {
    if let code = memo.withLock({ $0.code[s] }) { return code }
    let code = stripped(s)
    memo.withLock { $0.code[s] = code }
    return code
}

/// Read as bytes: every mark it looks for is ASCII, and going by `Character` took most of these tests' time.
private func stripped(_ s: String) -> String {
    let newline = UInt8(ascii: "\n"), quote = UInt8(ascii: "\""), slash = UInt8(ascii: "/"), star = UInt8(ascii: "*")
    let backslash = UInt8(ascii: "\\")
    let text = Array(s.utf8), end = text.count
    var out: [UInt8] = [], i = 0
    out.reserveCapacity(end)
    func isAt(_ j: Int, _ mark: UInt8...) -> Bool {
        j + mark.count <= end && mark.indices.allSatisfy { text[j + $0] == mark[$0] }
    }
    while i < end {
        var next = i
        if isAt(i, slash, slash) {
            while next < end, text[next] != newline { next += 1 }
        } else if isAt(i, slash, star) {
            next += 2
            while next < end, !isAt(next, star, slash) { next += 1 }
            next = min(next + 2, end)
        } else if isAt(i, quote, quote, quote) {
            next += 3
            while next < end, !isAt(next, quote, quote, quote) { next += 1 }
            next = min(next + 3, end)
        } else if text[i] == quote {
            next += 1
            while next < end, text[next] != quote, text[next] != newline { next += text[next] == backslash ? 2 : 1 }
            next = min(next, end)
            if next < end, text[next] == quote { next += 1 }
        } else {
            out.append(text[i])
            i += 1
            continue
        }
        for byte in text[i..<next] where byte == newline { out.append(newline) }   // lines stay where they were
        i = next
    }
    return String(decoding: out, as: UTF8.self)
}

/// The line `index` is on, from 1.
func line(of index: String.Index, in text: String) -> Int {
    text.utf8[..<index].count { $0 == UInt8(ascii: "\n") } + 1
}
