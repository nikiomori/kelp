import Core
import Foundation
import os

private let usageLog = Logger.kelp("usage")

/// Totals what an agent used (Claude Code, or another `UsageFormat`) by local day, model and folder, and keeps the
/// totals up to date cheaply. Each log is read once, and after that only the bytes appended since, because the index
/// remembers on disk how far it got. Claude's lines are not parsed whole. Only their small `usage` object and a few
/// fields are, so gigabytes take seconds the first time.
public final class UsageIndex: Sendable {
    public struct Tally: Codable, Sendable, Equatable {
        public var tokens = TokenCounts()
        public var cost = 0.0
        /// How many calls, or nil in a tally written before calls were counted.
        public var calls: Int?
        /// How many of the calls ended a turn (the agent answered and stopped), or nil when none is known to have.
        public var turns: Int?

        mutating func add(_ entry: UsageEntry, cost: Double) {
            tokens += entry.tokens
            self.cost += cost
            calls = (calls ?? 0) + 1
            if entry.endsTurn { turns = (turns ?? 0) + 1 }
        }
    }
    struct FileState: Codable, Sendable {
        var offset: UInt64
        var born: Double
        var tallies: [String: Tally] = [:]   // "day|model|branch|cwd"
        /// The last day's totals by UTC hour and model ("epoch|model"), for the 5-hour block. It is nil for a file
        /// indexed before this field existed, and such a file is read again.
        var hours: [String: Tally]? = [:]
        /// The ids of the last responses, because one response is several lines, which can straddle two reads.
        var recent: [String]? = []
        /// What earlier lines said that later ones need (`UsageFormat.entry`); nil before the first read.
        var context: [String: String]?
    }
    public struct Row: Sendable {
        public var day: String, model: String, cwd: String
        public var tally: Tally
        /// The log the calls were read from (one conversation), or "" for calls read some other way.
        public var file = ""
        /// The git branch the agent was on, or nil when its log doesn't say.
        public var branch: String?
        /// The conversation of calls read some other way, where the agent's database names it.
        public var chat: UsageEntry.Chat?
    }

    /// Turns calls read some other way (such as from Copilot's database) into rows by local day, model,
    /// folder and conversation.
    static func rows(_ entries: [UsageEntry]) -> [Row] {
        var tallies: [String: Row] = [:]
        for entry in entries {
            let date = day(entry.time), key = "\(date)|\(entry.model)|\(entry.chat?.id ?? "")|\(entry.cwd)"
            tallies[
                key, default: Row(day: date, model: entry.model, cwd: entry.cwd, tally: Tally(), chat: entry.chat)
            ].tally.add(entry, cost: entry.cost ?? Pricing.cost(model: entry.model, tokens: entry.tokens))
        }
        return Array(tallies.values)
    }
    public struct Hour: Sendable {
        public var start: Date, model: String
        public var tally: Tally
    }

    private let cacheURL: URL
    private let format: UsageFormat
    /// What has been read of each file, by path. An update holds the lock while it reads, so updates run one at a time,
    /// because the first one reads gigabytes.
    private let files: OSAllocatedUnfairLock<[String: FileState]>
    /// How far the index on disk may lag, because it is megabytes and some log has always grown. After a crash, only
    /// those bytes are read again.
    private static let saveEvery: TimeInterval = 600
    private let saved = OSAllocatedUnfairLock(initialState: (at: Date.distantPast, pending: false))

    public init(cache: URL, format: UsageFormat = .claude) {
        cacheURL = cache
        self.format = format
        files = OSAllocatedUnfairLock(
            initialState: Data(contentsIfAny: cache).flatMap { data in
                usageLog.attempt("reading the usage index") {
                    try JSONDecoder().decode([String: FileState].self, from: data)
                }
            } ?? [:])
    }

    /// Reads what's new in transcripts under `roots` changed since `since`, then everything known from `since` on.
    public func rows(roots: [URL], since: Date) -> [Row] {
        let first = Self.day(since)
        return files.withLock { update(&$0, roots: roots, since: since) }.flatMap { path, state in
            state.tallies.compactMap { key, tally in
                // Keys ("yyyy-MM-dd|model|branch|cwd") sort by their day, so one before `first` is skipped unsplit.
                guard key >= first else { return nil }
                let parts = key.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
                guard parts.count == 4 else { return nil }
                return Row(
                    day: parts[0], model: parts[1], cwd: parts[3], tally: tally, file: path,
                    branch: parts[2].isEmpty ? nil : parts[2])
            }
        }
    }

