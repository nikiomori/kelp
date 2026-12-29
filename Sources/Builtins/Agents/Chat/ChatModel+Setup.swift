import Agents
import Core
import Foundation
import KelpKit

/// What the agents offered, by agent, folder and login, and the commands and skills the user and the project have there
/// for those that don't say theirs.
@MainActor
final class ChatOffers {
    var byPlace: [[String]: SessionOffers.Offers] = [:], own: [[String]: [SessionOffers.Command]] = [:]
}

/// What the chat runs with, and changing it.
extension ChatModel {
    /// What is chosen and on its way, and what the chat ran with then, in the agent `pid`.
    struct Changing { var to: ChatChoice, from: ChatSetup?, pid: Int32?, id = UUID() }

    /// Whether the agent's model, effort and mode can be changed from here: on this Mac, on Claude Code's own screens,
    /// or by opening the chat again.
    var canTune: Bool {
        guard let session, session.status != .exited else { return false }
        return (isClaude || tuned != nil) && session.tmux == nil
            && AgentCatalog.host(app.worktree(session.worktreeId)) == nil
    }
    var isClaude: Bool { session?.agent == Session.claudeAgent }
    /// How the agent is opened again with a change. nil for one that isn't.
    var tuned: AgentTuning? { AgentTuning(agent: session?.agent) }

    /// Whether a change has to wait. Claude Code takes one at a time, and none before what it asks is answered, as its
    /// screen for them opens in that place. An agent that is opened again takes all that is chosen by then.
    var tuning: Bool { isClaude && changing != nil }
    var busy: Bool { isClaude && session?.status == .waiting }

    /// What is chosen and still to come, on its way or kept for the turn's end.
    private var due: ChatChoice? { changing?.to ?? session?.due }

    /// What the chat runs with. A change shows at once, and an agent that is only starting says nothing yet.
    var setup: ChatSetup? {
        guard let due else { return conversation?.setup }
        let read = conversation?.setup, from = changing?.from
        return ChatSetup(
            model: due.model ?? read?.model ?? from?.model, effort: due.effort ?? read?.effort ?? from?.effort,
            mode: due.mode ?? read?.mode ?? from?.mode, context: read?.context ?? from?.context)
    }

    /// What is said of an agent that is opened again with a change: now, or when its turn is over.
    var reopening: String? {
        guard tuned != nil, let due, session?.status != .paused else { return nil }
        let name = name(due), opened = changing.map { $0.pid != session?.pid } ?? false
        return !opened && (working || asks != nil)
            ? String(localized: "After this turn, the chat reopens with \(name).")
            : String(localized: "Reopening this chat with \(name)…")
    }

    /// "gpt-6-luna, High, Approve for me"
    private func name(_ choice: ChatChoice) -> String {
        let mode = choice.mode.flatMap { tuned?.name($0) }
        return [choice.model.map(UsageReportView.model), choice.effort.map(ChatSetupLine.effort), mode]
            .compactMap(\.self).joined(separator: ", ")
    }

    var place: [String] { [session?.agent ?? "", session?.cwd ?? "", session?.profile ?? ""] }

    /// What the agent offers. Asking takes a second or two, as the agent is started for it, so what one said in
    /// this folder is shown at once, and it is asked again once for as long as the chat is shown.
    func offers() async -> SessionOffers.Offers {
        let kept = app.part { ChatOffers() }, place = place
        let task =
            asked
            ?? Task { [app, id] in
                let offers = await app.quiet(SessionOffers(id: id))
                if let offers, offers != .init() { kept.byPlace[place] = offers }
                return offers
            }
        asked = task
        if let known = kept.byPlace[place] { return known }
        guard let offers = await task.value, offers != .init() else {
            asked = nil
            return .init()
        }
        return offers
    }

    /// Changes one of them for this chat. The line shows what the chat's file and screen then say.
    func tune(_ change: SessionTune) {
        let before = lastChange, claude = isClaude, to = ChatChoice(change, after: claude ? nil : due)
        let now = Changing(to: to, from: setup, pid: session?.pid), name = name(to)
        changing = now
        lastChange = Task {
            if claude { await before?.value }
            let agent = app.catalog.name(session?.agent)
            let done = await reopen(
                change,
                else: claude
                    ? String(
                        localized:
                            "\(agent) didn’t take the change. Make it in the terminal, with /model or /effort.")
                    : String(localized: "\(agent) didn’t start with \(name). The chat is back as it was."))
            await load()
            // All that is chosen by then goes in one start, which any of the calls may be waiting for.
            if !claude, done { await before?.value }
            if changing?.id == now.id || !claude && !done { changing = nil }
        }
    }

    /// Calls a method that opens the chat again, and says why it wasn't. `undone` is for an agent that didn't start.
    @discardableResult
    func reopen<M: RPCMethod>(_ method: M, else undone: String) async -> Bool where M.Result == Bool {
        do {
            if try await app.get(method) { return true }
            Banner.show(undone, style: .error)
        } catch is CancellationError {} catch {
            if let why = Self.why(error, undone, due: session?.due != nil) { Banner.show(why, style: .error) }
        }
        return false
    }

    /// Why a chat wasn't opened again. An agent that ended as it started says it in its own words, under `undone`. nil
    /// when Kelp's service is replaced and a change is still `due`: the next one opens the chat with it.
    static func why(_ error: Error, _ undone: String, due: Bool = false) -> String? {
        let refused = error as? RPCError
        if due, refused == .updating || refused == .connectionClosed { return nil }
        if refused?.isNotStarted == true { return undone + "\n" + AppModel.message(error) }
        if refused?.isHalfTyped == true {
            return String(localized: "The chat wasn’t reopened: the agent’s terminal has text you didn’t send.")
        }
        if refused?.isStillRuns == true {
            return String(localized: "The chat wasn’t reopened: something the agent started still runs, and would end.")
        }
        return AppModel.message(error)
    }
}
