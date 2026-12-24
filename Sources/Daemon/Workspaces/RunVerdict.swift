import Core
import Foundation
import GRDB

/// What a routine's agent says of its run, in the last line of its reply: it found nothing new, or it couldn't do the
/// work. The words are asked for after the routine's prompt (`note`). They are words and not a command, because an
/// agent may have to ask before it runs one, with nobody there to answer. A reply without them is a run like any other.
enum RunVerdict: Codable, Sendable, Equatable {
    case quiet(String), failed(String)

    static let note = """
        (Kelp started you on a schedule, and nobody is watching. If there was nothing new to tell, end your reply \
        with the line `[quiet]` and what you looked at in a few words: the user isn't notified. If you couldn't do \
        the work, end it with the line `[failed]` and why in a few words. Otherwise write neither.)
        """

    /// Reads the last line of `reply`, whatever Markdown it is dressed in. nil when it says neither.
    init?(reply: String) {
        let dress = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "`*_>-"))
        guard
            let last = reply.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: dress) })
                .last(where: { !$0.isEmpty })
        else { return nil }
        func said(_ mark: String) -> String? {
            guard let found = last.range(of: mark, options: [.anchored, .caseInsensitive]) else { return nil }
            return String(last[found.upperBound...].trimmingCharacters(in: dress.union([":"])).prefix(200))
        }
        if let words = said("[quiet]") {
            self = .quiet(words)
        } else if let why = said("[failed]") {
            self = .failed(why.isEmpty ? String(localized: "The agent couldn't do it") : why)
        } else {
            return nil
        }
    }

    var isQuiet: Bool { if case .quiet = self { true } else { false } }
    /// Why the run failed; nil when it didn't.
    var failure: String? { if case .failed(let why) = self { why } else { nil } }
}

extension Store {
    /// Whether the session is a routine's run that hasn't ended. What its chat says later is no run's verdict.
    func isOpenRun(_ session: String) -> Bool {
        look("the run of \(session)") {
            try $0.db.read { try Routine.Run.filter(Routines.isOpen && Column("sessionId") == session).fetchOne($0) }
        } != nil
    }
}
