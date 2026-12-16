import Core
import DesignKit
import Foundation

/// A turn laid out in time, for the Map's Timeline: one lane per agent (the session's own first, then each subagent
/// from where it was started), each step a bar from its call to its result, and what the agent wrote between its steps.
/// Reads in a row by one agent are one bar, as Steps folds them. Times are seconds from the turn's start.
struct TurnTimeline: Equatable {
    enum Look: Equatable { case step, writes, failed, asks }
    struct Bar: Equatable {
        var lane: Int
        var from: TimeInterval, to: TimeInterval
        var look: Look
        var label: String
        /// The first step behind it; nil for what the agent wrote between steps.
        var step: AgentWork.Step?
        var count = 1
        var length: TimeInterval { to - from }
    }
    /// Where a subagent was started (`from` its parent's lane) or reported back (`to` it).
    struct Link: Equatable { var at: TimeInterval, from: Int, to: Int }

    var lanes: [String] = []
    var bars: [Bar] = []
    var links: [Link] = []
    var length: TimeInterval = 0
    var steps = 0

    /// A pause between two steps this short is the agent turning round, not writing.
    static let pause: TimeInterval = 1

    static func make(_ work: AgentWork, names: [String], now: Date, working: Bool) -> TurnTimeline {
        let calls = work.steps.filter { ![.spawn, .report].contains($0.kind) }
        let start =
            work.turn.flatMap { work.turns.indices.contains($0) ? work.turns[$0].at : nil } ?? work.steps.first?.at
            ?? now
        var order: [Int] = [0]
        for step in work.steps where !order.contains(step.agent) && calls.contains(where: { $0.agent == step.agent }) {
            order.append(step.agent)
        }
        var line = TurnTimeline()
        line.lanes = laneNames(order, names: names)
        line.steps = calls.count
        func seconds(_ date: Date) -> TimeInterval { max(0, date.timeIntervalSince(start)) }
        var laneStart: [Int: TimeInterval] = [0: 0]
        for step in work.steps where [.spawn, .report].contains(step.kind) {
            guard let other = step.other, let a = order.firstIndex(of: step.agent), let b = order.firstIndex(of: other)
            else { continue }
            line.links.append(Link(at: seconds(step.at), from: a, to: b))
            if step.kind == .spawn { laneStart[b] = min(laneStart[b] ?? .infinity, seconds(step.at)) }
        }
        for (lane, agent) in order.enumerated() {
            let own = calls.filter { $0.agent == agent }
            var bars: [Bar] = []
            for (index, step) in own.enumerated() {
                // A step with no result yet runs until the agent's next one, or until now while it works.
                let end =
                    step.until ?? (index + 1 < own.count ? own[index + 1].at : working ? now : step.at)
                let bar = Bar(
                    lane: lane, from: seconds(step.at), to: max(seconds(step.at), seconds(end)), look: look(step),
                    label: label(step, count: 1), step: step)
                if var last = bars.last, let first = last.step, first.kind == step.kind,
                    [.read, .search, .edit].contains(step.kind)
                {
                    last.count += 1
                    last.to = max(last.to, bar.to)
                    last.label = label(first, count: last.count)
                    bars[bars.count - 1] = last
                    continue
                }
                bars.append(bar)
            }
            // What the agent wrote between its steps: from where its lane starts, gaps over a pause.
            var at = laneStart[lane] ?? bars.first?.from ?? 0
            for bar in bars {
                if bar.from - at >= pause {
                    line.bars.append(
                        Bar(lane: lane, from: at, to: bar.from, look: .writes, label: String(localized: "writes")))
                }
                at = max(at, bar.to)
            }
            line.bars += bars
        }
        let ends = line.bars.map(\.to) + line.links.map(\.at)
        line.length = max(ends.max() ?? 0, working ? seconds(now) : 0)
        return line
    }

    /// The step that took longest, and its share of the turn.
    var longest: (bar: Bar, share: Double)? {
        guard let bar = bars.filter({ $0.look != .writes }).max(by: { $0.length < $1.length }), length > 0 else {
            return nil
        }
        return (bar, bar.length / length)
    }

    /// The line over the lanes: "9m 40s · 3 agents · 41 steps", then where the time went: "longest: swift test 4m 12s,
    /// 43% of the turn".
    var summary: (lead: String, longest: String?) {
        let lead = [Self.span(length), String(localized: "\(lanes.count) agents"), String(localized: "\(steps) steps")]
        guard let longest, longest.bar.length > 0 else { return (lead.joined(separator: " · "), nil) }
        let share = Int((longest.share * 100).rounded())
        return (
            lead.joined(separator: " · ") + " · " + String(localized: "longest:"),
            String(localized: "\(longest.bar.label) \(Self.span(longest.bar.length)), \(share)% of the turn")
        )
    }

    /// The axis's marks: the roundest step that leaves `spacing` points between marks across `width`.
    static func ticks(length: TimeInterval, width: CGFloat, spacing: CGFloat) -> [TimeInterval] {
        guard length > 0, width > 0 else { return [0] }
        let steps: [TimeInterval] = [1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1800, 3600, 7200, 14400]
        let most = max(1, Double(width / spacing))
        let step = steps.first { length / $0 <= most } ?? steps[steps.count - 1]
        return stride(from: 0, through: length, by: step).map { $0 }
    }

    /// A span as the Timeline writes it: "0", "45s", "4m 12s", "1h 5m".
    static func span(_ seconds: TimeInterval) -> String {
        seconds < 0.5 ? "0" : shortSpan(seconds.rounded(), units: 2, smallest: .second)
    }

    private static func look(_ step: AgentWork.Step) -> Look {
        switch step.kind {
        case .failed: .failed
        case .ask: .asks
        default: .step
        }
    }

    static func label(_ step: AgentWork.Step, count: Int) -> String {
        switch step.kind {
        case .read where count > 1: String(localized: "Read ×\(count)")
        case .read: String(localized: "Read")
        case .search where count > 1: String(localized: "Search ×\(count)")
        case .search: String(localized: "Search")
        case .edit where count > 1: String(localized: "Edit ×\(count)")
        case .edit: String(localized: "Edit")
        case .ask: String(localized: "asks you")
        case .command, .web, .tool, .failed: step.detail.isEmpty ? step.tool : step.detail
        default: step.tool
        }
    }

    /// The lanes' names; a name that comes twice is numbered ("Explore · 1", "Explore · 2").
    private static func laneNames(_ order: [Int], names: [String]) -> [String] {
        let plain = order.map { names.indices.contains($0) ? names[$0] : String(localized: "Agent") }
        var seen: [String: Int] = [:]
        return plain.map { name in
            guard plain.filter({ $0 == name }).count > 1 else { return name }
            seen[name, default: 0] += 1
            return "\(name) · \(seen[name] ?? 1)"
        }
    }
}
