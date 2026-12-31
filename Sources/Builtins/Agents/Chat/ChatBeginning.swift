import Agents
import Core
import KelpKit

/// A chat that starts with its first message, written on the page of an empty workspace. What it is to run with is what
/// the agent's newest chat ran with, till something else is picked.
struct ChatBeginning {
    /// The chat as it will be: its agent, and where.
    var chat: Session
    /// The agent's newest chat, and whether it is of the same project, whose commands it says too.
    let like: Session?, isNear: Bool
    let start: @MainActor (StartOrder) async -> Bool
    /// What the settings say.
    private(set) var setup = ChatSetup()
    /// The model picked for this chat or for that one. Without a pick the agent takes its own: its file's name for the
    /// one it ran with may say less than its settings do ("opus[1m]").
    private(set) var model: String?
    /// What the agent of another project offers.
    var offers: SessionOffers.Offers?
    /// It is on its way: another ↩ starts no second one.
    var isStarting = false

    @MainActor init(_ place: StartFieldPlace, _ app: AppModel) {
        let workspace = place.workspace
        let isNear = { (chat: Session) in app.worktree(chat.worktreeId)?.repoId == workspace.repoId }
        // One another agent started has the model it was given there.
        like = app.sessions.filter {
            $0.agent == place.agent && $0.parent == nil && $0.startedBy == nil && $0.role == nil && $0.tmux == nil
        }.max {
            (isNear($0) ? 1 : 0, $0.statusAt ?? $0.createdAt) < (isNear($1) ? 1 : 0, $1.statusAt ?? $1.createdAt)
        }
        self.isNear = like.map(isNear) ?? false
        start = place.start
        chat = Session(id: workspace.id, worktreeId: workspace.id, cwd: workspace.path, command: "", agent: place.agent)
        chat.profile = self.isNear ? like?.profile : nil
    }

    /// The modes the agent starts in when told to. One that asks for nothing isn't taken over from another chat.
    private var modes: [ChatSetup.Mode] {
        chat.agent == Session.claudeAgent
            ? AgentManifest.claudeStarts : AgentTuning(agent: chat.agent).map(\.modes) ?? []
    }

    /// Takes over what the newest chat runs with, as its file says.
    /// Limit: OpenCode and Kilo Code have no settings here. Neither takes a mode or an effort as it starts.
    mutating func takeOver(_ read: ChatSetup?) {
        guard let like, setup == ChatSetup() else { return }
        var now = read ?? ChatSetup()
        now.follow(like.chosen)
        let said = like.argv.indices.dropLast().last { AgentTuning.modelFlags[like.argv[$0]] != nil }
        model = like.chosen?.model ?? said.map { like.argv[$0 + 1] }
        setup = ChatSetup(
            model: now.model ?? model, effort: now.effort, mode: now.mode.flatMap { modes.contains($0) ? $0 : nil })
    }

    /// Picks a model, an effort or a mode. An effort the new model hasn't goes.
    mutating func pick(_ change: SessionTune, from models: [SessionOffers.Model]) {
        if let id = change.model {
            let picked = models.first { $0.id == id }
            (model, setup.model) = (id, picked?.name ?? id)
            if let effort = setup.effort, picked?.efforts.contains(effort) == false { setup.effort = nil }
        }
        setup.effort = change.effort ?? setup.effort
        setup.mode = change.mode ?? setup.mode
    }

    /// What starts it. Another agent goes by its own settings.
    func order(_ agent: String, _ prompt: String, pasted: [String]?, elsewhere: Bool) -> StartOrder {
        let same = agent == chat.agent
        return StartOrder(
            agent: agent, prompt: prompt.isEmpty ? nil : prompt, pasted: pasted, model: same ? model : nil,
            effort: same ? setup.effort : nil, mode: same ? setup.mode : nil, elsewhere: elsewhere)
    }
}

extension ChatModel {
    /// Limit: with a project on a host the page takes words alone, as files are copied there for a chat (`HostPaste`).
    var takesFiles: Bool { beginning == nil || host == nil }

    func readBeginning() async {
        guard let like = beginning?.like else { return }
        let read = await app.quiet(SessionConversation(id: like.id, limit: limit))
        beginning?.takeOver((read ?? nil)?.setup)
    }

    /// Starts `agent`, or the one the page is for, with `draft`, also when that is empty. False when it didn't start:
    /// what is typed stays then.
    func begin(_ draft: ChatDraft, with agent: String? = nil, elsewhere: Bool = false) async -> Bool {
        guard let own = beginning, !own.isStarting, let agent = agent ?? own.chat.agent else { return false }
        beginning?.isStarting = true
        defer { beginning?.isStarting = false }
        // Another agent has files named another way.
        let writer = agent == own.chat.agent ? self : ChatModel(id: id, app: app)
        if writer !== self {
            writer.beginning = own
            writer.beginning?.chat.agent = agent
        }
        guard let text = await writer.written(draft) else { return false }
        var order = own.order(agent, text, pasted: writer.pasted(in: text, of: draft), elsewhere: elsewhere)
        order.given = draft.given
        return await own.start(order)
    }
}
