import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import WorkbenchKit

/// A task's draft, before anything is built: the user picks one of its ways, or says what should be different, which
/// goes to the manager. From the second draft on, what was said stands over the pictures, the last draft's beside the
/// new ones.
struct DraftAsks: View {
    let stage: Stage, need: OverviewNeed, tree: TaskTree, task: TreeTask
    /// An earlier draft the user looks at. Only the newest one can be built.
    @State private var earlier: Int?

    private var app: AppModel { stage.app }
    private var chosen: Binding<OverviewPlace.Draft> { stage.place.draft(need.id) }
    private var newest: TreeDraft { task.draft ?? TreeDraft(words: "", options: []) }
    private var shown: TreeDraft { task.drafts?.first { $0.number == earlier } ?? newest }
    private var last: TreeDraft? { task.drafts?.last { $0.number < newest.number } }
    private var isNewest: Bool { shown.number == newest.number }

    var body: some View {
        let chat = app.chat(of: task), draft = shown
        StageFrame(below: stage.below) {
            StageHead(
                app: app, agent: chat?.agent ?? task.agent, words: head(chat), more: ways,
                chat: GoalWork.open(task, app),
                notNow: { stage.putOff(need) }, at: stage.at(need))
        } content: {
            StageTitle(words: task.title)
            if draft.number > 1 {
                DraftTalk(stage: stage, task: task, upTo: draft.number)
            } else {
                StageWords(words: draft.words)
            }
            if !draft.options.isEmpty {
                DraftOptions(options: draft.options, picked: picked(draft), wide: stage.wide) {
                    chosen.wrappedValue.picked[draft.number] = $0
                }
                .disabled(!isNewest)
            }
            let views = Self.views(draft, after: isNewest ? last : nil)
            if !views.isEmpty { DraftViews(views: views) }
            if !draft.parts.isEmpty {
                DraftParts(parts: parts(draft)) { chosen.wrappedValue.out.formSymmetricDifference([key(draft, $0)]) }
                    .disabled(!isNewest)
            }
        } foot: {
            StageField(hint: String(localized: "What should be different?"), words: chosen.words, send: say)
            OtherButton(String(localized: "Not Needed"), act: drop).disabled(stage.answers.sent(need))
            MainButton(String(localized: "OK, Build It"), act: build)
                .disabled(stage.answers.sent(need) || !isNewest || !isBlank)   // words typed ask for something else
        }
        .onChange(of: newest.number) { earlier = nil }
    }

    private func head(_ chat: Session?) -> String {
        let project = app.repo(tree.project(of: task))?.name ?? ""
        guard shown.number == 1 else { return String(localized: "\(project), draft \(shown.number)") }
        let agent = app.catalog.name(chat?.agent ?? task.agent ?? app.settings[SettingKeys.defaultAgent])
        return String(localized: "\(project), \(agent) drew a draft")
    }
    /// The page of this draft, and the draft before it or back to the newest.
    private var ways: [(words: String, go: () -> Void)] {
        let page = shown.page.map { path in
            (String(localized: "Open the Page"), { [app] in app.workbench.open(TabURI.file(path)) })
        }
        let other = (isNewest ? last : newest).map { draft in
            (String(localized: "Draft \(draft.number)"), { earlier = isNewest ? draft.number : nil })
        }
        return [page, other].compactMap(\.self)
    }

    // MARK: What is picked

    /// The option picked, at first the one its agent would take.
    private func picked(_ draft: TreeDraft) -> String? {
        chosen.wrappedValue.picked[draft.number] ?? draft.options.first?.name
    }
    /// The parts as they are switched now. A pick is kept by its draft, so the next one begins as its agent made it.
    private func parts(_ draft: TreeDraft) -> [TreeDraft.Part] {
        draft.parts.map { .init(name: $0.name, isOn: $0.isOn != chosen.wrappedValue.out.contains(key(draft, $0.name))) }
    }
    private func key(_ draft: TreeDraft, _ part: String) -> String { "\(draft.number) \(part)" }
    private var isBlank: Bool { chosen.wrappedValue.words.allSatisfy(\.isWhitespace) }

