import Agents
import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// At the message field's right end: the permission mode, how full the context is, and the model with its effort, which
/// are menus that change them for this chat. For an agent Kelp can't change them for, they are plain words.
struct ChatSetupLine: View {
    let model: ChatModel, setup: ChatSetup
    /// When a message typed now is sent. It stands in the place of the mode and the model.
    var when: Text?
    /// Nobody sees it, it is there for its width: the menus are their words alone.
    var isMeasure = false

    var body: some View {
        HStack(spacing: Metrics.inset) {
            if let when { when } else { mode }
            context
            if when == nil { engine }
        }
        .font(.chat(TextSize.body)).lineLimit(1)
    }

    /// In a pane too narrow for one line, the model stands over the mode, and the context at that line's end.
    /// The + (`attach`) and Send are at the ends of the mode's line.
    func stacked(_ attach: some View, _ send: some View) -> some View {
        VStack(spacing: Metrics.gapWide) {
            HStack(spacing: Metrics.inset) {
                engine
                Spacer(minLength: 0)
                context
            }
            .padding(.horizontal, Metrics.gapTight)
            HStack(spacing: Metrics.inset) {
                attach
                mode
                Spacer(minLength: 0)
                send
            }
        }
        .font(.chat(TextSize.body)).lineLimit(1)
    }

    @ViewBuilder private var mode: some View {
        if let mode = setup.mode.map(name) ?? setup.modeName {
            choice(mode, nil, String(localized: "Permission Mode"), key: "⇧⇥") {
                [(nil, Self.turning(modes($0)))]
            }
            .foregroundStyle(.secondary).control(of: model)
        }
    }
    @ViewBuilder private var context: some View {
        if let context = setup.context, context.window > 0 { ContextShare(usage: context) }
    }
    @ViewBuilder private var engine: some View {
        let name = setup.model.map(UsageReportView.model), effort = setup.effort.map(Self.effort)
        if let title = name ?? effort {
            choice(title, name == nil ? nil : effort, String(localized: "Model and Effort"), opens: true) {
                [(String(localized: "Model"), models($0)), (String(localized: "Effort"), efforts($0))]
            }
            .control(of: model)
        }
    }

    @ViewBuilder private func choice(
        _ title: String, _ second: String?, _ what: String, key: String? = nil, opens: Bool = false,
        sections: @escaping (SessionOffers.Offers) -> [ChoiceMenu.Section]
    ) -> some View {
        if model.canTune, !isMeasure {
            ChoiceMenu(
                title: title, second: second, what: what, sections: { sections(await model.offers()) },
                wanted: opens ? model.menu?.rawValue : nil, taken: { model.menu = nil }
            )
            .disabled(model.tuning || model.busy)
            .opacity(model.busy ? InkShade.faint.rawValue : 1)
            .help(
                model.busy
                    ? String(localized: "\(what): it can change once you answer the agent")
                    : key.map { "\(what) (\($0))" } ?? what)
        } else {
            ChoiceMenu.words(title, second).accessibilityElement(children: .combine)
                .accessibilityLabel("\(what): \([title, second].compactMap { $0 }.joined(separator: ", "))")
        }
    }

    // The rows of each menu, with the one the chat runs with marked.
    func models(_ offers: SessionOffers.Offers) -> [ChoiceMenu.Row] {
        let runs = setup.runs(in: offers.models)
        return offers.models.map { it in
            .init(title: it.name, now: it == runs) { model.tune(.init(id: model.id, model: it.id)) }
        }
    }
    func efforts(_ offers: SessionOffers.Offers) -> [ChoiceMenu.Row] {
        let levels = (setup.runs(in: offers.models) ?? offers.models.first)?.efforts ?? []
        return levels.map { level in
            .init(title: Self.effort(level), now: level == setup.effort ?? PluginTuning.none) {
                model.tune(.init(id: model.id, effort: level))
            }
        }
    }
    func modes(_ offers: SessionOffers.Offers) -> [ChoiceMenu.Row] {
        offers.modes.map { it in
            .init(title: name(it), now: it == setup.mode) { model.tune(.init(id: model.id, mode: it)) }
        }
    }

    /// The modes with the one ⇧⇥ goes to marked: the next, and after the last the first. One that asks for nothing is
    /// in no menu, so the key never comes to it.
    static func turning(_ modes: [ChoiceMenu.Row]) -> [ChoiceMenu.Row] {
        guard !modes.isEmpty else { return [] }
        var modes = modes
        let next = ((modes.firstIndex(where: \.now) ?? -1) + 1) % modes.count
        modes[next].isNext = !modes[next].now
        return modes
    }

    /// The agents' words for effort, as names.
    static func effort(_ level: String) -> String {
        switch level {
        case PluginTuning.none: String(localized: "Default")
        case "off": String(localized: "Off", comment: "How hard an agent thinks")
        case "minimal": String(localized: "Minimal", comment: "How hard an agent thinks")
        case "low": String(localized: "Low", comment: "How hard an agent thinks")
        case "medium":
            String(localized: "Medium (effort)", defaultValue: "Medium", comment: "How hard an agent thinks")
        case "high": String(localized: "High", comment: "How hard an agent thinks")
        case "xhigh": String(localized: "Extra High", comment: "How hard an agent thinks")
        case "max": String(localized: "Max", comment: "How hard an agent thinks")
        default: level
        }
    }
    /// Another agent's modes keep its own words, so the chat and its terminal say the same.
    private func name(_ mode: ChatSetup.Mode) -> String {
        if let own = model.name(mode) { return own }
        return switch mode {
        case .manual: String(localized: "Manual mode")
        case .acceptEdits: String(localized: "Accept edits")
        case .plan: String(localized: "Plan mode")
        case .auto: String(localized: "Auto mode")
        case .bypassPermissions: String(localized: "Bypass permissions")
        case .dontAsk: String(localized: "Don’t ask")
        }
    }
}

