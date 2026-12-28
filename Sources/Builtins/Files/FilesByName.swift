import AppKit
import Core
import DesignKit
import KelpKit
import WorkbenchKit

/// A search by file name, read word by word as in a terminal. `swift daemon` keeps paths holding all the words,
/// `Sources/Daemon/` keeps a folder, `!test` leaves out paths with a word, and `:changed` keeps what git has touched.
struct NameFilter: Equatable {
    private(set) var wanted: [String] = [], left: [String] = [], changedOnly = false

    init(_ query: String) {
        for word in Self.folded(query).split(separator: " ").map(String.init) {
            if word == ":changed" {
                changedOnly = true
            } else if word.hasPrefix("!"), word.count > 1 {
                left.append(String(word.dropFirst()))
            } else {
                wanted.append(word)
            }
        }
    }

    var isEmpty: Bool { wanted.isEmpty && left.isEmpty && !changedOnly }

    /// Lowercases and composes text, because a name on disk may spell й as и + ˘ while typing gives one character.
    /// Folded text can then be compared code unit by code unit.
    static func folded(_ text: String) -> String { text.lowercased().precomposedStringWithCanonicalMapping }

    /// Pass `folded: true` when the path went through `folded` already. The search is `.literal`, because comparing
    /// Character by Character took 360 ms per key in 200k paths.
    func matches(_ path: String, folded done: Bool = false, changed: @autoclosure () -> Bool) -> Bool {
        let key = done ? path : Self.folded(path)
        func has(_ word: String) -> Bool { key.range(of: word, options: .literal) != nil }
        return wanted.allSatisfy(has) && !left.contains(where: has) && (!changedOnly || changed())
    }
}

extension FilesPanel {
    /// The most matches shown, because more folders opening at once would hold up typing. More words in the search
    /// narrow it, so the rest can show.
    private nonisolated static let mostShown = 2000

    private var nameFilter: NameFilter? {
        byName ? Optional(NameFilter(search.stringValue)).flatMap { $0.isEmpty ? nil : $0 } : nil
    }
    var isNarrowed: Bool { nameFilter != nil }

    /// Returns the first `mostShown` of `paths` that `filter` keeps. `low` holds the same paths after
    /// `NameFilter.folded`.
    nonisolated static func kept(_ paths: [String], _ low: [String], by filter: NameFilter, changed: Set<String>)
        -> [String]
    {
        let kept = paths.indices.lazy.filter {
            filter.matches(low[$0], folded: true, changed: changed.contains(paths[$0]))
        }
        return Array(kept.prefix(mostShown).map { paths[$0] })
    }

    /// Narrows the tree as the name filter is typed, or as new files are `listed`, and shows all of it once the filter
    /// is empty. The tree is worked out off the main thread, because each key checks every path, and the newest search
    /// wins.
    func narrowTree(listed: Bool = false) {
        guard let (paths, ignored) = shownPaths else { return }
        listing += 1   // a listing still being worked out was for the old tree
        narrowing?.cancel()
        let filter = nameFilter, known = lowered.of == paths ? lowered.paths : nil   // fold the paths once per listing
        let changed = Set(status.keys), ticket = listing
        narrowing = Task {
            let (low, tree) = await Task.detached {
                guard let filter else { return (known, FileNode.tree(paths, ignored: ignored ?? [])) }
                let low = known ?? paths.map(NameFilter.folded)
                return (low, FileNode.tree(Self.kept(paths, low, by: filter, changed: changed)))
            }.value
            // A newer key or listing came in, or a rename began, which reads the files after.
            guard !Task.isCancelled, ticket == listing, !listed || renaming == nil else { return }
            if let low { lowered = (paths, low) }
            if listed {
                showTree(tree, base: nil)
            } else {
                swap(tree, base: filter == nil ? (paths, ignored ?? []) : nil)
            }
            sayNoMatches(filter != nil && tree.isEmpty)
        }
    }

