import Core
import DesignKit
@_spi(Window) import KelpKit
import SwiftUI

/// Opened from the pie in the agent card's footer: what filled the context, at the footer's weight. A thin bar, then
/// the parts by size: what this chat added (files read, command output, the conversation, what /compact kept) in their
/// colours, a small gap, then what every request starts with, in one grey (they are one kind of thing): the three
/// biggest and how much more. One grey line says the room kept for compacting and the free rest. A part's contents are
/// in its tooltip. No part is orange, yellow or red: those say how full the context is, in the footer.
struct ContextParts: View {
    let parts: SessionContextParts.Parts, window: Int
    /// The Compact Now action, offered once the ring turns orange, while the agent waits for input.
    let compact: (() -> Void)?
    /// True when the parts just arrived after a wait: the bar fills from empty as they come in. Shown again from the
    /// card's memory, they stand at once.
    var grow = false
    @State private var filled = false
    /// The end of the day's strip under the rewrites' line.
    var now = Date()
    /// How many of what every request starts with are named; the rest are one "N more" row.
    static let named = 3

    struct Row: Identifiable { let id: String, label: String, tokens: Int, detail: String }

    /// What this chat added, biggest first.
    var chat: [Row] {
        parts.parts.map {
            Row(id: $0.kind.rawValue, label: Self.label($0.kind), tokens: $0.tokens, detail: Self.detail($0))
        }
        .sorted { $0.tokens > $1.tokens }
    }

    /// What every request starts with, biggest first: Claude Code's groups (the first `named`, then one row for the
    /// rest), or one "Base" where it doesn't split them.
    var start: [Row] {
        guard let setup = parts.setup else {
            return [
                Row(
                    id: "base", label: String(localized: "Base"), tokens: parts.base,
                    detail: String(localized: "System prompt, tools, CLAUDE.md, skills"))
            ]
        }
        let all = setup.parts.map {
            Row(id: "setup." + $0.label, label: Self.label($0.label), tokens: $0.tokens, detail: Self.detail($0))
        }
        .sorted { $0.tokens > $1.tokens }
        let rest = all.dropFirst(Self.named)
        return Array(all.prefix(Self.named))
            + (rest.isEmpty
                ? []
                : [
                    Row(
                        id: "setup.more", label: String(localized: "\(rest.count) more"),
                        tokens: rest.reduce(0) { $0 + $1.tokens }, detail: rest.map(\.label).joined(separator: " · "))
                ])
    }

    var body: some View {
        let chat = self.chat, start = self.start, buffer = parts.setup?.buffer ?? 0
        let started = start.reduce(0) { $0 + $1.tokens }, used = chat.reduce(started) { $0 + $1.tokens }
        let grey = Color(nsColor: .systemGray), full = !grow || filled
        VStack(alignment: .leading, spacing: Metrics.gap) {
            PartsBar(
                chat.map { PartsBar.Part(id: $0.id, value: full ? Double($0.tokens) : 0, color: Self.color(of: $0.id)) }
                    + [PartsBar.Part(id: "start", value: full ? Double(started) : 0, color: grey)],
                total: Double(window),
                end: buffer > 0
                    ? PartsBar.Part(id: "buffer", value: Double(buffer), color: Color(nsColor: .quaternaryLabelColor))
                    : nil, quiet: true)
            Grid(alignment: .leading, horizontalSpacing: Metrics.gapWide, verticalSpacing: Metrics.lineGap) {
                ForEach(chat) { legend($0, color: Self.color(of: $0.id)).foregroundStyle(.primary) }
                if !chat.isEmpty { GridRow { Color.clear.frame(width: 0, height: Metrics.lineGap) } }
                ForEach(start) { legend($0, color: $0.id == "setup.more" ? nil : grey) }
            }
            Text(Self.room(buffer: buffer, free: max(0, window - used - buffer)))
                .help(later)
            if let rewrites = parts.rewrites, let line = Self.rewritten(rewrites) {
                Divider()
                Text(line).help(Self.rewrittenHelp)
                RewriteStrip(times: rewrites.times, now: now)
            }
            if let compact { Button(String(localized: "Compact Now"), action: compact).controlSize(.small) }
        }
        .font(.ui(TextSize.row).monospacedDigit())
        .foregroundStyle(.secondary)
        .onAppear {
            guard grow, !filled else { return }
            withAnimation(.easeOut(duration: Motion.duration(Motion.fold))) { filled = true }
        }
    }

