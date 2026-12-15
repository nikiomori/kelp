import AppKit
import Core
import DesignKit
import KelpKit

/// The Git page's Branches: every local branch with how far it is from main, opening on those with commits main
/// doesn't have. A click lists the branch's commits under the table. Read when shown, never before.
@MainActor
final class BranchesPlace: NSObject, NSSearchFieldDelegate {
    /// Which branches the table lists.
    enum Filter: Int, CaseIterable {
        case notInMain, inMain, all

        /// main itself is in neither of the first two: it is listed under All.
        func keeps(_ branch: BranchRow, base: String) -> Bool {
            switch self {
            case .notInMain: branch.ahead > 0
            case .inMain: branch.ahead == 0 && branch.name != base
            case .all: true
            }
        }
    }

    let table = KeyTable()
    let search = NSSearchField.filter(placeholder: String(localized: "Branch"))
    private(set) lazy var segments = CapsuleSegments(
        labels: Self.labels(nil), name: String(localized: "Branches"), target: self, action: #selector(filterChosen))
    private(set) lazy var bars = Bar.content([segments], [search])
    let content = NSSplitView()
    let detail = BranchDetailPane()

    private let app: AppModel, folder: () -> String?
    private let empty = EmptyStateView(), loading = LoadingView(rows: true)
    private(set) var list: GitBranchList.Result?
    private(set) var filter = Filter.notInMain, find = ""
    private(set) var shown: [BranchRow] = []
    private var reading: Task<Void, Never>?, readingCommits: Task<Void, Never>?
    private let typed = Debounce()
    private var divided = false

    init(app: AppModel, folder: @escaping () -> String?) {
        self.app = app
        self.folder = folder
        super.init()
        setUpTable()
        search.delegate = self
        search.widthAnchor.constraint(equalToConstant: Metrics.searchField).isActive = true
        segments.selectedSegment = filter.rawValue
        let listArea = NSView()
        listArea.pin(table.enclosingScrollView ?? NSScrollView())
        empty.place(in: listArea)
        loading.place(in: listArea)
        content.isVertical = false
        content.dividerStyle = .thin
        content.addArrangedSubview(listArea)
        content.addArrangedSubview(detail.view)
        content.setHoldingPriority(.defaultLow + 1, forSubviewAt: 1)   // a taller page gives the room to the table
        loading.show(String(localized: "Reading the branches…"))
    }

    /// "Not in main 29", "In main 225", "All 255"; no numbers before the first reading.
    static func labels(_ list: GitBranchList.Result?) -> [String] {
        let base = list?.base ?? "main"
        let words = [String(localized: "Not in \(base)"), String(localized: "In \(base)"), String(localized: "All")]
        guard let branches = list?.branches else { return words }
        return zip(words, Filter.allCases).map { word, filter in
            "\(word) \(branches.filter { filter.keeps($0, base: base) }.count)"
        }
    }

    /// The branches `filter` keeps whose name has `find`, in any case, newest first as read.
    static func rows(_ list: GitBranchList.Result, _ filter: Filter, find: String) -> [BranchRow] {
        list.branches.filter {
            filter.keeps($0, base: list.base) && (find.isEmpty || $0.name.localizedCaseInsensitiveContains(find))
        }
    }

    // MARK: Reading

    /// Reads the branches again. The rows on show stay until the answer comes.
    func read() {
        guard let folder = folder() else { return }
        reading?.cancel()
        reading = Task { [weak self, app] in
            let answer = await app.tryCall(GitBranchList(id: folder))
            guard !Task.isCancelled, let self else { return }
            if let list = answer.value { show(list) } else if let error = answer.error { showError(error) }
        }
    }

    func show(_ next: GitBranchList.Result) {
        let chosen = selected?.name
        list = next
        loading.show(nil)
        for (index, label) in Self.labels(next).enumerated() { segments.setLabel(label, forSegment: index) }
        nameColumns(base: next.base)
        refilter(keeping: chosen)
    }

    private func showError(_ error: String) {
        loading.show(nil)
        guard list == nil else { return Banner.show(error, style: .error) }
        content.arrangedSubviews.last?.isHidden = true
        empty.showError(
            String(localized: "Couldn’t Read the Branches"), text: error,
            buttons: [ClosureButton(title: String(localized: "Try Again")) { [weak self] in self?.read() }])
    }

    /// Lists what the filter and the search keep. The chosen branch stays chosen while it is listed, else the first
    /// is.
    private func refilter(keeping chosen: String?) {
        guard let list else { return }
        shown = Self.rows(list, filter, find: find)
        table.reloadData()
        if shown.isEmpty {
            table.deselectAll(nil)
        } else {
            let row = shown.firstIndex { $0.name == chosen } ?? 0
            table.selectRowIndexes([row], byExtendingSelection: false)
        }
        content.arrangedSubviews.last?.isHidden = shown.isEmpty
        showChosen()
        placeDivider()
        if !shown.isEmpty {
            empty.show(nil)
        } else if !find.isEmpty {
            empty.show(String(localized: "No Matches for “\(find)”"), symbol: "magnifyingglass")
        } else {
            empty.show(String(localized: "No Branches Here"), symbol: GitPageTab.symbol)
        }
    }

    /// The table takes two thirds at first, placed once with both parts on screen, as History's.
    func placeDivider() {
        guard !divided, !shown.isEmpty, content.bounds.height > 100 else { return }
        divided = true
        content.layoutSubtreeIfNeeded()
        content.setPosition(content.bounds.height * 0.66, ofDividerAt: 0)
    }

    // MARK: The chosen branch

    var selected: BranchRow? { shown.indices.contains(table.selectedRow) ? shown[table.selectedRow] : nil }

    /// Lists the chosen branch's commits under the table.
    func showChosen() {
        readingCommits?.cancel()
        guard let branch = selected, let folder = folder() else { return detail.show(nil, base: "", commits: []) }
        let base = list?.base ?? "main"
        detail.show(branch, base: base, commits: nil)
        guard branch.ahead > 0 else { return detail.show(branch, base: base, commits: []) }
        readingCommits = Task { [weak self, app] in
            let commits = await app.quiet(GitBranchCommits(id: folder, branch: branch.name))
            guard !Task.isCancelled, let self, selected?.name == branch.name else { return }
            detail.show(branch, base: base, commits: commits ?? [])
        }
    }

    // MARK: What is asked for

    @objc private func filterChosen() {
        guard let next = Filter(rawValue: segments.selectedSegment), next != filter else { return }
        filter = next
        table.scrollRowToVisible(0)
        refilter(keeping: selected?.name)
    }

    func controlTextDidChange(_ notification: Notification) {
        typed.after(Motion.appear) { [weak self] in self?.findNow() }
    }
    func findNow() {
        let next = search.stringValue.trimmingCharacters(in: .whitespaces)
        guard next != find else { return }
        find = next
        refilter(keeping: selected?.name)
    }
}
