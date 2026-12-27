/// Whether the turn a session runs was begun by the user or by a report of another agent, told by what went into its
/// prompt with Return and never by what the agent says. Agents Overview's agent acts only in a turn of the user's
/// (`OverviewRules`).
/// Limit: a line the user sends into a running turn without starting one of its own leaves `asked` standing, so the
/// next turn that begins without a prompt of Kelp's (a background command that ended) counts as the user's as well.
struct TurnRights: Codable, Sendable, Equatable {
    /// The user sent a line that no turn has begun with yet.
    private(set) var asked = false
    /// The turn running is the user's.
    private(set) var users = false
    /// Whose the last turn was, kept after its end for a "continue" that takes it up again. nil: a daemon before this
    /// one didn't say, which counts as not the user's.
    private var last: Bool?
    /// The agents started since the user last wrote.
    private(set) var started = 0

    /// The user sent a line. A turn running takes it in; an agent at rest begins one with it.
    mutating func userSent() { self = TurnRights(asked: true, users: true, last: true) }
    /// Kelp typed another agent's report.
    mutating func reportSent() { (asked, users, last) = (false, false, false) }
    /// Kelp typed "continue" after a limit or an error cut the turn short: it goes on as whose it was.
    mutating func continued() {
        users = last == true
        asked = users
    }
    /// The agent took a prompt (its hook says so, or its own report that it works again).
    mutating func began() {
        users = users || asked
        asked = false
        last = users
    }
    /// The turn is over: what wakes the agent next isn't the user until they write.
    mutating func ended() { users = false }
    mutating func startedAgent() { started += 1 }
}

/// Whose words Kelp types into an agent, which says what the turn they begin may do (`TurnRights`).
enum TypedFrom {
    case user, report
    /// Kelp's own "continue".
    case goOn
    /// A command of Kelp's for the program itself (/restart), which begins no turn.
    case command
}