    /// One row: swatch, name and tokens, what's in the part in its tooltip. Each part's tokens are an estimate (the
    /// footer has the exact total).
    private func legend(_ row: Row, color: Color?) -> some View {
        GridRow {
            // The "N more" row has no colour of its own.
            if let color { PartsBar.Swatch(color) } else { Color.clear.frame(width: PartsBar.height, height: 0) }
            Text(row.label).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Text(shortTokens(row.tokens)).gridColumnAlignment(.trailing)
        }
        .help(row.detail)
    }

    /// The tools loaded only when used, as the room line's tooltip.
    private var later: String {
        guard let deferred = parts.setup?.deferred, !deferred.isEmpty else { return "" }
        return Self.deferred(deferred)
    }

    /// "33k kept for compacting · 846k free".
    static func room(buffer: Int, free: Int) -> String {
        let free = String(localized: "\(shortTokens(free)) free")
        return buffer > 0 ? String(localized: "\(shortTokens(buffer)) kept for compacting") + " · " + free : free
    }

    /// "Written again 5× today after breaks · 900k tokens", or nil when no reply wrote the context again today.
    static func rewritten(_ rewrites: SessionContextParts.Rewrites) -> String? {
        rewrites.times.isEmpty
            ? nil
            : String(
                localized:
                    "Written again \(rewrites.times.count)× today after breaks · \(shortTokens(rewrites.tokens)) tokens"
            )
    }

    static let rewrittenHelp = String(
        localized: """
            A reply after a break longer than the cache keeps the conversation (five minutes, or an hour) writes \
            all of it to the cache again, at the price of new input.
            """)

    private static func color(of id: String) -> Color {
        SessionContextParts.Kind(rawValue: id).map(color) ?? .gray
    }

    static func label(_ kind: SessionContextParts.Kind) -> String {
        switch kind {
        case .files: String(localized: "Files read")
        case .commands: String(localized: "Command output")
        case .conversation: String(localized: "Conversation")
        case .summary: String(localized: "Summary of earlier work")
        }
    }

    /// Claude Code's names for what a request starts with, in the app's language.
    static func label(_ claude: String) -> String {
        switch claude {
        case "System prompt": String(localized: "System prompt")
        case "System tools": String(localized: "Built-in tools")
        case "MCP tools": String(localized: "MCP tools")
        case "MCP server instructions": String(localized: "MCP server instructions")
        case "Custom agents": String(localized: "Subagents")
        case "Memory files": String(localized: "Memory files")
        case "Skills": String(localized: "Skills")
        case "Other": String(localized: "Other at start")
        default: claude
        }
    }

    /// "Not in the context until used: MCP tools 46.8k · built-in tools 13.7k" (Claude Code's "MCP tools (deferred)"…).
    static func deferred(_ deferredItems: [SessionContextParts.Item]) -> String {
        let items = deferredItems.map { item in
            let name = label(item.label.replacingOccurrences(of: " (deferred)", with: ""))
            return "\(name) \(shortTokens(item.tokens))"
        }
        return String(localized: "Not in the context until used: \(items.joined(separator: " · "))")
    }

    static func color(_ kind: SessionContextParts.Kind) -> Color {
        switch kind {
        case .files: .blue
        case .commands: .purple
        case .conversation: .teal
        case .summary: .cyan
        }
    }

    /// "payment.ts 17.6k · npm test ×38 66k · +7 more 22.6k"; the conversation's own words ("its replies", "your 9 messages").
    static func detail(_ part: SessionContextParts.Part) -> String {
        if part.kind == .summary { return String(localized: "What /compact kept of the conversation") }
        let items = part.top.map { item -> String in
            let name =
                switch (part.kind, item.label) {
                case (.conversation, "replies"): String(localized: "its replies")
                case (.conversation, "thinking"): String(localized: "its thinking")
                case (.conversation, "messages") where item.count == 1: String(localized: "your message")
                case (.conversation, "messages"): String(localized: "your \(item.count) messages")
                case (.conversation, "notes"): String(localized: "Claude Code’s notes")
                default: item.count > 1 ? "\(item.label) ×\(item.count)" : item.label
                }
            return "\(name) \(shortTokens(item.tokens))"
        }
        let line = list(items, more: part.more, rest: part.tokens - part.top.reduce(0) { $0 + $1.tokens })
        return part.kind == .conversation ? line.prefix(1).uppercased() + line.dropFirst() : line   // "Its replies", but "npm test"
    }

    /// "CLAUDE.md 4k · MEMORY.md 3.9k", "design-review 520 · tabbit 40 · +12 more 1.2k".
    static func detail(_ group: SessionContextParts.Setup.Group) -> String {
        if group.label == "Other" {
            return String(localized: "Hook output, the environment, names of tools loaded when used")
        }
        return list(
            group.top.map { "\($0.label) \(shortTokens($0.tokens))" }, more: group.more,
            rest: max(0, group.tokens - group.top.reduce(0) { $0 + $1.tokens }))
    }

