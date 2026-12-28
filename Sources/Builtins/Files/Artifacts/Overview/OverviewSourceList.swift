import AppKit
import Core
import DesignKit
import KelpKit

/// The column of sources on the left of Artifacts Overview, as Finder's sidebar is: every page, those waiting for the
/// user, the pinned and the archived ones, then each project with pages, each kind of page and each tag. A row says
/// how many pages it holds; Waiting for You says it in orange while something waits. Choosing a row shows its pages; a
/// tag's menu dresses it (Edit Tag…).
@MainActor
final class OverviewSourceList: SourceList<OverviewSource>, NSMenuDelegate {
    private let model: OverviewModel

    init(model: OverviewModel) {
        self.model = model
        super.init(label: String(localized: "Sources"), chosen: { model.source }, choose: { model.source = $0 })
        table.menu = NSMenu()
        table.menu?.delegate = self
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard rows.indices.contains(table.clickedRow), case .source(.tag(let tag)) = rows[table.clickedRow] else {
            return
        }
        let model = self.model
        menu.add(String(localized: "Edit Tag…")) {
            Task {
                guard let style = await TagEditor.ask(tag, style: model.styles[tag]) else { return }
                model.setStyle(style == TagStyle() ? nil : style, for: tag)
            }
        }
    }

    /// Lists the sources for `pages`, keeping the chosen one chosen.
    func show(_ pages: [OverviewPage]) {
        let busy = model.busy
        // Now shows while an agent works with a page: an empty row would only say that none does.
        let fixed: [OverviewSource] =
            [.all] + (pages.contains { busy.contains($0.id) } ? [.now] : []) + [.waiting, .pinned, .archive]
        let projects = OverviewPages.projects(pages), kinds = OverviewPages.kinds(pages)
        var next = fixed.map(Row.source)
        // The project on screen stays listed while its pages are on their way.
        let shownProjects = projects + (model.source.project.map { projects.contains($0) ? [] : [$0] } ?? [])
        if !shownProjects.isEmpty {
            next += [.heading(String(localized: "Projects"))] + shownProjects.map { .source(.project($0)) }
        }
        if !kinds.isEmpty { next += [.heading(String(localized: "Kinds"))] + kinds.map { .source(.kind($0)) } }
        let tags = OverviewPages.tags(pages)
        if !tags.isEmpty { next += [.heading(String(localized: "Tags"))] + tags.map { .source(.tag($0)) } }
        // Now coming or going is the only change: it fades in or out, and the rows under it slide rather than jump.
        let counts = OverviewPages.counts(pages, next.compactMap(\.source), pinned: model.pinned, busy: busy)
        show(next, counts: counts, fading: .source(.now))
    }

    override func view(for source: OverviewSource) -> NSView {
        cell(icon(source), title(source), source, waits: source == .waiting)
    }

    func title(_ source: OverviewSource) -> String {
        switch source {
        case .all: String(localized: "All")
        case .now: String(localized: "Now")
        case .waiting: String(localized: "Waiting for You")
        case .pinned: String(localized: "Pinned")
        case .archive: String(localized: "Archived")
        case .project(let repo): model.projectName(repo)
        case .kind(let kind): Artifacts.Kind(rawValue: kind).map(ArtifactStart.title) ?? String(localized: "Pages")
        case .tag(let tag): tag
        case .changed: String(localized: "Changed by the Agent")
        }
    }

    private func icon(_ source: OverviewSource) -> NSView {
        let view = NSImageView()
        view.imageScaling = .scaleProportionallyUpOrDown
        view.widthAnchor.constraint(equalToConstant: Metrics.iconSlot).isActive = true
        view.heightAnchor.constraint(equalToConstant: Metrics.iconSlot).isActive = true
        if case .project(let repo) = source, let path = model.app.repo(repo)?.path {
            ProjectIcon.show(path, in: view, app: model.app)
            return view
        }
        if case .tag(let tag) = source, let emoji = model.styles[tag]?.emoji {
            let label = NSTextField.label(emoji, font: .ui(TextSize.row))
            label.alignment = .center
            label.widthAnchor.constraint(equalToConstant: Metrics.iconSlot).isActive = true
            return label
        }
        let symbol: String =
            switch source {
            case .all: "doc.richtext"
            case .now: "bolt"
            case .waiting: "checklist"
            case .pinned: "pin"
            case .archive: "archivebox"
            case .kind(let kind): ArtifactCells.symbol(kind)
            case .project: "folder"
            case .tag(let tag): model.styles[tag]?.symbol ?? "number"
            case .changed: "arrow.uturn.backward"
            }
        view.image = .symbol(symbol)
        view.symbolConfiguration = .chrome()
        if case .tag(let tag) = source {
            view.contentTintColor = model.styles[tag]?.color?.ns ?? .secondaryLabelColor
        } else {
            view.contentTintColor = .secondaryLabelColor
        }
        view.imageScaling = .scaleNone
        return view
    }
}

extension OverviewSource {
    var project: String? {
        if case .project(let repo) = self { return repo }
        return nil
    }
}
