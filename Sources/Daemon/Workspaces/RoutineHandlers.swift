import Core
import Foundation

// routine.*: the user's calls, and an agent's that adds a routine, which the user allows on its row.

extension RoutineList: Handled {
    static let agents = AgentAccess.reads
    func handle(_ routines: Routines) throws -> RoutinesEvent { try routines.list() }
}

/// A routine starts agents later with nobody at the keys, so the user decides. When an agent adds a routine in the
/// project it works in, the agent's row asks the user (Allow / Deny), the way adding a machine does, with the whole
/// routine in the question. Agents Overview's agent adds what it comes back to itself (`Routine.Chore.overview`), and
/// the user isn't asked about what comes once. Changing or deleting a routine stays the user's job.
extension RoutineSet: AsyncHandled {
    // An agent may add a routine the user asked for, as a new one in the agent's project, and it is added only once
    // the user allows it on the agent's row. Changing, running and deleting routines stay the user's.
    static let agents = AgentAccess.acts
    static let theUsers =
        "A routine is the user's to change or delete: in Kelp's window (Routines), or `kelp routine` in a terminal of theirs."
    /// The longest name, prompt and command an agent's routine may have, which is what the card beside Allow shows
    /// whole (`StripModel.permission`).
    /// Limit: a prompt in wide letters (Chinese, Japanese) near this length is cut off on the card, and the user reads
    /// it whole on the row.
    static let asked = (name: 40, prompt: 200, command: 200)

    var fence: Fence {
        Fence(notForAgents: routine.id.isEmpty ? nil : Self.theUsers, makesInProject: routine.repoId)
    }

    func handle(_ routines: Routines, conn: Int) async throws -> Routine {
        let sessions = routines.sessions
        if case .some(let session) = routines.store.agent(origin: Sessions.asker) {
            guard let session, let ls = sessions.existing(session) else {
                throw RPCError.refused("A routine is the user's to add: tell them `kelp routine add` makes one.")
            }
            // A chore shows in no list, and the user sees every routine an agent adds.
            guard routine.chore == nil else { throw RPCError.refused("Only Kelp keeps chores.") }
            let forOverview = ls.snapshot.role == .overview
            let routine = forOverview ? try routines.overviews(routine) : routine
            try routines.check(routine)   // the user isn't asked about a routine that can't be saved
            guard routine.name.count <= Self.asked.name, routine.prompt.count <= Self.asked.prompt else {
                throw RPCError.invalidParams(
                    "The user reads all of an agent's routine before allowing it: a name of up to \(Self.asked.name) "
                        + "characters, a prompt of up to \(Self.asked.prompt). Put longer instructions in a file of "
                        + "the project and name it in the prompt.")
            }
            // The user allows the command as it stands on the card, and then it runs without asking.
            if let command = routine.onlyIf {
                guard command.count <= Self.asked.command, RoutineAsk.canAsk(command) else {
                    throw RPCError.invalidParams(
                        "The user reads all of the command before allowing it: one line of up to "
                            + "\(Self.asked.command) characters, without “ or ”. Put a longer one in a script of the "
                            + "project.")
                }
            }
            let who = try sessions.setup.manifest(routine.agent, command: nil).name
            // The user asked for it, and it uses their plan one time.
            guard routine.once == nil else {
                return try await sessions.offloads.run { try routines.set(routine) }
            }
            let place = forOverview ? try routines.place(of: routine) : nil
            let question = RoutineAsk.question(routine, agent: who, place: place)
            let answer = await sessions.permissions.waitForKelp(
                ls, question: question, within: Self.answerWithin,
                asker: routines.clients.connection(conn)?.peerPID)
            guard answer == "allow" else {
                throw RPCError.refused(
                    answer == "deny"
                        ? "The user didn't allow the routine \(routine.name): don't add it again unless they ask."
                        : "Nobody answered: \(routine.name) wasn't added. Ask again when the user is back.")
            }
            return try await sessions.offloads.run { try routines.set(routine) }
        }
        return try await sessions.offloads.run { [self] in try routines.set(routine) }
    }
}

extension RoutineDelete: Handled {
    var fence: Fence { Fence(notForAgents: RoutineSet.theUsers) }
    func handle(_ routines: Routines) throws -> Done {
        try routines.delete(id)
        return Done()
    }
}

extension RoutineRun: Handled {
    func handle(_ workspaces: Workspaces) throws -> Routine.Run {
        try workspaces.routines.runNow(id, workspaces: workspaces)
    }
}

extension Methods {
    static let routineMethods: [any Answered.Type] = [
        RoutineList.self, RoutineSet.self, RoutineDelete.self, RoutineRun.self
    ]
}