    /// The pictures that are there to look at, not to choose from: the draft's own, after the first one of the draft
    /// before it.
    static func views(_ draft: TreeDraft, after last: TreeDraft?) -> [DraftViews.Picture] {
        let own = draft.views.compactMap { view in
            view.picture.map {
                DraftViews.Picture(
                    name: view.name.isEmpty ? String(localized: "Draft \(draft.number)") : view.name, path: $0,
                    isNew: draft.number > 1)
            }
        }
        guard let last, let before = (last.views + last.options).lazy.compactMap(\.picture).first else { return own }
        return [.init(name: String(localized: "Draft \(last.number)"), path: before, isNew: false)] + own
    }

    // MARK: The answers

    private func build() {
        guard isNewest, isBlank else { return }
        let (app, tree, task, draft) = (app, tree, task, newest)
        let approve = TreeApprove(
            id: tree.id, task: task.id, draft: draft.number, option: picked(draft),
            parts: parts(draft).filter(\.isOn).map(\.name))
        answer { await app.call(approve) != nil }
    }

    private func say() {
        let (app, tree, task, place, id) = (app, tree, task, stage.place, need.id)
        let words = chosen.wrappedValue.words
        guard !isBlank else { return }
        answer {
            place.drafts[id]?.words = ""
            if await app.call(TreeSay(id: tree.id, words: words, task: task.id)) != nil { return true }
            place.drafts[id, default: .init()].words = words   // it can be sent again
            return false
        }
    }

    /// Takes the task out. With it goes a goal that has nothing else.
    private func drop() {
        let (app, tree, task) = (app, tree, task)
        let isAll = !tree.tasks.contains { $0.id != task.id && $0.state != .dropped }
        answer {
            isAll
                ? await app.call(TreeTurn(id: tree.id, state: .stopped)) != nil
                : await app.call(TreeDrop(id: tree.id, task: task.id)) != nil
        }
    }

    private func answer(_ work: @escaping @MainActor () async -> Bool) {
        if stage.answers.act(need, app: app, work) { stage.place.went() }
    }
}

/// What was said about a task's drafts up to one of them, with who said it and when.
private struct DraftTalk: View {
    let stage: Stage, task: TreeTask, upTo: Int

