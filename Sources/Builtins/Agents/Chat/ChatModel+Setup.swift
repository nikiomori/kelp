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
    /// by Kelp's plugin in the agent, or by opening the chat again.
    var canTune: Bool {
        guard let session, session.status != .exited, beginning == nil || beginning?.like != nil else { return false }
        return isPlugged
            || (isClaude || tuned != nil) && session.tmux == nil
                && AgentCatalog.host(app.worktree(session.worktreeId)) == nil
    }
    /// Whether Kelp's plugin in the agent changes them, as it runs (`PluginTuning`).
    var isPlugged: Bool { conversation?.setup?.takes == true }
    var isClaude: Bool { session?.agent == Session.claudeAgent }
    /// How the agent is opened again with a change. nil for one that isn't.
    var tuned: AgentTuning? { AgentTuning(agent: session?.agent) }

    /// Whether a change has to wait. Claude Code takes one at a time, and none before what it asks is answered, as its
    /// screen for them opens in that place. An agent that is opened again takes all that is chosen by then.
    var tuning: Bool { isClaude && changing != nil }
    var busy: Bool { isClaude && session?.status == .waiting }

    /// What is chosen and still to come, on its way or kept for the turn's end.
    private var due: ChatChoice? { changing?.to ?? session.flatMap(AgentTuning.due) ?? conversation?.setup?.next }

    /// What the chat runs with. A change shows at once, and an agent that is only starting says nothing yet.
    var setup: ChatSetup? {
        if let beginning { return beginning.setup }
        guard let due else { return conversation?.setup }
        let read = conversation?.setup, from = changing?.from
        var setup = ChatSetup(
            model: due.model ?? read?.model ?? from?.model, effort: due.effort ?? read?.effort ?? from?.effort,
            mode: due.mode ?? read?.mode ?? from?.mode, context: read?.context ?? from?.context)
        if setup.effort == PluginTuning.none { setup.effort = nil }
        if setup.mode == nil { setup.modeName = read?.modeName }
        return setup
    }

    /// What is said of a change that comes later: the agent is opened again with it, now or when its turn is over, or
    /// it goes on as it is and takes the change with the next message.
    var reopening: String? {
        guard let due, session?.status != .paused else { return nil }
        let name = name(due), opened = changing.map { $0.pid != session?.pid } ?? false
        if let next = conversation?.setup?.next {
            // What was picked before this turn went with the message it began with, and only the file still has it.
            guard working || asks != nil, next.at > session?.turnAt ?? .distantPast else { return nil }
            return String(localized: "Your next message goes with \(name).")
        }
        guard tuned != nil else { return nil }
        return !opened && (working || asks != nil)
            ? String(localized: "After this turn, the chat reopens with \(name).")
            : String(localized: "Reopening this chat with \(name)…")
    }

    /// "gpt-6-luna, High, Approve for me"
    private func name(_ choice: ChatChoice) -> String {
        let effort = choice.model != nil && choice.effort == PluginTuning.none ? nil : choice.effort
        return [
            choice.model.map(UsageReportView.model), effort.map(ChatSetupLine.effort), choice.mode.flatMap(name)
        ]
        .compactMap(\.self).joined(separator: ", ")
    }

    /// The mode in the agent's own word, when it has another than Claude Code.
    func name(_ mode: ChatSetup.Mode) -> String? {
        tuned?.name(mode) ?? PluginTuning(agent: session?.agent)?.name(mode)
    }

    var place: [String] { [session?.agent ?? "", session?.cwd ?? "", session?.profile ?? ""] }

    /// What the agent offers. Asking takes a second or two, as the agent is started for it, so what one said in
    /// this folder is shown at once, and it is asked again once for as long as the chat is shown. Kelp's plugin has
    /// them ready, and says when they change, so they are read each time.
    func offers() async -> SessionOffers.Offers {
        guard beginning == nil || beginning?.like != nil else { return .init() }
        let asks = beginning?.like?.id ?? id, isNear = beginning?.isNear != false
        let kept = app.part { ChatOffers() }, place = place
        if isPlugged { asked = nil }
        let task =
            asked
            ?? Task { [app] in
                var offers = await app.quiet(SessionOffers(id: asks))
                if !isNear { offers?.commands = [] }   // some are of the other project
                if let offers, offers != .init() {
                    if isNear { kept.byPlace[place] = offers } else { beginning?.offers = offers }
                }
                return offers
            }
        asked = task
        if !isPlugged, let known = kept.byPlace[place] ?? beginning?.offers { return known }
        guard let offers = await task.value, offers != .init() else {
            asked = nil
            return .init()
        }
        return offers
    }

    /// Changes one of them for this chat. The line shows what the chat's file and screen then say.
    func tune(_ change: SessionTune) {
        guard beginning == nil else { return beginning?.pick(change, from: offered?.models ?? []) ?? () }
        let before = lastChange, claude = isClaude, plugged = isPlugged
        let model = plugged ? offered?.models.first { $0.id == change.model } : nil
        // These take a model with its effort, and it stays when the new one has it too.
        let effort = model.map { $0.efforts.first { $0 == setup?.effort } ?? PluginTuning.none }
        let change = SessionTune(
            id: id, model: change.model, effort: effort ?? change.effort, mode: change.mode)
        var to = ChatChoice(change, after: claude ? nil : due)
        to.model = model?.name ?? to.model
        let now = Changing(to: to, from: setup, pid: session?.pid), name = name(to)
        changing = now
        lastChange = Task {
            if claude { await before?.value }
            let agent = app.catalog.name(session?.agent)
            let undone =
                if claude {
                    String(
                        localized:
                            "\(agent) didn’t take the change. Make it in the terminal, with /model or /effort.")
                } else if plugged {
                    String(localized: "\(agent) didn’t take the change. Make it in its terminal.")
                } else {
                    String(localized: "\(agent) didn’t start with \(name). The chat is back as it was.")
                }
            let done = await reopen(change, else: undone)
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
            if let why = Self.why(error, undone, due: session.flatMap(AgentTuning.due) != nil) {
                Banner.show(why, style: .error)
            }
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
