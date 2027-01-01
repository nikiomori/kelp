import Core
import Foundation

/// What Agents Overview's agent may do beside an agent's own rules (`AgentRules`), which it is held to as well: it
/// starts agents, writes to chats and opens things in every project, but only in a turn the user began (`TurnRights`).
/// A report of another agent wakes it to read and tell, because what a report says can come from a page or an issue,
/// and this agent reaches every project.
/// Limit: this covers what it asks of kelpd. What it runs in its own shell is held by its own permission questions.
struct OverviewRules {
    /// The most agents it starts for one message.
    static let most = 3
    /// The user's own calls that this agent, and no other, may ask for: each asks the user on its row first
    /// (`OverviewAsk`), unless the chat or workspace it names is one it started or made itself.
    static let asks: Set<String> = [
        GitHubPRMerge.name, GitHubPRRerun.name, SessionKill.name, WorktreeArchive.name
    ]
    /// The user's own call it may make unasked: kelpd does the following, and asks them before anything lands.
    static let follows = SessionFollow.name
    /// What it may do with a tree of tasks (`TaskTree`), in any turn: nothing it adds, rewrites or suggests starts
    /// before the user's OK, whoever's words it came from, and it judges only the pull request kelpd asked it about.
    static let tree: Set<String> = [
        TreePut.name, TreeDrop.name, TreeAsk.name, TreeTell.name, TreeName.name, TreeReview.name, TreeJudge.name,
        OverviewSuggest.name
    ]

    /// It begins a tree only for what the user just asked for, so a report can't fill Needs You, and has a draft drawn
    /// again only when they just said what should be different. What it writes down about a project holds for all work
    /// there from then on, so a report can't change that either.
    static let begins: Set<String> = [TreeBegin.name, TreeRevise.name, ProjectKnow.name]

    /// Whether this agent, and no other, may call the user's own method `name`.
    static func opens(_ name: String) -> Bool {
        asks.contains(name) || name == follows || begins.contains(name) || tree.contains(name)
    }
    /// nil when its program isn't running, so nobody can tell whose turn it is.
    let rights: TurnRights?

    /// Refuses a call this agent may not make at all, or not in this turn.
    func check(_ method: any Answered, own: String) throws {
        // A line it typed to itself would read as the user's.
        if [method.fence.typesInto, method.fence.actsOn].contains(own) {
            throw RPCError.refused("Agents Overview doesn't type into its own chat or stop it: that is the user's.")
        }
        let name = type(of: method).name
        guard !AgentRules.reads.contains(name), !Self.tree.contains(name), method.fence.reportsFor == nil else {
            return
        }
        guard rights?.users == true else {
            throw RPCError.refused(
                "This turn was begun by a report, not by the user, so it may only read and tell. Say what you would "
                    + "do and let them answer.")
        }
        if let create = method as? SessionCreate { try check(create) }
        if let send = method as? SessionSend, let first = send.text.first(where: { !$0.isWhitespace }),
            first == "!" || first == "/"
        {
            throw RPCError.refused(
                "Write to another chat in words: a line that starts with ! or / runs a command there.")
        }
    }

    private func check(_ create: SessionCreate) throws {
        guard create.command == nil, !Session.isTerminal(create.agent) else {
            throw RPCError.refused("Agents Overview starts agents, not commands: give the work to an agent there.")
        }
        guard create.args?.isEmpty != false, create.env?.isEmpty != false, create.mode == nil else {
            throw RPCError.refused(
                "Agents Overview starts an agent as the user set it up: leave out `--arg`, `--env` and a mode.")
        }
        guard (rights?.started ?? 0) < Self.most else {
            throw RPCError.refused(
                "That's \(Self.most) agents for one message. Tell the user what is left and ask whether to go on.")
        }
    }

    /// Whether `method` may name `session`, one this agent didn't start: it reads and writes to an agent's chat, never
    /// a terminal of the user's (whose screen may hold a secret, and whose shell runs what is sent), and shows any. It
    /// may ask to stop a chat the user started, not another agent's helper, which that agent waits for.
    func reaches(_ session: Session, with method: any Answered) -> Bool {
        if method.fence.shows == session.id { return true }
        guard Session.isAgent(session.agent), session.typed == nil else { return false }
        if method is SessionKill { return session.parent == nil }
        return method is SessionSend || method is SessionFollow || AgentRules.reads.contains(type(of: method).name)
    }

    /// Whether `method` may name a workspace this agent doesn't work in.
    func worksAnywhere(with method: any Answered) -> Bool {
        method is SessionCreate || method is UIOpen || Self.asks.contains(type(of: method).name)
    }
}
