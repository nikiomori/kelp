import Core
import DesignKit
import KelpKit
import SwiftUI

/// What the manager knows about a project: the page it keeps, so it sends a task to the right place without reading the
/// code again. The user adds to it in the field, and Edit opens the file itself. It opens from the menu of the
/// manager's logo.
struct ProjectStage: View {
    let stage: Stage, project: Repo
    @State private var failed: String?
    /// Stops watching when this page goes.
    @State private var watched: Watched?
    private var app: AppModel { stage.app }
    private var page: ProjectPage.Result? { stage.place.known[project.id] }

    var body: some View {
        StageFrame(below: stage.below) {
            head
        } content: {
            let written = ProjectNotes(page?.text ?? "").sections.filter { !$0.lines.isEmpty }
            if let failed, page == nil {
                FailureLine(failed) { Task { await load() } }
            } else if !written.isEmpty {
                let half = (written.count + 1) / 2
                let way =
                    stage.wide
                    ? AnyLayout(HStackLayout(alignment: .top, spacing: Metrics.pageInset))
                    : AnyLayout(VStackLayout(alignment: .leading, spacing: Metrics.inset))
                way {
                    column(written.prefix(half))
                    column(written.dropFirst(half))
                }
            } else if page != nil {
                StageWords(
                    words: String(
                        localized: """
                            Nothing yet. The manager writes here what it finds out while it plans work in this project.
                            """), quiet: true)
            }
        } foot: {
            StageField(
                hint: String(localized: "Tell the manager something about \(project.name)"),
                words: stage.place.draft(project.id).words, send: tell)
            OtherButton(String(localized: "Edit (a page)", defaultValue: "Edit"), act: edit)
        }
        // Read again as the file changes, whoever wrote in it.
        .task(id: page.map { app.latest(FileEvent.self, $0.path)?.stamp }) { await load() }
    }

    private var head: some View {
        HStack(spacing: Metrics.gapWide) {
            Image(nsImage: ProjectIcon.image(for: project.path, app: app)).resizable().scaledToFit()
                .frame(width: Metrics.iconSlot, height: Metrics.iconSlot).accessibilityHidden(true)
            Text("What the manager knows about \(project.name)").font(.ui(TextSize.title, weight: .bold))
                .lineLimit(stage.wide ? 1 : 2).accessibilityAddTraits(.isHeader)
            Spacer(minLength: Metrics.gapWide)
            Group {
                if let changed = page?.changed { Text(verbatim: Self.changed(changed)) }
                Button(stage.back.words, action: stage.back.go).buttonStyle(PointerButtonStyle())
            }
            .font(.ui(TextSize.body)).foregroundStyle(.secondary).fixedSize()
        }
        .frame(minHeight: TextSize.of(Metrics.control))
    }

    private func column(_ sections: ArraySlice<ProjectNotes.Section>) -> some View {
        VStack(alignment: .leading, spacing: Metrics.inset) {
            ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                VStack(alignment: .leading, spacing: Metrics.gapTight) {
                    Text(verbatim: Self.name(section.title)).font(.ui(TextSize.row, weight: .medium))
                        .foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
                    ForEach(Array(section.lines.enumerated()), id: \.offset) { _, line in KnownLine(line: line) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// When the page changed last: "Changed just now", "Changed 5 min. ago".
    static func changed(_ at: Date, now: Date = Date()) -> String {
        guard now.timeIntervalSince(at) >= 60 else { return String(localized: "Changed just now") }
        let ago = at.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated))
        return String(localized: "Changed \(ago)")
    }

    /// A heading of the file in Kelp's language. One the user wrote is as they wrote it.
    static func name(_ title: String) -> String {
        switch ProjectNotes.Part(rawValue: title) {
        case .what: String(localized: "What it is")
        case .places: String(localized: "Where things are")
        case .lands: String(localized: "How work lands here")
        case .told: String(localized: "From you")
        case nil: title
        }
    }

    private func load() async {
        let (page, error) = await app.tryCall(ProjectPage(repoId: project.id))
        failed = error
        if let page { take(page) }
    }
    private func take(_ page: ProjectPage.Result) {
        stage.place.known[project.id] = page
        if watched == nil { watched = Watched(.file, in: app) }
        watched?.key = page.path
    }

    /// Writes the user's words on the page as they are. They wait in the field when that failed.
    private func tell() {
        let id = project.id, place = stage.place, words = place.drafts[id]?.words ?? ""
        guard !words.allSatisfy(\.isWhitespace) else { return }
        place.drafts[id]?.words = ""
        Task {
            if let page = await app.call(ProjectKnow(repoId: id, told: words)) { return take(page) }
            if place.drafts[id]?.words.isEmpty != false { place.drafts[id, default: .init()].words = words }
        }
    }
    private func edit() {
        Task {
            guard let page = await app.call(ProjectKnow(repoId: project.id)) else { return }
            app.workbench.open(files: [URL(fileURLWithPath: page.path)])
            app.workbench.bringToFront()
        }
    }
}

/// A line of the page: words, or an entry of a list, with the places in it as code.
private struct KnownLine: View {
    let line: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.gap) {
            if isEntry { Text(verbatim: "•").foregroundStyle(.secondary).accessibilityHidden(true) }
            Text(words).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        .font(.ui(TextSize.body))
    }

    private var isEntry: Bool { line.hasPrefix("- ") || line.hasPrefix("* ") }
    /// An agent wrote it, so a link in it is only its words.
    private var words: AttributedString {
        let text = isEntry ? String(line.dropFirst(2)) : line
        do {
            var words = try AttributedString(
                markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
            for run in words.runs {
                words[run.range].link = nil
                guard run.inlinePresentationIntent?.contains(.code) == true else { continue }
                words[run.range].font = .uiMono(TextSize.row)
                words[run.range].backgroundColor = Color(nsColor: .fillRest)
            }
            return words
        } catch { return AttributedString(text) }
    }
}
