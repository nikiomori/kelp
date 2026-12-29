import Foundation

/// What an agent is doing with a task, worked out from its chats (never stored): the most urgent of them.
public enum TaskWork: Int, Comparable, Sendable {
    /// No chat, or none that's on.
    case none
    /// Its chats are done or stopped: the work waits for the person's look.
    case review
    /// A chat works (or sleeps, paused, in the middle of it).
    case working
    /// A chat failed.
    case failed
    /// A chat asks the person something.
    case asks

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    /// The work of a task whose chats are `chats` (missing ones are gone and count for nothing).
    public static func of(_ chats: [Session]) -> TaskWork {
        chats.map { chat -> TaskWork in
            switch chat.status {
            case .waiting: .asks
            case .error: .failed
            case .working, .paused: .working
            case .done, .idle, .exited: .review
            }
        }.max() ?? .none
    }
}

/// One task as the lists show it: the line, its page and project, and the work of its chats.
public struct TaskRow: Equatable, Sendable {
    public let task: TaskLine
    public var page: TaskPage, repo: String
    public var work: TaskWork
    /// The `#words` in the line, as tags: found once, as every list with a tag asks each row for them.
    public let tags: [String]

    public init(task: TaskLine, page: TaskPage, repo: String, work: TaskWork) {
        (self.task, self.page, self.repo, self.work) = (task, page, repo, work)
        // The line is asked first: its title is made with a regular expression, for each row of each list.
        tags =
            task.text.utf8.contains(UInt8(ascii: "#"))
            ? task.title.matches(of: TaskLines.tag.regex).map { String($0.output.1).lowercased() } : []
    }

    public var id: String { Self.id(page.path, task) }
    /// The id of the row of `task` on the page `path`: its own id, or its line while it has none.
    public static func id(_ path: String, _ task: TaskLine) -> String { "\(path)#\(task.id ?? String(task.line))" }
    /// The section the line is under on the project's list, the group it is one of, or else its page and section.
    public var place: String {
        if page.isList == true { return task.section ?? page.title }
        if page.group == true { return page.title }
        return [page.title, task.section].compactMap { $0 }.joined(separator: " › ")
    }
    /// True while the person's turn is up: an agent asks, a proposal waits to be taken, or the work waits for a look.
    public var waitsForYou: Bool { task.state == .open && (task.proposed == true || work == .asks || work == .review) }
}

/// The lists of the Tasks tab and the panel's Tasks source: which rows each holds, in what groups.
public enum TaskSource: Hashable, Sendable {
    /// Lines under the first heading of a project's list.
    case inbox
    /// Lines an agent works on, or that wait for the person.
    case now
    /// Lines whose turn is the person's.
    case waiting
    /// Every open line.
    case all
    /// Done and cancelled lines, by day.
    case journal
    case project(String)
    case tag(String)

    /// Whether `row` belongs to the list.
    public func holds(_ row: TaskRow) -> Bool {
        // The lists show tasks; a step set in under one shows only once its turn comes (now, waiting, journal).
        let open = row.task.state == .open, task = open && row.task.depth == 0
        switch self {
        case .inbox: return task && row.page.isList == true && row.task.section == row.page.inbox
        case .now: return open && (row.work != .none || row.waitsForYou)
        case .waiting: return row.waitsForYou
        case .all: return task
        case .journal: return !open
        case .project(let repo): return task && row.repo == repo
        case .tag(let tag): return task && row.tags.contains(tag)
        }
    }
}

public enum TaskViews {
    /// The rows of `pages` (by project) with the work of their chats, as `session` finds them.
    public static func rows(_ pages: [(repo: String, pages: [TaskPage])], session: (String) -> Session?) -> [TaskRow] {
        pages.flatMap { repo, pages in
            pages.flatMap { page in
                page.tasks.map { task in
                    TaskRow(
                        task: task, page: page, repo: repo, work: .of((task.chats ?? []).compactMap(session)))
                }
            }
        }
    }

    /// Whether `row` is found by the search `find`, in the list and on the board alike: it has every `#tag` named, and
    /// its title, page or project holds the other words.
    public static func matches(_ row: TaskRow, find: String, projectName: (String) -> String = { $0 }) -> Bool {
        let words = find.split(separator: " ")
        let tags = words.filter { $0.hasPrefix("#") }.map { $0.dropFirst().lowercased() }
        let text = words.filter { !$0.hasPrefix("#") }.joined(separator: " ")
        let held = "\(row.task.title) \(row.page.title) \(projectName(row.repo))"
        return tags.allSatisfy(row.tags.contains) && (text.isEmpty || held.localizedCaseInsensitiveContains(text))
    }

