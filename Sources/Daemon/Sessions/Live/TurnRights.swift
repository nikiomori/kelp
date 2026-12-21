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
    /// The agents started since the user last wrote.
    private(set) var started = 0

    /// The user sent a line. A turn running takes it in; an agent at rest begins one with it.
    mutating func userSent() { self = TurnRights(asked: true, users: true, started: 0) }
    /// Kelp typed another agent's report.
    mutating func reportSent() { (asked, users) = (false, false) }
    /// The agent took a prompt (its hook says so).
    mutating func began() {
        users = users || asked
        asked = false
    }
    /// The turn is over: what wakes the agent next isn't the user until they write.
    mutating func ended() { users = false }
    mutating func startedAgent() { started += 1 }
}
