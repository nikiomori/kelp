import Core
import Foundation

public struct TokenCounts: Codable, Sendable, Equatable {
    public var input = 0, output = 0, cacheWrite = 0, cacheRead = 0
    public init(input: Int = 0, output: Int = 0, cacheWrite: Int = 0, cacheRead: Int = 0) {
        self.input = input
        self.output = output
        self.cacheWrite = cacheWrite
        self.cacheRead = cacheRead
    }
    public var total: Int { input + output + cacheWrite + cacheRead }
    /// Not a `+=`: that would compile every file with one again after any change to AgentData (CoreBasics).
    public mutating func add(_ more: Self) {
        input += more.input
        output += more.output
        cacheWrite += more.cacheWrite
        cacheRead += more.cacheRead
    }
    /// All of them together.
    public static func sum(_ all: some Sequence<Self>) -> Self { all.reduce(into: Self()) { $0.add($1) } }
}

/// USD per million tokens.
public struct Pricing: Sendable, Equatable {
    public var input, output, cacheWrite, cacheRead: Double
    /// A request whose prompt, cache included, is longer than this pays five times every rate (Haiku 5.5).
    public var longPrompt = Int.max
    public func cost(_ tokens: TokenCounts) -> Double {
        (Double(tokens.input) * input + Double(tokens.output) * output + Double(tokens.cacheWrite) * cacheWrite
            + Double(tokens.cacheRead) * cacheRead) / 1_000_000
    }

    /// ESTIMATE: list prices as of Dec 2026, copied by hand, so they drift. The cache write price is the rate for a
    /// 5-minute cache. `hourWrites` says how many of a call's writes are kept for an hour instead.
    /// Limit: OpenAI's higher rates past 272K of input aren't here; a Codex call that long reads low.
    /// First substring match wins, so specific ids precede their family fallback.
    public static let table: [(match: String, price: Pricing)] = [
        ("fable-5-2", .init(input: 8, output: 40, cacheWrite: 10, cacheRead: 0.2)),
        ("mythos-5-2", .init(input: 8, output: 40, cacheWrite: 10, cacheRead: 0.2)),
        ("fable-5-1", .init(input: 10, output: 50, cacheWrite: 12.5, cacheRead: 0.25)),
        ("mythos-5-1", .init(input: 10, output: 50, cacheWrite: 12.5, cacheRead: 0.25)),
        ("fable", .init(input: 10, output: 50, cacheWrite: 12.5, cacheRead: 1)),
        ("mythos", .init(input: 10, output: 50, cacheWrite: 12.5, cacheRead: 1)),
        ("opus-5-6", .init(input: 4, output: 20, cacheWrite: 5, cacheRead: 0.2)),
        ("opus-5-5", .init(input: 4, output: 20, cacheWrite: 5, cacheRead: 0.2)),
        ("opus", .init(input: 5, output: 25, cacheWrite: 6.25, cacheRead: 0.5)),
        ("sonnet-5-6", .init(input: 2, output: 10, cacheWrite: 2.5, cacheRead: 0.1)),
        ("sonnet-5-5", .init(input: 2, output: 10, cacheWrite: 2.5, cacheRead: 0.1)),
        ("sonnet-4", .init(input: 3, output: 15, cacheWrite: 3.75, cacheRead: 0.3)),
        ("sonnet", .init(input: 2, output: 10, cacheWrite: 2.5, cacheRead: 0.2)),
        ("haiku-5", .init(input: 0.1, output: 0.5, cacheWrite: 0.125, cacheRead: 0.01, longPrompt: 100_000)),
        ("haiku", .init(input: 1, output: 5, cacheWrite: 1.25, cacheRead: 0.1)),
        ("-mini", .init(input: 0.25, output: 2, cacheWrite: 0, cacheRead: 0.025)),
        ("gpt-6-astra", .init(input: 10, output: 50, cacheWrite: 0, cacheRead: 1)),
        ("gpt-6.1-sol", .init(input: 2, output: 10, cacheWrite: 0, cacheRead: 0.1)),
        ("gpt-6.1-terra", .init(input: 1, output: 5, cacheWrite: 0, cacheRead: 0.05)),
        ("gpt-6-sol", .init(input: 2, output: 10, cacheWrite: 0, cacheRead: 0.2)),
        ("gpt-6-luna", .init(input: 0.1, output: 0.5, cacheWrite: 0, cacheRead: 0.01)),
        ("gpt-5.6-sol", .init(input: 4, output: 20, cacheWrite: 0, cacheRead: 0.4)),
        ("gpt-5.6-terra", .init(input: 2, output: 12, cacheWrite: 0, cacheRead: 0.2)),
        ("gpt-5.6-luna", .init(input: 0.2, output: 1.2, cacheWrite: 0, cacheRead: 0.02)),
        ("gpt-5.2", .init(input: 1.75, output: 14, cacheWrite: 0, cacheRead: 0.175)),
        ("gpt-5", .init(input: 1.25, output: 10, cacheWrite: 0, cacheRead: 0.125))
    ]

