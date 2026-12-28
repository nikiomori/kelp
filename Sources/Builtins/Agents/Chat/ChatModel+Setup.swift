import Agents
import Core
import Foundation
import KelpKit

/// What the agents offered, by agent, folder and login.
@MainActor
final class ChatOffers { var byPlace: [[String]: SessionOffers.Offers] = [:] }

/// What the chat runs with, and changing it.
extension ChatModel {
    /// A change on its way. `name` is the choice as its menu says it.
    struct Changing { var to: SessionTune, name: String, id = UUID() }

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

    /// Whether a change has to wait: for an answer to what the agent asks, and, for one that is opened again with it,
    /// for the turn's end.
    var busy: Bool { session?.status == .waiting || working && !isClaude }

    /// What the chat runs with. A change on its way shows at once.
    var setup: ChatSetup? {
        guard var setup = conversation?.setup, let to = changing?.to else { return conversation?.setup }
        setup.model = to.model ?? setup.model
        setup.effort = to.effort ?? setup.effort
        setup.mode = to.mode ?? setup.mode
        return setup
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
    /// `name` is what its menu calls it.
    func tune(_ change: SessionTune, _ name: String) {
        let before = lastChange, now = Changing(to: change, name: name)
        changing = now
        lastChange = Task {
            await before?.value
            let done = await app.call(change), agent = app.catalog.name(session?.agent)
            if done == false {
                Banner.show(
                    isClaude
                        ? String(
                            localized:
                                "\(agent) didn’t take the change. Make it in the terminal, with /model or /effort.")
                        : String(localized: "\(agent) didn’t start with \(name). The chat is back as it was."),
                    style: .error)
            }
            if done != nil, tuned != nil { reopened() }
            await load()
            if changing?.id == now.id { changing = nil }
        }
    }
}
