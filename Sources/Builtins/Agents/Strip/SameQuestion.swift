// Which waiting chats ask the very same permission, so one card answers them together.
import Core
import Foundation

/// Groups the chats that ask the same permission: the same words, case and runs of spaces aside, in the same project.
/// The same command in another project runs other code, so it never joins. A question with answers to pick, or one
/// waiting for a reply, keeps its own card, as its answer can differ by chat, and so does a plan.
@MainActor
enum SameQuestion {
    static func words(_ question: String) -> String {
        question.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// `asking` split into the places a card counts in "1 of N", oldest first: each group asking the same permission
    /// is one place, every other chat one alone. `project` says which project a chat works in. `apart` holds the
    /// chats the user took one by one, with the question they asked then.
    static func places(
        _ asking: [Session], project: (Session) -> String?, apart: [String: String] = [:]
    ) -> [[Session]] {
        var places: [[Session]] = [], at: [String: Int] = [:]
        for s in asking.sorted(by: { ($0.since) < ($1.since) }) {
            guard StripCardKind.of(s) == .permission, s.summary != PlanAsk.question, apart[s.id] != s.summary,
                let project = project(s)
            else {
                places.append([s])
                continue
            }
            let key = project + "\n" + words(s.summary)
            if let i = at[key] { places[i].append(s) } else { (at[key], places) = (places.count, places + [[s]]) }
        }
        return places
    }

    /// The place `id` stands in, or nil when it doesn't ask.
    static func place(of id: String, in places: [[Session]]) -> Int? {
        places.firstIndex { $0.contains { $0.id == id } }
    }
}