    /// Returns a model's list price, or nil for a model without one (a router path, a free model).
    public static func of(_ model: String) -> Pricing? {
        let id = model.lowercased()
        return table.first { id.contains($0.match) }?.price
    }

    /// Returns one call's cost, or 0 for a model with no price. A cache write kept for an hour (`hourWrites`) costs
    /// twice the input rate, not the five-minute cache write's rate.
    public static func cost(model: String, tokens: TokenCounts, hourWrites: Int = 0) -> Double {
        guard let price = of(model) else { return 0 }
        let cost = price.cost(tokens) + Double(hourWrites) * (2 * price.input - price.cacheWrite) / 1_000_000
        return tokens.input + tokens.cacheWrite + tokens.cacheRead > price.longPrompt ? cost * 5 : cost
    }
}

/// Claude Code's usage over a stretch of time; the numbers come from `UsageIndex`.
public enum ClaudeUsage {
    /// Usage over `start..<end`. For a billing block `end` is when the 5-hour limit resets.
    public struct Block: Sendable, Equatable {
        public var start: Date, end: Date
        public var tokens: TokenCounts
        public var estimatedCostUSD: Double
        public var models: [String]
    }

    public static let blockLength: TimeInterval = 5 * 3600

    /// When calls from before `from` fill this much of a log with no later one among them, all that is written before
    /// them is taken for older too, and the reading ends. One older call doesn't end it: lines aren't quite in the
    /// order of their times, and a call whose tool was given a "timestamp" seems to be from then (`UsageIndex.entry`
    /// takes the line's first).
    /// Limit: a call written before so many older ones isn't counted, whatever its time.
    static let olderStretch = 4 << 20

    /// Returns the calls in one conversation's `transcript` between `from` and `to` (seconds since 1970), with their
    /// tokens and cost. Each call counts once, because a call's lines repeat its usage. It reads the file from its end
    /// back past `from`, so call it off the cooperative pool.
    public static func spent(transcript: URL, from: Double, to: Double, piece: Int = 4 << 20) -> (
        calls: Int, tokens: TokenCounts, cost: Double
    ) {
        var found: [UsageEntry] = [], read = 0, older: Int?
        JSONL.linesFromEnd(transcript, piece: piece) { line in
            read += line.count
            guard let call = UsageIndex.entry(line) else { return true }   // no call, or one without a time
            guard call.time < from else {
                older = nil
                if call.time <= to { found.append(call) }
                return true
            }
            let first = older ?? read
            older = first
            return read - first < olderStretch
        }
        // Back in the order they were written, because the first of a call's lines is the one that counts.
        var seen = Set<String>(), calls = 0, tokens = TokenCounts(), cost = 0.0
        for call in found.reversed() {
            if let id = call.id, !seen.insert(id).inserted { continue }
            calls += 1
            tokens.add(call.tokens)
            cost += call.cost ?? 0
        }
        return (calls, tokens, cost)
    }
}

public struct CodexLimits: Sendable, Equatable {
    public var primaryUsedPercent: Double?, primaryResetsAt: Date?
    public var secondaryUsedPercent: Double?, secondaryResetsAt: Date?
    public var observedAt: Date
    /// How long each window is, in minutes: 300 for a paid plan's first window and 10 080 for its second, and 43 200
    /// (a month) for the free plan's only window.
    public var primaryWindowMinutes: Double?, secondaryWindowMinutes: Double?
}