    /// Says, over the emptied tree, that no name matched, as a search of contents does (only while names are searched,
    /// because a contents search says it itself).
    func sayNoMatches(_ none: Bool) {
        guard byName else { return }
        let query = search.stringValue.trimmingCharacters(in: .whitespaces)
        noResults.show(
            none ? String(localized: "No Matches for “\(query)”") : nil, symbol: "magnifyingglass",
            buttons: [clearButton()])
    }

    /// Puts `tree` in the shown one's place by taking its rows out and putting the new ones in: the outline then fills
    /// the rows it has, where a reload makes each anew, for every letter typed.
    private func swap(_ tree: [FileNode], base: (paths: [String], ignored: [String])?) {
        outline.beginUpdates()
        outline.removeItems(at: IndexSet(nodes.indices), inParent: nil, withAnimation: [])
        nodes = tree
        treeBase = base
        outline.insertItems(at: IndexSet(tree.indices), inParent: nil, withAnimation: [])
        outline.endUpdates()
        if isNarrowed { outline.expandItem(nil, expandChildren: true) }
        revealPending()
    }

    /// An empty folder says so where the tree would be, with the way to start one.
    func showNoFiles() {
        let add = ClosureButton(title: String(localized: "New File")) { [weak self] in self?.newFile() }
        loadError.show(String(localized: "No Files Yet"), symbol: "folder", buttons: [add])
    }

    var firstFileRow: Int? {
        (0..<outline.numberOfRows).first { (outline.item(atRow: $0) as? FileNode)?.children == nil }
    }

    /// Once the tree is narrowed, ↩ in the field opens the first file left, and ⇧↩ opens it beside.
    func openFirstOnReturn() {
        guard let event = NSApp.currentEvent, event.type == .keyDown else { return }
        let beside = event.modifierFlags.contains(.shift), narrowed = narrowing
        Task {
            await narrowed?.value
            openFirst(beside: beside)
        }
    }

    private func openFirst(beside: Bool) {
        guard isNarrowed, let row = firstFileRow, let node = outline.item(atRow: row) as? FileNode else { return }
        if beside {
            app.workbench.open(TabURI.file(root + "/" + node.path), split: .right)
        } else {
            openFile(node.path)
        }
    }

    func findByName() {
        searchBy(name: true)
        view.window?.makeFirstResponder(search)
        search.currentEditor()?.selectAll(nil)
    }

    /// Sets up the rows under the search bar: the replace field, and the label that says what's wrong with a pattern.
    func setUpSearchRows() {
        patternError.font = .ui(TextSize.caption)
        patternError.textColor = .textRed
        patternError.lineBreakMode = .byTruncatingTail
        patternError.isHidden = true
        (replaceField.cell as? NSSearchFieldCell)?.searchButtonCell?.isTransparent = true
        replaceButton.controlSize = .small
        replaceRow.spacing = Metrics.gap
        replaceRow.edgeInsets = NSEdgeInsets(top: 0, left: Metrics.inset, bottom: 0, right: Metrics.insetTrailing)
        replaceRow.isHidden = true
    }

    /// Sets up the magnifier menu in the search field, which chooses what to search, as in Finder and Mail. The choice
    /// is kept.
    func setUpSearchMode() {
        let menu = NSMenu()
        for (title, name) in [(String(localized: "File Names"), true), (String(localized: "File Contents"), false)] {
            menu.add(title) { [weak self] in self?.searchBy(name: name) }.state = byName == name ? .on : .off
        }
        (search.cell as? NSSearchFieldCell)?.searchMenuTemplate = menu
        search.placeholderString =
            byName ? String(localized: "Find File by Name") : String(localized: "Search in Files")
    }

    func searchBy(name: Bool) {
        guard name != byName else { return }
        byName = name
        UserDefaults.standard.set(name, forKey: "files.searchByName")
        setUpSearchMode()
        results.show([])
        narrowTree()
        showSearchOptions()
        if !name { runSearch() } else { showResults(false) }
        showReplace()
    }
}
