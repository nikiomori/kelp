import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import WorkbenchKit

/// A task's draft, before anything is built: the user picks one of its ways, or says in the field what should be
/// different, which goes to the manager. From the second draft on, the last one's picture is beside the new ones.
struct DraftAsks: View {
    let stage: Stage, need: OverviewNeed, tree: TaskTree, task: TreeTask
    private var app: AppModel { stage.app }
    private var chosen: Binding<OverviewPlace.Draft> { stage.place.draft(need.id) }
    private var shown: TreeDraft { task.draft ?? TreeDraft(words: "", options: []) }
    private var last: TreeDraft? { task.drafts?.last { $0.number < shown.number } }

    var body: some View {
        let draft = shown
        StageWords(words: draft.words)
        if !draft.options.isEmpty {
            DraftOptions(options: draft.options, picked: picked(draft), wide: stage.wide) {
                chosen.wrappedValue.picked[draft.number] = $0
            }
        }
        let views = Self.views(draft, after: last)
        if !views.isEmpty { DraftViews(views: views) }
        if !draft.parts.isEmpty {
            DraftParts(parts: parts(draft)) { chosen.wrappedValue.out.formSymmetricDifference([key(draft, $0)]) }
        }
        AskButtons {
            // Words typed ask for something else.
            MainButton(String(localized: "OK, Build It"), act: build).disabled(!isBlank)
            OtherButton(String(localized: "Not Needed"), act: drop)
            if let page = draft.page {
                OtherButton(String(localized: "Open the Page")) { [app] in app.workbench.open(TabURI.file(page)) }
            }
        }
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
    private var isBlank: Bool { chosen.wrappedValue.said.isBlank }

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
        guard isBlank else { return }
        let (app, tree, task, draft) = (app, tree, task, shown)
        let approve = TreeApprove(
            id: tree.id, task: task.id, draft: draft.number, option: picked(draft),
            parts: parts(draft).filter(\.isOn).map(\.name))
        stage.answer(need) { await app.call(approve) != nil }
    }

    /// Takes the task out. With it goes a goal that has nothing else.
    private func drop() {
        let (app, tree, task) = (app, tree, task)
        let isAll = !tree.tasks.contains { $0.id != task.id && $0.state != .dropped }
        stage.answer(need) {
            isAll
                ? await app.call(TreeTurn(id: tree.id, state: .stopped)) != nil
                : await app.call(TreeDrop(id: tree.id, task: task.id)) != nil
        }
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
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                OptionCard(option: option, picked: option.name == picked) {
                    pick(option.name)
                }
            }
        }
    }

    private struct OptionCard: View {
        let option: TreeDraft.Option, picked: Bool, pick: () -> Void
        @State private var hovered = false
        var body: some View {
            Button(action: pick) {
                VStack(alignment: .leading, spacing: Metrics.gapWide) {
                    if let path = option.picture { DraftPicture(path: path).frame(maxWidth: .infinity) }
                    VStack(alignment: .leading, spacing: Metrics.lineGap) {
                        Text(verbatim: option.name).font(.ui(TextSize.body, weight: .medium))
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

/// A picture an agent made, whole, from the copy Kelp keeps.
struct DraftPicture: View {
    let path: String
    /// The room it fills as far as its shape lets it. Without one it takes what there is.
    var room: CGSize?
    /// Across all of the place, only so much of it from its top is shown.
    var top: CGFloat?
    @State private var image: NSImage?
    @State private var isMissing = false
    var body: some View {
        Group {
            if let image, let top {
                Image(nsImage: image).resizable().scaledToFill()
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: top, maxHeight: top, alignment: .top)
                    .clipShape(RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous))
            } else if let image, let room {
                let scale = min(room.width / image.size.width, room.height / image.size.height, 1)
                Image(nsImage: image).resizable()
                    .frame(width: image.size.width * scale, height: image.size.height * scale)
            } else if let image {
                Image(nsImage: image).resizable().scaledToFit()
                    .frame(maxWidth: image.size.width, maxHeight: min(image.size.height, Metrics.chatPicture))
            } else if isMissing {
                Text("No picture").font(.ui(TextSize.row)).foregroundStyle(.secondary)
            } else {
                Color.clear.frame(width: room?.width, height: room?.height ?? Metrics.chatPictureRow)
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