public enum CodexUsage {
    /// Returns the newest `rate_limits` snapshot from `token_count` events in the 3 most recently modified rollouts
    /// that have one. Rollouts without a snapshot are skipped, because Codex Desktop imports Claude Code conversations
    /// as rollouts by the dozen, all newer than the last real session and with `rate_limits: null`.
    public static func latest(root: URL = CodexHistory.defaultRoot) -> CodexLimits? {
        func mtime(_ url: URL) -> Date { FileManager.default.modified(url.path) ?? .distantPast }
        var found: [CodexLimits] = []
        // Limit: reads up to 200 rollouts when none has limits (API-key sign-in); remember that if it gets slow.
        for (rollout, _) in CodexHistory.rollouts(root).map({ ($0, mtime($0)) }).sorted(by: { $0.1 > $1.1 }).prefix(200)
        where found.count < 3 {
            if let limits = latest(in: rollout) { found.append(limits) }
        }
        return found.max { $0.observedAt < $1.observedAt }
    }

    /// Returns a rollout's newest limits. A rollout is read again only after it was written to, because Usage asks
    /// every minute and most rollouts never change again.
    static func latest(in url: URL) -> CodexLimits? { rollouts.value(url.path) { read(url) } }
    private static let rollouts = StatMemo<CodexLimits?>(limit: 512)   // holds the up to 200 that `latest` reads

    /// Reads the newest snapshot, which is near the end, so the rollout is read back only as far as that.
    private static func read(_ url: URL) -> CodexLimits? {
        let marker = Data("\"rate_limits\"".utf8)
        var found: CodexLimits?
        JSONL.linesFromEnd(url, piece: 1 << 20) { line in
            if line.range(of: marker) != nil { found = limits(JSONL.object(line)) }
            return found == nil
        }
        return found
    }

    static func limits(_ line: [String: Any]?) -> CodexLimits? {
        guard let line, let payload = line["payload"] as? [String: Any], payload["type"] as? String == "token_count",
            let at = JSONL.date(line["timestamp"])
        else { return nil }
        return limits(rateLimits: payload["rate_limits"], at: at)
    }

    /// Reads a rollout's `rate_limits` (`primary: {used_percent, window_minutes, resets_at | resets_in_seconds}`, or
    /// the older flat `primary_used_percent`) or app-server's `rateLimits` (`primary: {usedPercent,
    /// windowDurationMins, resetsAt}`), as seen at `at`.
    public static func limits(rateLimits: Any?, at: Date) -> CodexLimits? {
        guard let rl = rateLimits as? [String: Any] else { return nil }
        func window(_ name: String) -> (used: Double, resets: Date?, minutes: Double?)? {
            let fields =
                rl[name] as? [String: Any]
                ?? Dictionary(
                    uniqueKeysWithValues: rl.compactMap {
                        $0.key.hasPrefix(name + "_") ? (String($0.key.dropFirst(name.count + 1)), $0.value) : nil
                    })
            guard let used = ((fields["used_percent"] ?? fields["usedPercent"]) as? NSNumber)?.doubleValue else {
                return nil
            }
            let resets =
                JSONL.date(fields["resets_at"] ?? fields["resetsAt"])
                ?? (fields["resets_in_seconds"] as? NSNumber).map { at + $0.doubleValue }
            return (
                used, resets, ((fields["window_minutes"] ?? fields["windowDurationMins"]) as? NSNumber)?.doubleValue
            )
        }
        let primary = window("primary"), secondary = window("secondary")
        guard primary != nil || secondary != nil else { return nil }
        return CodexLimits(
            primaryUsedPercent: primary?.used, primaryResetsAt: primary?.resets,
            secondaryUsedPercent: secondary?.used, secondaryResetsAt: secondary?.resets, observedAt: at,
            primaryWindowMinutes: primary?.minutes, secondaryWindowMinutes: secondary?.minutes)
    }
}