    /// Returns how many calls to the models `matching` picks were made since `since`, within the last day, from
    /// transcripts under `roots` (OpenRouter's free requests today). The calls are
    /// counted by UTC hour, so `since` falls on an hour.
    /// Limit: hours read before calls were counted count none, until a day has passed.
    public func calls(roots: [URL], since: Date, matching: (String) -> Bool) -> Int {
        let from = since.timeIntervalSince1970
        return files.withLock { update(&$0, roots: roots, since: since) }.values.reduce(0) { total, state in
            total
                + (state.hours ?? [:]).reduce(0) { sum, hour in
                    let parts = hour.key.split(separator: "|", maxSplits: 1).map(String.init)
                    guard parts.count == 2, (Double(parts[0]) ?? 0) >= from, matching(parts[1]) else { return sum }
                    return sum + (hour.value.calls ?? 0)
                }
        }
    }

    /// Returns the 5-hour block that `now` falls in, or nil when the last block has reset, from transcripts changed in
    /// the last 10 hours. Pass `fresh` when `rows` has just read them from at least that far back, so the folder isn't
    /// walked twice.
    public func currentBlock(roots: [URL], now: Date = Date(), fresh: Bool = false) -> ClaudeUsage.Block? {
        let since = now.addingTimeInterval(-10 * 3600).timeIntervalSince1970
        let hours = files.withLock {
            fresh ? Self.under(roots, $0) : update(&$0, roots: roots, since: Date(timeIntervalSince1970: since))
        }
        .flatMap { $0.value.hours ?? [:] }.compactMap { key, tally -> Hour? in
            let parts = key.split(separator: "|", maxSplits: 1)
            guard parts.count == 2, let hour = Double(parts[0]), hour > since - 3600 else { return nil }
            return Hour(start: Date(timeIntervalSince1970: hour), model: String(parts[1]), tally: tally)
        }
        return Self.block(hours, now: now)
    }

    /// Applies ccusage's rule to hourly sums. A block starts at the first hour used and lasts 5 h, and the first hour
    /// used after that starts the next block.
    public static func block(_ hours: [Hour], now: Date) -> ClaudeUsage.Block? {
        var start: Date?, inBlock: [Hour] = []
        for hour in hours.sorted(by: { $0.start < $1.start }) where hour.start <= now {
            if let blockStart = start, hour.start < blockStart + ClaudeUsage.blockLength {
                inBlock.append(hour)
                continue
            }
            start = hour.start
            inBlock = [hour]
        }
        guard let blockStart = start, now < blockStart + ClaudeUsage.blockLength else { return nil }
        return ClaudeUsage.Block(
            start: blockStart, end: blockStart + ClaudeUsage.blockLength,
            tokens: inBlock.reduce(TokenCounts()) { $0 + $1.tally.tokens },
            estimatedCostUSD: inBlock.reduce(0) { $0 + $1.tally.cost }, models: Set(inBlock.map(\.model)).sorted())
    }