extension ChatModel {
    /// Whether ⇧⇥ in the field is for the agent's modes. Elsewhere it does nothing in a field of many lines.
    var turnsModes: Bool { canTune && (setup?.mode != nil || setup?.modeName != nil) }

    /// ⇧⇥, as in the agents' own terminals: goes to the next mode of the menu. False when there is none, or the menu
    /// couldn't change it now either; Claude Code takes one press after another.
    func nextMode() async -> Bool {
        let offers = await offers()
        guard !busy, isClaude || !tuning, let setup,
            let next = ChatSetupLine.turning(ChatSetupLine(model: self, setup: setup).modes(offers)).first(
                where: \.isNext)
        else { return false }
        showsMode = true
        next.act()
        AccessibilityNotification.Announcement(next.title).post()
        return true
    }
}

extension ChatSetup {
    /// The one of `models` the chat runs on. Its file may name it without its provider ("openai/gpt-6-luna").
    func runs(in models: [SessionOffers.Model]) -> SessionOffers.Model? {
        guard let model else { return nil }
        let name = UsageReportView.model(model)
        return models.first { $0.id == model } ?? models.first { $0.name == name || $0.id.hasSuffix("/" + model) }
    }
}

extension View {
    /// Something that works a chat, and not what is watched in it: in fainter ink while you're in another pane.
    func control(of chat: ChatModel, _ fades: Bool = true) -> some View {
        opacity(chat.isOther && fades ? InkShade.other.rawValue : 1)
            .animation(.easeOut(duration: Motion.duration(Motion.fast)), value: chat.isOther)
    }
}

/// How full the context is, as a small pie in the tab's pie's colours; pointing at it says how much.
private struct ContextShare: View {
    let usage: SessionContextWindow.Usage
    var body: some View {
        let share = min(1, Double(usage.used) / Double(usage.window))
        let line = Metrics.underline
        let words = String(
            localized: "Context \(Int(share * 100))% full: \(usage.used / 1000)k of \(usage.window / 1000)k tokens")
        ZStack {
            Circle().strokeBorder(.tertiary, lineWidth: line)
            Circle().inset(by: line / 2).trim(from: 0, to: share).stroke(lineWidth: line)
                .rotationEffect(.degrees(-90))
        }
        .frame(width: Metrics.mark, height: Metrics.mark)
        .foregroundStyle(Color(nsColor: ContextMeter.textColor(ContextMeter.level(usage))))
        .help(words).accessibilityElement().accessibilityLabel(words).accessibilityAddTraits(.isImage)
    }
}

/// A word, with a second one in grey, whose menu opens over it. Its rows are asked for as it's clicked.
struct ChoiceMenu: View {
    struct Row {
        var title: String, now: Bool
        /// ⇧⇥ in the field takes it.
        var isNext = false
        var act: @MainActor () -> Void
    }
    typealias Section = (heading: String?, rows: [Row])
    let title: String, second: String?, what: String
    let sections: () async -> [Section]
    /// The one of its sections to open by itself, asked for by a command or a key.
    var wanted: Int?, taken: () -> Void = {}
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
            ask { $0 }
        } label: {
            Self.words(title, second)
        }
        .buttonStyle(PointerButtonStyle(flush: true))
        .background(Place(anchor: anchor))
        .onChange(of: wanted, initial: true) { _, wanted in
            guard let wanted else { return }
            taken()
            ask { $0.indices.contains(wanted) ? [$0[wanted]] : [] }
        }
        .accessibilityLabel("\(what): \([title, second].compactMap { $0 }.joined(separator: ", "))")
    }

    private func ask(_ shown: @escaping ([Section]) -> [Section]) {
        guard !asking else { return }
        asking = true
        Task {
            defer { asking = false }
            open(shown(await sections()))
        }
    }

    static func words(_ title: String, _ second: String?) -> some View {
        HStack(spacing: Metrics.gapTight) {
            Text(verbatim: title)
            if let second { Text(verbatim: second).foregroundStyle(.secondary) }
        }
    }

    private func open(_ sections: [Section]) {
        guard let view = anchor.view, view.window?.isVisible == true else { return }
        let menu = NSMenu()
        for section in sections where !section.rows.isEmpty {
            if let heading = section.heading { menu.addItem(.sectionHeader(title: heading)) }
            for row in section.rows {
                let item = menu.add(row.title, row.act)
                if row.now { item.badge = NSMenuItemBadge(string: String(localized: "Now")) }
                if row.isNext { (item.keyEquivalent, item.keyEquivalentModifierMask) = ("\t", .shift) }
            }
        }
        if menu.items.isEmpty {
            menu.addItem(withTitle: String(localized: "Nothing to choose now"), action: nil, keyEquivalent: "")
        }
        // Over the word: it's at the foot of the pane.
        MenuCard.show(menu, below: view, above: true)
    }
}
