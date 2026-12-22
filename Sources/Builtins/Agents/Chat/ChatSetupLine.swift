import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// Under the message field: the model, effort and permission mode the chat runs with, each a menu that changes it for
/// this chat, and how full its context is. For an agent Kelp can't change them for, they are plain words.
struct ChatSetupLine: View {
    let model: ChatModel, setup: ChatSetup

    var body: some View {
        HStack(spacing: Metrics.inset + Metrics.gapTight) {
            if let name = setup.model.map(UsageReportView.model) {
                choice(name, String(localized: "Model"), rows: models)
            }
            if let effort = setup.effort { choice(Self.effort(effort), String(localized: "Effort"), rows: efforts) }
            if let mode = setup.mode { choice(Self.name(mode), String(localized: "Permission Mode"), rows: modes) }
            Spacer(minLength: 0)
            if let context = setup.context, context.window > 0 { ContextShare(usage: context) }
        }
        .font(.ui(TextSize.row)).foregroundStyle(.secondary).lineLimit(1)
        .frame(height: Metrics.control)
    }

    @ViewBuilder private func choice(
        _ title: String, _ what: String, rows: @escaping (SessionOffers.Offers) -> [ChoiceMenu.Row]
    ) -> some View {
        if model.canTune {
            ChoiceMenu(title: title, what: what, rows: { rows(await model.offers()) })
                .disabled(model.tuning || model.working || model.session?.status == .waiting)
        } else {
            Text(verbatim: title).accessibilityLabel("\(what): \(title)")
        }
    }

    // The rows of each menu, with the one the chat runs with marked.
    func models(_ offers: SessionOffers.Offers) -> [ChoiceMenu.Row] {
        let name = setup.model.map(UsageReportView.model)
        return offers.models.map { it in
            .init(title: it.name, now: it.name == name) { model.tune(.init(id: model.id, model: it.id)) }
        }
    }
    func efforts(_ offers: SessionOffers.Offers) -> [ChoiceMenu.Row] {
        let name = setup.model.map(UsageReportView.model)
        let levels = (offers.models.first { $0.name == name } ?? offers.models.first)?.efforts ?? []
        return levels.map { level in
            .init(title: Self.effort(level), now: level == setup.effort) {
                model.tune(.init(id: model.id, effort: level))
            }
        }
    }
    func modes(_ offers: SessionOffers.Offers) -> [ChoiceMenu.Row] {
        offers.modes.map { it in
            .init(title: Self.name(it), now: it == setup.mode) { model.tune(.init(id: model.id, mode: it)) }
        }
    }

    /// The agents' words for effort, as names.
    static func effort(_ level: String) -> String {
        switch level {
        case "minimal": String(localized: "Minimal", comment: "How hard an agent thinks")
        case "low": String(localized: "Low", comment: "How hard an agent thinks")
        case "medium": String(localized: "Medium", comment: "How hard an agent thinks")
        case "high": String(localized: "High", comment: "How hard an agent thinks")
        case "xhigh": String(localized: "Extra High", comment: "How hard an agent thinks")
        case "max": String(localized: "Max", comment: "How hard an agent thinks")
        default: level
        }
    }
    static func name(_ mode: ChatSetup.Mode) -> String {
        switch mode {
        case .manual: String(localized: "Manual mode")
        case .acceptEdits: String(localized: "Accept edits")
        case .plan: String(localized: "Plan mode")
        case .auto: String(localized: "Auto mode")
        case .bypassPermissions: String(localized: "Bypass permissions")
        case .dontAsk: String(localized: "Don’t ask")
        }
    }
}

/// How full the context is, as a small pie and a number, in the tab's pie's colours.
private struct ContextShare: View {
    let usage: SessionContextWindow.Usage
    var body: some View {
        let share = min(1, Double(usage.used) / Double(usage.window))
        HStack(spacing: Metrics.gapTight) {
            ZStack {
                Circle().strokeBorder(.tertiary, lineWidth: Metrics.hairline)
                Circle().inset(by: Metrics.mark / 4).trim(from: 0, to: share)
                    .stroke(style: StrokeStyle(lineWidth: Metrics.mark / 2 - Metrics.lineGap))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: Metrics.mark, height: Metrics.mark)
            Text(share, format: .percent.precision(.fractionLength(0))).monospacedDigit()
        }
        .foregroundStyle(Color(nsColor: ContextMeter.textColor(ContextMeter.level(usage))))
        .help(
            String(
                localized:
                    "Context \(Int(share * 100))% full: \(usage.used / 1000)k of \(usage.window / 1000)k tokens")
        )
        .accessibilityElement(children: .combine).accessibilityLabel(String(localized: "Context"))
    }
}

/// A word with a chevron whose menu opens over it. Its rows are asked for as it's clicked.
struct ChoiceMenu: View {
    struct Row {
        var title: String, now: Bool, act: @MainActor () -> Void
    }
    let title: String, what: String
    let rows: () async -> [Row]
    @State private var anchor = Anchor()
    @State private var asking = false

    /// The view the menu opens at.
    @MainActor private final class Anchor { weak var view: NSView? }
    private struct Place: NSViewRepresentable {
        let anchor: Anchor
        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            anchor.view = view
            return view
        }
        func updateNSView(_ view: NSView, context: Context) {}
    }

    var body: some View {
        Button {
            guard !asking else { return }
            asking = true
            Task {
                defer { asking = false }
                open(await rows())
            }
        } label: {
            HStack(spacing: Metrics.gapTight) {
                Text(verbatim: title)
                Image(systemName: "chevron.down").imageScale(.small)
            }
        }
        .buttonStyle(PointerButtonStyle(flush: true))
        .background(Place(anchor: anchor))
        .accessibilityLabel("\(what): \(title)")
        .help(what)
    }

    private func open(_ rows: [Row]) {
        guard let view = anchor.view, view.window != nil else { return }
        let menu = NSMenu()
        for row in rows {
            let item = menu.add(row.title, row.act)
            if row.now { item.badge = NSMenuItemBadge(string: String(localized: "Now")) }
        }
        if rows.isEmpty {
            menu.addItem(withTitle: String(localized: "Nothing to choose now"), action: nil, keyEquivalent: "")
        }
        // Over the word: it's at the foot of the pane.
        let top = view.bounds.height + Metrics.menuDrop + menu.size.height
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: top), in: view)
    }
}
