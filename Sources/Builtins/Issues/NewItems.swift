import Core
import Foundation
import KelpKit

/// What came to one list of a project, its pull requests or its issues, since the user last looked.
struct Arrivals: Equatable {
    /// The highest number read so far. A forge numbers a list's items in the order they're made, so one with a higher
    /// number has just come.
    private(set) var last: Int
    /// Those that came while the list wasn't on screen: the number on the panel's icon and on the list's switch.
    private(set) var unseen: Set<Int> = []
    /// Those not opened yet, whose rows are bold.
    private(set) var unopened: Set<Int> = []

    /// A project's first reading: what is there already isn't new.
    init(first open: [Int]) { last = open.max() ?? 0 }

    /// Takes the open items as read now. One that closed is no news any more.
    mutating func read(_ open: [Int], onScreen: Bool) {
        let came = open.filter { $0 > last }
        unseen = onScreen ? [] : unseen.union(came).intersection(open)
        unopened = unopened.union(came).intersection(open)
        last = max(last, open.max() ?? 0)
    }
    mutating func looked() { unseen = [] }
    mutating func opened(_ number: Int) {
        unseen.remove(number)
        unopened.remove(number)
    }

    /// As UIState keeps it.
    var json: JSONValue {
        func numbers(_ set: Set<Int>) -> JSONValue { .array(set.sorted().map(JSONValue.int)) }
        return .object(["last": .int(last), "unseen": numbers(unseen), "unopened": numbers(unopened)])
    }
    init?(_ kept: JSONValue?) {
        guard let last = kept?["last"]?.int else { return nil }
        func numbers(_ key: String) -> Set<Int> { Set(kept?[key]?.array?.compactMap(\.int) ?? []) }
        self.last = last
        unseen = numbers("unseen")
        unopened = numbers("unopened")
    }
}

/// The new pull requests and issues of each project, one per app. `PRWatch` tells it what it read, the panel which list
/// is on screen, and an item's tab that it was opened. Kept in UIState, so what came while Kelp was closed is new too.
@MainActor @Observable
final class NewItems {
    /// One list of a project.
    struct List: Hashable {
        let repo: String, kind: ForgeItemTab.Kind
        fileprivate var key: String { "issues.new/\(repo)/\(kind.rawValue)" }
    }

    @ObservationIgnored private unowned let app: AppModel
    private var lists: [List: Arrivals] = [:]
    /// The list on screen: what it has is seen, and so is what comes to it.
    @ObservationIgnored var showing: List? {
        didSet { if let showing, showing != oldValue { change(showing) { $0.looked() } } }
    }

    init(app: AppModel) { self.app = app }
    static func of(_ app: AppModel) -> NewItems { app.part { NewItems(app: app) } }

    func unseen(_ list: List) -> Set<Int> { lists[list]?.unseen ?? [] }
    func unopened(_ list: List) -> Set<Int> { lists[list]?.unopened ?? [] }

    /// Takes the numbers of the list's open items, as just read.
    func read(_ open: [Int], of list: List) {
        guard kept(list) != nil else { return keep(Arrivals(first: open), list) }
        change(list) { $0.read(open, onScreen: showing == list) }
    }
    func opened(_ number: Int, in list: List) { change(list) { $0.opened(number) } }

    private func kept(_ list: List) -> Arrivals? { lists[list] ?? Arrivals(app.uiState[list.key]) }
    private func change(_ list: List, _ edit: (inout Arrivals) -> Void) {
        guard var arrivals = kept(list) else { return }
        edit(&arrivals)
        if arrivals != lists[list] { keep(arrivals, list) }
    }
    private func keep(_ arrivals: Arrivals, _ list: List) {
        lists[list] = arrivals
        app.uiState[list.key] = arrivals.json
    }
}

/// A project's open issues, for the panel and the count on its icon.
extension IssuesEvent: Pushed {
    package var key: String { repo }
    package static var forgottenWith: WatchTopic? { .issues }

    /// Returns a project's open issues as `PRsEvent.open` does its pull requests: as the project's watch last read
    /// them, asked for again with `again`, or read once from the forge before any reading has landed.
    @MainActor static func open(_ repo: String, in app: AppModel, again: Bool) async throws -> [GitHub.Issue] {
        guard let read = app.latest(IssuesEvent.self, repo) else {
            return try await app.get(GitHubIssues(repoId: repo, filter: "open"))
        }
        if again { app.watchAgain(.issues, repo) }
        if let error = read.error { throw RPCError.internalError(error) }
        return read.issues ?? []
    }
}