    /// The rows of `source` whose words hold `find` (a `#word` asks for that tag), in groups with their titles.
    /// `Now` groups by whose turn it is; the journal by day (as the Artifacts panel groups pages); the rest by page.
    public static func sections(
        _ rows: [TaskRow], _ source: TaskSource, find: String = "", projectName: (String) -> String = { $0 },
        now: Date = Date(), calendar: Calendar = .current, day: (Double) -> String
    ) -> [(title: String, rows: [TaskRow])] {
        let shown = rows.filter { source.holds($0) && matches($0, find: find, projectName: projectName) }
        switch source {
        case .now:
            let asks = shown.filter(\.waitsForYou), going = shown.filter { !$0.waitsForYou }
            return [(String(localized: "Waiting for You"), asks), (String(localized: "Working"), going)]
                .filter { !$0.rows.isEmpty }
        case .journal:
            var out: [(title: String, rows: [TaskRow])] = []
            // A box ticked on the page itself keeps no time of its own: the page's last save stands for it.
            let when = { (row: TaskRow) in row.task.at ?? row.page.modified ?? 0 }
            for row in shown.sorted(by: { when($0) > when($1) }) {
                let title = day(when(row))
                if out.last?.title == title { out[out.count - 1].rows.append(row) } else { out.append((title, [row])) }
            }
            return out
        default:
            // The project's name only when the list holds several.
            let several = Set(shown.map(\.repo)).count > 1
            var out: [(title: String, rows: [TaskRow])] = []
            for row in shown {
                let title = several ? "\(projectName(row.repo)) › \(row.place)" : row.place
                if let at = out.firstIndex(where: { $0.title == title }) {
                    out[at].rows.append(row)
                } else {
                    out.append((title, [row]))
                }
            }
            return out
        }
    }

    /// How many rows each of `sources` holds.
    public static func counts(_ rows: [TaskRow], _ sources: [TaskSource]) -> [TaskSource: Int] {
        Dictionary(uniqueKeysWithValues: sources.map { s in (s, rows.count(where: s.holds)) })
    }

    /// The tags in use on open lines, most used first.
    public static func tags(_ rows: [TaskRow]) -> [String] {
        rows.filter { $0.task.state == .open }.flatMap(\.tags).byCount()
    }
}

extension Sequence<String> {
    /// Each value once, the most frequent first, then by name: a list's projects, kinds or tags.
    public func byCount() -> [String] {
        Dictionary(map { ($0, 1) }, uniquingKeysWith: +).sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
    }
}

extension TaskRow {
    /// The word beside a task's mark: what the person would want to know of the work (`chat` its liveliest chat).
    public func word(_ chat: Session?) -> String {
        if task.proposed == true { return String(localized: "Proposed") }
        switch work {
        case .asks: return String(localized: "Asks you")
        case .failed: return String(localized: "Failed")
        case .working: return chat?.status == .paused ? String(localized: "Paused") : String(localized: "Working")
        case .review: return task.state == .open ? String(localized: "To Review") : ""
        case .none: return ""
        }
    }

    /// The file of the page the task grew into, if it did.
    public var grownPage: String? {
        task.page.map {
            URL(fileURLWithPath: page.path).deletingLastPathComponent().appendingPathComponent($0)
                .standardizedFileURL.path
        }
    }

    /// The page that shows the task: the one it grew into, or the one it is on.
    public var pageFile: String { grownPage ?? page.path }
}

/// What the table's Status column says of a task: worked out from its line and its chats, never picked.
public enum TaskStatus: Equatable, Sendable {
    case toDo, proposed, working, asks, failed, review, inPR, done, cancelled

    public var word: String {
        switch self {
        case .toDo: String(localized: "To do")
        case .proposed: String(localized: "Proposed")
        case .working: String(localized: "Agent working")
        case .asks: String(localized: "Asks")
        case .failed: String(localized: "Failed")
        case .review: String(localized: "To review")
        case .inPR: String(localized: "In PR")
        case .done: String(localized: "Done")
        case .cancelled: String(localized: "Cancelled")
        }
    }
    /// The person's turn, in orange: an agent asks, or proposed the task.
    public var needsYou: Bool { self == .asks || self == .proposed }
}

extension TaskRow {
    /// The task's status; `inPR` says whether a chat of it has its branch's pull request open.
    public func status(inPR: Bool) -> TaskStatus {
        switch task.state {
        case .done: return .done
        case .cancelled: return .cancelled
        case .open: break
        }
        if task.proposed == true { return .proposed }
        switch work {
        case .asks: return .asks
        case .failed: return .failed
        case _ where inPR: return .inPR
        case .working: return .working
        case .review: return .review
        case .none: return .toDo
        }
    }

    /// The page the task grew into, among its project's `pages`: by its folder, which a link's path (`/tmp` for
    /// `/private/tmp`) may spell otherwise.
    public func grown(in pages: [TaskPage]) -> TaskPage? {
        guard let folder = grownPage.map({ URL(fileURLWithPath: $0).deletingLastPathComponent().lastPathComponent })
        else { return nil }
        return pages.first { $0.slug == folder }
    }

    /// When the task last changed: its own page's save once it grew one, else when it was proposed or closed, else
    /// its page's save.
    public func edited(grown: TaskPage?) -> Double? { grown?.modified ?? task.at ?? page.modified }
}

extension TaskViews {
    /// The task a chat (`session`) was started for, among its project's `pages`.
    public static func task(of session: String, in pages: [TaskPage]) -> TaskLine? {
        pages.lazy.flatMap(\.tasks).first { $0.chats?.contains(session) == true }
    }

    /// Those of `sessions` that the tasks of `pages` name: only their news changes a row.
    public static func chats(of pages: [TaskPage], among sessions: [Session]) -> [Session] {
        let named = Set(pages.flatMap { $0.tasks.flatMap { $0.chats ?? [] } })
        return sessions.filter { named.contains($0.id) }
    }
}

extension TaskListNames {
    /// The list's title and first heading when a first task makes it, in the window's language.
    public static var localized: TaskListNames {
        TaskListNames(title: String(localized: "Tasks"), inbox: String(localized: "Inbox"))
    }
}