    private static func list(_ items: [String], more: Int, rest: Int) -> String {
        (items + (more > 0 ? [String(localized: "+\(more) more \(shortTokens(rest))")] : [])).joined(separator: " · ")
    }

}

/// Today from the hour of the first rewrite to now, with a tick where each reply wrote the context again.
struct RewriteStrip: View {
    let times: [Double]
    let now: Date

    /// The hour the strip starts at, and where each time stands on it, from 0 to 1.
    nonisolated static func layout(_ times: [Double], now: Date, calendar: Calendar = .current) -> (
        from: Date, at: [Double]
    ) {
        let first = Date(timeIntervalSince1970: times.min() ?? now.timeIntervalSince1970)
        let from = calendar.dateInterval(of: .hour, for: first)?.start ?? first
        let span = max(1, now.timeIntervalSince(from))
        return (from, times.map { min(1, max(0, ($0 - from.timeIntervalSince1970) / span)) })
    }

    var body: some View {
        let layout = Self.layout(times, now: now)
        VStack(spacing: Metrics.lineGap) {
            GeometryReader { geometry in
                let room = geometry.size.width - Metrics.strokeBold
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: Metrics.markRadius).fill(Color(nsColor: .fillRest))
                    ForEach(layout.at.indices, id: \.self) { index in
                        Rectangle().fill(.secondary).frame(width: Metrics.strokeBold, height: PartsBar.height)
                            .offset(x: room * layout.at[index])
                    }
                }
            }
            .frame(height: Metrics.mark)
            HStack {
                Text(layout.from.formatted(date: .omitted, time: .shortened))
                Spacer()
                Text("now")
            }
            .font(.ui(TextSize.caption))
        }
        .accessibilityHidden(true)   // the line over it says it in words
    }
}

/// What the parts will look like while they're read: the bar's track and four legend rows' outlines, a name and its
/// line under it, with a light passing over them as over a list's loading rows (`SkeletonRows`): on the clock's beat,
/// so it keeps step with them, and still under Reduce Motion, which is read live.
struct ContextPartsOutline: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let widths: [CGFloat] = [0.62, 0.45, 0.54, 0.38]

    var body: some View {
        let still = reduceMotion || Motion.reduced
        let period = Motion.breathe, start = Motion.beat(Motion.breathe)
        shapes(Color(nsColor: .quaternaryLabelColor))
            .overlay {
                if !still {
                    TimelineView(.animation) { _ in light(at: (CACurrentMediaTime() - start) / period) }
                        .mask(shapes(.black))
                }
            }
            .accessibilityElement()
            .accessibilityLabel(String(localized: "Reading the conversation…"))
    }

    /// A band two fifths as wide as the rows, `phase` (0…1 each pass) of its way from wholly left of them to wholly right.
    private func light(at phase: Double) -> some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let eased = UnitCurve.easeInOut.value(at: phase - phase.rounded(.down))
            LinearGradient(
                colors: [.clear, Color(nsColor: .quaternaryLabelColor), .clear], startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: width * 0.4)
            .offset(x: width * (1.4 * eased - 0.4))
        }
    }

    private func shapes(_ shade: Color) -> some View {
        let line = TextSize.of(TextSize.caption) + Metrics.lineGap * 2
        return VStack(alignment: .leading, spacing: Metrics.gap) {
            RoundedRectangle(cornerRadius: Metrics.radiusXS).fill(shade).frame(height: PartsBar.height)
            VStack(alignment: .leading, spacing: Metrics.lineGap) {
                ForEach(Self.widths.indices, id: \.self) { index in
                    GeometryReader { geometry in
                        let text = geometry.size.width - PartsBar.height - Metrics.gap
                        // The line under the name stands a line and a gap below it, as the legend's does.
                        let under = line + Metrics.lineGap - (PartsBar.height + Metrics.gap) / 2
                        VStack(alignment: .leading, spacing: under) {
                            HStack(spacing: Metrics.gap) {
                                RoundedRectangle(cornerRadius: Metrics.radiusXS / 2).fill(shade).frame(
                                    width: PartsBar.height, height: PartsBar.height)
                                Capsule().fill(shade).frame(width: text * Self.widths[index], height: Metrics.gap)
                            }
                            Capsule().fill(shade).frame(width: text * Self.widths[index] * 0.6, height: Metrics.gap)
                                .padding(.leading, PartsBar.height + Metrics.gap)
                        }
                        .padding(.top, (line - PartsBar.height) / 2)
                    }
                    .frame(height: line * 2 + Metrics.lineGap)
                }
            }
        }
    }
}