    private struct Line: Identifiable {
        var id: Int, who: TreeTalk.Who?, words: String, at: Date
    }
    /// The user's and the manager's words, and what each draft after the first says of itself.
    private var lines: [Line] {
        let talk = (task.talk ?? []).filter { $0.draft < upTo }.map { ($0.who as TreeTalk.Who?, $0.words, $0.at) }
        let drawn = (task.drafts ?? []).filter { (2...upTo).contains($0.number) }.map {
            (nil as TreeTalk.Who?, $0.words, $0.made)
        }
        return (talk + drawn).sorted { $0.2 < $1.2 }.enumerated().map {
            Line(id: $0, who: $1.0, words: $1.1, at: $1.2)
        }
    }

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Metrics.inset, verticalSpacing: Metrics.gapWide) {
            ForEach(lines) { line in
                GridRow {
                    who(line.who).gridColumnAlignment(.trailing)
                    Text(verbatim: line.words).font(.ui(TextSize.body)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    Text(verbatim: LimitStop.clock(line.at)).font(.ui(TextSize.row).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder private func who(_ who: TreeTalk.Who?) -> some View {
        switch who {
        case .user: Text("You").font(.ui(TextSize.body)).foregroundStyle(.secondary)
        case .manager: logo(stage.managerAgent)
        case nil: logo(stage.app.chat(of: task)?.agent ?? task.agent ?? stage.app.settings[SettingKeys.defaultAgent])
        }
    }
    private func logo(_ agent: String) -> some View {
        AgentLogo(app: stage.app, agent: agent).alignmentGuide(.firstTextBaseline) { $0[.bottom] - Metrics.lineGap }
            .accessibilityLabel(stage.app.catalog.name(agent))
    }
}

/// The ways to choose from, side by side where there is room: the picture, its letter and name, and why.
private struct DraftOptions: View {
    let options: [TreeDraft.Option], picked: String?, wide: Bool
    let pick: (String) -> Void

    var body: some View {
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: Metrics.gapWide, alignment: .top),
            count: wide ? min(max(options.count, 2), 3) : 1)
        LazyVGrid(columns: columns, alignment: .leading, spacing: Metrics.gapWide) {
            ForEach(Array(options.enumerated()), id: \.offset) { at, option in
                OptionCard(letter: StageChoices.letter(at), option: option, picked: option.name == picked) {
                    pick(option.name)
                }
            }
        }
    }

    private struct OptionCard: View {
        let letter: String, option: TreeDraft.Option, picked: Bool, pick: () -> Void
        @State private var hovered = false
        var body: some View {
            Button(action: pick) {
                VStack(alignment: .leading, spacing: Metrics.gapWide) {
                    if let path = option.picture { DraftPicture(path: path).frame(maxWidth: .infinity) }
                    VStack(alignment: .leading, spacing: Metrics.lineGap) {
                        HStack(alignment: .firstTextBaseline, spacing: Metrics.gap) {
                            Text(verbatim: letter).foregroundStyle(.tertiary).accessibilityHidden(true)
                            Text(verbatim: option.name).fontWeight(.medium)
                        }
                        .font(.ui(TextSize.body))
                        if let why = option.why {
                            Text(verbatim: why).font(.ui(TextSize.row)).foregroundStyle(.secondary)
                        }
                    }
                    .multilineTextAlignment(.leading)
                }
                .padding(Metrics.inset).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .buttonStyle(
                ChoiceCardStyle(
                    ground: picked ? Color.accentColor.opacity(Metrics.unlit) : Color(nsColor: .fillRest),
                    hovered: hovered)
            )
            .overlay { if picked { DraftEdge(color: .accentColor) } }
            .onHover { hovered = $0 }
            .accessibilityElement(children: .combine).accessibilityAddTraits(picked ? .isSelected : [])
        }
    }
}

/// Pictures only to look at, what is new with a green line round it.
struct DraftViews: View {
    struct Picture: Equatable { var name: String, path: String, isNew: Bool }
    let views: [Picture]

    var body: some View {
        HStack(alignment: .top, spacing: Metrics.gapWide) {
            ForEach(Array(views.enumerated()), id: \.offset) { _, view in
                VStack(spacing: Metrics.gap) {
                    DraftPicture(path: view.path).padding(Metrics.gapWide).frame(maxWidth: .infinity)
                        .background(
                            Color(nsColor: .fillRest),
                            in: RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous)
                        )
                        .overlay { if view.isNew { DraftEdge(color: .textGreen) } }
                    Text(verbatim: view.name).font(.ui(TextSize.row)).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct DraftEdge: View {
    let color: Color
    var body: some View {
        RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous)
            .strokeBorder(color, lineWidth: Metrics.strokeBold).allowsHitTesting(false)
    }
}

/// A picture of a draft, whole, from the copy Kelp keeps.
private struct DraftPicture: View {
    let path: String
    @State private var image: NSImage?
    @State private var isMissing = false
    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
                    .frame(maxWidth: image.size.width, maxHeight: min(image.size.height, Metrics.chatPicture))
            } else if isMissing {
                Text("No picture").font(.ui(TextSize.row)).foregroundStyle(.secondary)
            } else {
                Color.clear.frame(height: Metrics.chatPictureRow)
            }
        }
        .accessibilityHidden(true)
        .task(id: path) {
            let data = await Task.detached { [path] in FileManager.default.contents(atPath: path) }.value
            image = data.flatMap(NSImage.init(data:))
            isMissing = image == nil
        }
    }
}

/// What the user can have or leave out, whichever way they pick: a green tick for what is in, a dim ring for the rest.
private struct DraftParts: View {
    let parts: [TreeDraft.Part], toggle: (String) -> Void
    var body: some View {
        PictureRows {
            ForEach(parts, id: \.name) { part in
                Button {
                    toggle(part.name)
                } label: {
                    HStack(spacing: Metrics.gap) {
                        Image(systemName: part.isOn ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(part.isOn ? Color.textGreen : Color(nsColor: .tertiaryLabelColor))
                        Text(verbatim: part.name).foregroundStyle(part.isOn ? .primary : .secondary)
                    }
                    .font(.ui(TextSize.body)).contentShape(Rectangle())
                }
                .buttonStyle(PointerButtonStyle())
                .accessibilityAddTraits(part.isOn ? [.isToggle, .isSelected] : .isToggle)
            }
        }
    }
}
