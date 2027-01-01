import Core
import DesignKit
import KelpKit
import SwiftUI

/// Something at work: a chat, a task with or without its chat yet.
struct OverviewWork: Identifiable {
    var session: Session?, tree: TaskTree?, task: TreeTask?
    /// Whether the manager is at it: at what the user said about its draft, or at why it is stuck.
    var isPassedOn = false
    var id: String { task.flatMap { task in tree.map { "\($0.id)/\(task.id)" } } ?? session?.id ?? "" }

    @MainActor func agent(_ app: AppModel) -> String? { session?.agent ?? task?.agent(in: app) }

    /// Since when it does what it does now.
    var since: Date? {
        if isPassedOn, task?.state == .drafted { return task?.talk?.last?.at }
        if session?.continueAt != nil { return nil }
        return session?.since
    }

    /// What happens with it now, in plain words. `lines` are the merges as they stand.
    @MainActor func does(_ lines: [MergeLine]) -> String {
        if isPassedOn { return String(localized: "With the manager") }
        if let task {
            switch task.state {
            case .planned: return String(localized: "Starts next")
            case .merging: return task.merging(in: lines)
            case .working where session != nil && task.isDrawn:
                let number = (task.draft?.number ?? 0) + 1
                return number == 1
                    ? String(localized: "Draws a draft") : String(localized: "Draws draft \(number)")
            default: break
            }
        }
        if let session, let at = LimitStop.continues(session) {
            return String(localized: "Continues at \(LimitStop.clock(at))")
        }
        return Self.does(session)
    }

    /// What a chat at work does now, as someone would say who never saw a command.
    @MainActor static func does(_ chat: Session?) -> String {
        guard let chat else { return String(localized: "Starting…") }
        if let line = chat.followLine ?? report(chat) { return line }
        let doing = chat.running != nil ? .running : chat.step?.doing
        switch doing {
        case .running: return ran(chat.running ?? chat.step?.what ?? "")
        case .editing, .writing: return String(localized: "Changes files")
        case .reading, .searching: return String(localized: "Reads the project")
        case nil: return String(localized: "Working")
        }
    }
    /// What it says itself that it does (`kelp report working "…"`): a turn begins without words on its row.
    @MainActor static func report(_ chat: Session) -> String? {
        guard chat.status == .working, !chat.answeredAtWork, !chat.summary.isEmpty else { return nil }
        return OverviewRow.line(chat.plain(chat.summary))
    }
    /// Whether only its last words say how far it is: it reports nothing and keeps no plan.
    @MainActor static func reads(_ chat: Session) -> Bool {
        chat.shownStatus == .working && !chat.answeredAtWork && report(chat) == nil && chat.plan?.items.isEmpty != false
    }
    /// By the words that aren't quoted, and not by a folder's name.
    static func ran(_ command: String) -> String {
        let words = command.replacing(/"[^"]*"|'[^']*'|\b(?:cd|ls|mkdir|rm|cat|rg|grep)\s[^;&|]*/, with: "")
        func has(_ any: Regex<Substring>) -> Bool { words.contains(any) }
        if has(/(?:^|[\s:])(?:tests?|e2e|pytest|jest|vitest|rspec|ctest)(?=$|[\s:;&|])/) {
            return String(localized: "Runs the tests")
        }
        if has(/(?:^|[\s:])(?:build|make|xcodebuild|tsc|webpack|compile)(?=$|[\s:;&|])/) {
            return String(localized: "Builds it")
        }
        return String(localized: "Runs a command")
    }
}
