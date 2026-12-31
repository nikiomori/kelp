import Core
import Foundation

/// How a turn begins and ends on the page. The agent's status comes by itself, and what was said as its file is read:
/// either may be here first. The page waits for both, so that all that changes at the end of a turn does so in one step
/// and nothing moves twice. Only the page waits: the chat's row, the sound and the banner go by the status.
extension ChatModel {
    /// The last turn, but for notes: what the user allowed stands after the run that asked for it, which goes on.
    var last: Turn? { turns.last { $0.note == nil } }

    /// What was sent and isn't in the conversation yet, oldest first. A changed message is, too, when the chat is back
    /// before it and its agent starts.
    var sent: [String] {
        if let edit = editing, let text = edit.sends, !turns.contains(where: { $0.id == edit.turn }) { return [text] }
        return sending.filter { !cameBack($0) }
    }

    /// The last turn read is over. It stays so while the next one begins, whose message isn't read yet.
    var isOver: Bool { lastOver == last?.id }
    /// The agent is through with its turn. Work it started may still run.
    var isThrough: Bool { !isOn || session?.answeredAtWork == true }

    /// The answers that are over. Words an error cut short are none, so the work before them stays open, nor are those
    /// before a question the agent goes on from.
    var answers: [String: ChatAnswer] {
        let all = ChatAnswer.all(turns, working: !isOver || stopped != nil)
        return isOver ? all : all.filter { !$0.value.last }   // the file may say so a moment before the agent does
    }

    /// The first message waits for the agent, which starts, or asks something before it does.
    var begins: Bool { conversation?.waiting?.isEmpty == false }

    /// The page says what the agent does, also as it starts, and until the line under its answer takes that place.
    var showsWork: Bool {
        guard !working else { return asks == nil }
        return switch session?.status {
        case .idle, .done: begins || isThrough && !isOver
        case .waiting: isThrough && !isOver
        default: false
        }
    }
    /// The agent hasn't begun with the user's message. There is room for what it does, so nothing moves as that comes.
    var startsSoon: Bool { !showsWork && asks == nil && (!sent.isEmpty || turns.last?.role == .user) }

    /// Reads the conversation as it changed or its agent is through. The end of the turn may be written later: that is
    /// one more change.
    func follow() async {
        await refresh()
        if isThrough, !isOver, await passed(.seconds(1)) { ends() }
    }

    /// The last turn is over once the agent is through and its end was read: an answer with all the words that were
    /// seen, or the place where the agent was stopped. One without either is over a second later.
    func ends(opens: Bool = false, began: Bool = false) {
        // At the first message its status may say a moment after its file that it works.
        guard isThrough, !began || last?.role != .user else { return }
        // Claude Code tells of its words by the paragraph. Stopped amid one, it writes that down a moment later: until
        // then the answer is what the daemon kept of it (`StoppedWords`).
        let goesOn = isClaude && session?.status == .idle && last?.id.hasPrefix("stopped-") == true
        let isWhole = !goesOn && (last?.over == false || last?.role == .agent && saying.isEmpty)
        let rested = session?.statusAt.map { Date().timeIntervalSince($0) } ?? 1
        guard opens || isWhole || rested >= 1 else { return }
        if !isOver { turnsKept.removeAll { $0.endTree == nil } }   // what it changed isn't read yet
        lastOver = last?.id
    }
}
