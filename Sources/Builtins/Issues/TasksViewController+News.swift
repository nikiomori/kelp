import AppKit
import DesignKit

/// What is new in the panel (`NewItems`): the numbers on its switch, the bold rows, and which list is on screen, which
/// makes what it has seen.
extension TasksViewController {
    override func viewDidAppear() {
        super.viewDidAppear()
        onScreen = true
        look()
    }
    override func viewDidDisappear() {
        super.viewDidDisappear()
        onScreen = false
        look()
    }

    /// The project's list of `source`, as `NewItems` knows it; nil for a tracker's.
    private func news(_ source: Source) -> NewItems.List? {
        guard let repoId else { return nil }
        return switch source {
        case .pulls: .init(repo: repoId, kind: .pr)
        case .issues: .init(repo: repoId, kind: .issue)
        case .linear, .jira: nil
        }
    }

    /// Says which list is on screen: the one picked, once its own rows are up.
    func look() {
        let up = onScreen && listed == listKey(shown, filter.indexOfSelectedItem)
        NewItems.of(app).showing = up ? news(shown) : nil
    }

    /// The numbers on the switch and the rows follow what is new.
    func followNews() {
        track(owner: self, now: false) { [weak self] in
            self.map { vc in
                let new = NewItems.of(vc.app)
                return vc.sources.map { vc.news($0).map { [new.unseen($0), new.unopened($0)] } }
            }
        } changed: { [weak self] _ in
            guard let self else { return }
            countNews()
            redraw(IndexSet(integersIn: 0..<table.numberOfRows))
        }
    }

    /// Puts the number of new items on each list's part of the switch.
    func countNews() {
        for (index, item) in sources.enumerated() {
            let count = news(item).map { NewItems.of(app).unseen($0).count } ?? 0
            source.setCount(count > 0 ? count : nil, forSegment: index)
        }
    }

    /// Whether the row came since the project was first read and wasn't opened yet.
    func isNew(_ row: Row) -> Bool {
        guard let list = news(shown), let number = Self.number(row) else { return false }
        return NewItems.of(app).unopened(list).contains(number)
    }
    /// Whether the row's title is bold: a new item, or a PR that changed since it was last opened.
    func isNews(_ row: Row) -> Bool {
        if case .pr(let pr) = row, unseen.contains(pr.number) { return true }
        return isNew(row)
    }
}