    /// Reads what's new in transcripts under `roots` changed since `since` into `known`, and returns the states of the
    /// files under `roots`.
    private func update(_ known: inout [String: FileState], roots: [URL], since: Date) -> [String: FileState] {
        var changed = false
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .creationDateKey, .fileSizeKey]
        for root in roots {
            for case let file as URL in FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: Array(keys))
                ?? NSEnumerator()
            where format.reads(file) {
                guard let values = try? file.resourceValues(forKeys: keys),
                    (values.contentModificationDate ?? .distantPast) >= since
                else { continue }
                let size = UInt64(values.fileSize ?? 0)
                var st =
                    known[file.path]
                    ?? FileState(offset: 0, born: (values.creationDate ?? .distantPast).timeIntervalSince1970)
                if size < st.offset || st.hours == nil { st = FileState(offset: 0, born: st.born) }   // rewritten, or indexed without hours
                guard size > st.offset else { continue }
                Self.read(file, into: &st, format: format)
                known[file.path] = st
                changed = true
            }
        }
        let save = saved.withLock { [changed] state -> Bool in
            state.pending = state.pending || changed
            guard state.pending, Date().timeIntervalSince(state.at) >= Self.saveEvery else { return false }
            state = (Date(), false)
            return true
        }
        if save {
            Self.forget(&known, before: Date().addingTimeInterval(-Self.horizon))
            usageLog.attempt("saving the usage index") {
                try JSONEncoder().encode(known).write(to: cacheURL, options: .atomic)
            }
        }
        return Self.under(roots, known)
    }

    /// The furthest back any read asks (Usage's year of weeks, 371 days), and a day more.
    static let horizon: TimeInterval = 372 * 86400

    /// Drops what is known of files that are gone or were last written before `date`. No read goes back that far,
    /// because `update` skips a file older than its `since`, so those entries only grew the index on disk and every
    /// read of it. A dropped file that is written to again is read from its start, old days included.
    /// A file read to its end and not written for a day keeps no `recent` ids either. They only join a response whose
    /// lines straddle two reads, and they were most of the index (65,000 ids, 4 of its 5.5 MB).
    static func forget(_ known: inout [String: FileState], before date: Date, now: Date = Date()) {
        let limit = Int(date.timeIntervalSince1970), settled = Int(now.timeIntervalSince1970) - 86400
        var kept: [String: FileState] = [:]
        for (path, state) in known {
            guard let stat = Artifacts.fileStat(path), stat.mtime.tv_sec >= limit else { continue }
            var state = state
            if stat.mtime.tv_sec < settled, UInt64(stat.size) == state.offset { state.recent = nil }
            kept[path] = state
        }
        known = kept
    }

    /// Returns the states of the files under `roots` only (one account's), by path. The enumerator may report
    /// /private/var/… for /var/…, and the other way round.
    private static func under(_ roots: [URL], _ known: [String: FileState]) -> [String: FileState] {
        func plain(_ path: String) -> String {
            path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : path
        }
        let prefixes = roots.map { plain($0.path) + "/" }
        return known.filter { path, _ in prefixes.contains { plain(path).hasPrefix($0) } }
    }

    /// Sums the days `from`…`to` (local, inclusive) into one block, which is what Usage's "today" and "this week" show.
    public static func block(_ rows: [Row], from: Date, to: Date) -> ClaudeUsage.Block {
        let first = day(from), last = day(to)
        let in_ = rows.filter { $0.day >= first && $0.day <= last }
        return ClaudeUsage.Block(
            start: from, end: to, tokens: in_.reduce(TokenCounts()) { $0 + $1.tally.tokens },
            estimatedCostUSD: in_.reduce(0) { $0 + $1.tally.cost }, models: Set(in_.map(\.model)).sorted())
    }

    /// Reads the complete lines after `offset`, 8 MB at a time, because one session can be gigabytes. A line still
    /// being written waits for the next read.
    static func read(_ url: URL, into st: inout FileState, format: UsageFormat = .claude) {
        let offset = st.offset
        guard
            let handle = usageLog.attempt(
                "opening \(url.lastPathComponent)",
                { () throws -> FileHandle in
                    let handle = try FileHandle(forReadingFrom: url)
                    try handle.seek(toOffset: offset)
                    return handle
                })
        else { return }
        defer { handle.closeQuietly() }
        var recent = st.recent ?? [], seen = Set(recent), hours = st.hours ?? [:], rest = Data()
        var context = st.context ?? format.start(url)
        while let chunk = autoreleasepool(invoking: {
            usageLog.attempt("reading") { try handle.read(upToCount: 8 << 20) }
        })
            ?? nil, !chunk.isEmpty
        {
            let data = rest.isEmpty ? chunk : rest + chunk
            guard let last = data.lastIndex(of: 0x0A) else {
                rest = data
                continue
            }
            // A pool per piece: what JSONSerialization leaves autoreleased otherwise stays until the whole scan ends.
            autoreleasepool {
                for line in JSONL.lines(data[..<last])
                where format.markers.contains(where: { line.range(of: $0) != nil }) {
                    // A line older than the file is history that a resumed (or forked) session copied in.
                    guard let entry = format.entry(line, &context), entry.time >= st.born - 120 else { continue }
                    if let id = entry.id {
                        guard seen.insert(id).inserted else { continue }
                        recent.append(id)
                    }   // one response spans several lines
                    let cost = entry.cost ?? Pricing.cost(model: entry.model, tokens: entry.tokens)
                    // Git allows "|" in a branch's name, which would split the key in the wrong place.
                    let branch = entry.branch.flatMap { $0.contains("|") ? nil : $0 } ?? ""
                    st.tallies["\(day(entry.time))|\(entry.model)|\(branch)|\(entry.cwd)", default: Tally()]
                        .add(entry, cost: cost)
                    hours["\(Int(entry.time / 3600) * 3600)|\(entry.model)", default: Tally()].add(entry, cost: cost)
                }
            }
            st.offset += UInt64(last - data.startIndex + 1)
            rest = Data(data[(last + 1)...])
        }
        let dayAgo = Date().timeIntervalSince1970 - 86400
        st.hours = hours.filter { (Double($0.key.prefix { $0 != "|" }) ?? 0) >= dayAgo }
        st.recent = Array(recent.suffix(64))
        st.context = context
    }

    /// One assistant line's numbers, without parsing its (large) message content.
    static func entry(_ line: Data) -> UsageEntry? {
        // `"type":"assistant"` is the line's own type. The first "type" in a line usually belongs to the message
        // ("message"), so the whole pair is searched for.
        guard line.range(of: assistant) != nil, let usage = object(line, after: "\"usage\":"),
            let counts = try? JSONSerialization.jsonObject(with: usage) as? [String: Any],
            let ts = JSONL.date(field(line, "timestamp"))?.timeIntervalSince1970
        else { return nil }
        let model = field(line, "model") ?? "unknown"
        guard model != "<synthetic>" else { return nil }
        func n(_ key: String) -> Int { (counts[key] as? NSNumber)?.intValue ?? 0 }
        let id = [field(line, "id"), field(line, "requestId")].compactMap { $0 }.joined(separator: ":")
        let tokens = TokenCounts(
            input: n("input_tokens"), output: n("output_tokens"), cacheWrite: n("cache_creation_input_tokens"),
            cacheRead: n("cache_read_input_tokens"))
        let hourWrites =
            ((counts["cache_creation"] as? [String: Any])?["ephemeral_1h_input_tokens"] as? NSNumber)?.intValue ?? 0
        return UsageEntry(
            time: ts, model: model, cwd: field(line, "cwd") ?? "", id: id.isEmpty ? nil : id, tokens: tokens,
            cost: Pricing.cost(model: model, tokens: tokens, hourWrites: hourWrites),
            branch: field(line, "gitBranch"), endsTurn: line.range(of: endTurn) != nil)
    }

    /// The first `"name":"value"` in the line (string values only).
    static func field(_ line: Data, _ name: String) -> String? {
        guard let key = line.range(of: Data("\"\(name)\":\"".utf8)),
            let end = line[key.upperBound...].firstIndex(of: 0x22)
        else { return nil }
        return String(data: line[key.upperBound..<end], encoding: .utf8)
    }

    /// The `{…}` that follows `prefix` (braces counted; the usage object has no strings with braces).
    static func object(_ line: Data, after prefix: String) -> Data? {
        guard let found = line.range(of: Data(prefix.utf8)), line[found.upperBound...].first == 0x7B else { return nil }
        var depth = 0
        for index in found.upperBound..<line.endIndex {
            if line[index] == 0x7B {
                depth += 1
            } else if line[index] == 0x7D {
                depth -= 1
                if depth == 0 { return line[found.upperBound...index] }
            }
        }
        return nil
    }

    static let assistant = Data("\"type\":\"assistant\"".utf8), marker = Data("\"output_tokens\"".utf8)
    private static let endTurn = Data("\"stop_reason\":\"end_turn\"".utf8)
    static func day(_ time: TimeInterval) -> String { day(Date(timeIntervalSince1970: time)) }
    public static func day(_ date: Date) -> String {
        Date.ISO8601FormatStyle(timeZone: .current).year().month().day().format(date)
    }   // local "yyyy-MM-dd"
}
