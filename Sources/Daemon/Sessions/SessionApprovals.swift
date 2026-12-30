import Agents
import Core
import Foundation

/// Only an agent's own permission event starts an approval. A status summary, a numbered menu, an AskUserQuestion
/// form or a Kelp question (database change, password, site access) alone never does. Not persisted on restart.
enum ApprovalSource: Sendable, Equatable {
    case tool(question: String, command: String?)
    case patch(path: String, action: String)
    case terminal

    static func report(_ report: ProgramStatus.Report, agent: String?) -> Self? {
        guard report.id == nil, report.kind == "permission", report.msg.map(ApprovalMenu.isComplete) != false
        else { return nil }
        if let payload = report.hook, agent == Session.codexAgent { return hook(payload, agent: agent) }
        // Codex has a separate PermissionRequest with the original input. Never skip that cross-check.
        return agent == "antigravity" ? .terminal : nil
    }

    static func hook(_ payload: JSONValue, agent: String?) -> Self? {
        guard agent == "omp" || agent == Session.codexAgent, let tool = payload["tool_name"]?.string,
            let input = payload["tool_input"], input["questions"] == nil,
            payload["notification_type"].map({ $0.string == "permission_request" }) != false
        else { return nil }
        let command: String?
        switch tool {
        case "apply_patch" where agent == Session.codexAgent:
            // Codex labels every destination an edit. Check the original operation, especially deletes. A move
            // or a second file must not disappear behind the one path still visible on a short terminal.
            guard let patch = input["command"]?.string else { return nil }
            let headers = patch.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("*** ") }
            guard headers.count == 3, headers.first == "*** Begin Patch", headers.last == "*** End Patch",
                let file = headers[1].wholeMatch(of: /\*\*\* (Add|Update|Delete) File: (.+)/)
            else { return nil }
            var path = String(file.2)
            guard ApprovalMenu.isComplete(path) else { return nil }
            if !path.hasPrefix("/") {
                guard let cwd = payload["cwd"]?.string, cwd.hasPrefix("/") else { return nil }
                path = (cwd as NSString).appendingPathComponent(path)
            }
            let action = file.1 == "Delete" ? "deleting" : file.1 == "Add" ? "creating" : "editing"
            return .patch(path: path, action: action)
        case "Bash":
            guard let raw = input["command"]?.string, ApprovalMenu.isComplete(raw) else { return nil }
            command = raw
        case "Read", "Edit", "Write", "MultiEdit":
            guard let path = input["file_path"]?.string, ApprovalMenu.isComplete(path), !path.contains(", ")
            else { return nil }
            command = nil
        default: return nil
        }
        let question = Hooks.permissionAsk(payload)
        guard Hooks.shownWhole(question), ApprovalMenu.isComplete(question) else { return nil }
        return .tool(question: question, command: command)
    }
}

/// Recorded before rendering the terminal outside the session lock. A redraw during the read or while a key waits
/// behind another write invalidates the decision. OMP never needs the screen: its extension waits on a unique hook.
private struct ApprovalFrame: Equatable, Sendable {
    let worktree: String, agent: String, source: ApprovalSource, menuID: UUID, output: Int

    init?(_ state: LiveSession.State) {
        let session = state.record
        guard let source = state.approval, let worktree = session.worktreeId, let agent = session.agent,
            agent == "omp" || agent == Session.codexAgent || agent == "antigravity",
            !state.letGo, !state.ended, !state.final, !state.tuning, state.kelpQuestion == nil, state.steering == nil,
            session.status == .waiting, session.guessed != true, session.passwordPrompt != true,
            session.answered != true, session.questions == nil,
            session.choices == nil || state.dialog.menu != nil,   // a permission's own answers, read off its screen
            state.kept.open.count <= 1,
            !state.kept.questionOpen || state.kept.reportAsked?.by == ""
        else { return nil }
        if case .tool(let question, _) = source, session.summary != question { return nil }
        self.worktree = worktree
        self.agent = agent
        self.source = source
        menuID = state.menuID
        output = agent == "omp" ? 0 : state.logSize
    }
}

private struct LiveApproval: Sendable {
    let session: LiveSession, frame: ApprovalFrame
    let request: SessionApproval.Request, menu: ApprovalMenu?

    init?(_ permissions: PermissionWaits, id: String, worktree: String) throws {
        guard !worktree.isEmpty, let live = permissions.live[id],
            let frame = live.state.withLock({ ApprovalFrame($0) }), frame.worktree == worktree
        else { return nil }
        session = live
        self.frame = frame
        let token: UUID, question: String, command: String?
        if frame.agent == "omp" {
            guard case .tool(let ask, let cmd) = frame.source,
                let front = live.state.withLock(\.front)?.id,
                permissions.waits.withLock({ $0[id]?.contains { $0.question == front } == true })
            else { return nil }
            (token, question, command, menu) = (front, ask, cmd, nil)
        } else {
            guard let size = live.pty.size else { return nil }
            let history = live.state.withLock { $0.historyModes.restore + $0.ring.suffix(LiveSession.ringLimit) }
            let screen = try Screen.text(of: history, cols: size.cols, rows: size.rows)
            guard let shown = ApprovalMenu.parse(agent: frame.agent, screen: screen) else { return nil }
            switch frame.source {
            case .tool(let ask, let cmd):
                if let cmd {
                    guard let text = shown.command, text.utf8.elementsEqual(cmd.utf8) else { return nil }
                } else if shown.command != nil || shown.question != ask {
                    return nil
                }
                question = ask
            case .patch(let path, let action):
                guard shown.command == nil, let ask = shown.question,
                    ask.utf8.elementsEqual("Allow editing \(path)?".utf8)
                else { return nil }
                question = "Allow \(action) \(path)?"
            case .terminal:
                guard let ask = shown.question else { return nil }
                question = ask
            }
            (token, command, menu) = (frame.menuID, shown.command, shown)
        }
        guard question.count <= 500, live.state.withLock({ ApprovalFrame($0) == frame }) else { return nil }
        request = .init(
            id: id, worktreeId: worktree, agent: frame.agent, questionId: token.uuidString,
            question: question, command: command)
    }

    /// The caller already owns the session lock, so a second answer can't see the same question.
    func delivered(_ state: inout LiveSession.State) {
        state.approval = nil
        state.menuID = UUID()
        state.dialogAnswered()
        state.record.unread = false
        state.detector.input()
        if state.answeredOne() { state.detector.override(.working, because: "a one-time tool decision") }
        session.emit(state.sync() ?? state.record)
    }

    func decide(_ answer: SessionDecide.Answer, in permissions: PermissionWaits) async -> Bool {
        guard let menu else {
            return session.state.withLock { state in
                guard ApprovalFrame(state) == frame, let token = UUID(uuidString: request.questionId),
                    permissions.answerPermission(request.id, answer.rawValue, to: token)
                else { return false }
                delivered(&state)
                return true
            }
        }
        // The menu's one-shot shortcut, never Enter on a default or a sequence of cursor movements. The check runs
        // at the actual write, not just when the client sent the decision.
        let key = Data((answer == .allow ? menu.allowKey : menu.denyKey).utf8)
        guard key.count == 1 else { return false }
        let deadline = ContinuousClock.now + .seconds(2)
        return await withCheckedContinuation { result in
            session.sends.async {
                guard session.pty.queued.withLock({ $0 == 0 }) else { return result.resume(returning: false) }
                session.pty.write(
                    key,
                    guardedBy: { send in
                        session.state.withLockUnchecked { state in
                            guard .now < deadline, ApprovalFrame(state) == frame else { return nil }
                            let count = send()
                            if count == 1 { delivered(&state) }
                            return count
                        }
                    }, completion: { result.resume(returning: $0) })
            }
        }
    }
}

extension SessionApproval: Handled {
    func handle(_ permissions: PermissionWaits) throws -> Request? {
        try LiveApproval(permissions, id: id, worktree: worktreeId)?.request
    }
}

extension SessionDecide: AsyncHandled {
    var fence: Fence { Fence(actsOn: id, answersQuestion: true) }
    func handle(_ permissions: PermissionWaits) async throws -> Bool {
        guard let live = try LiveApproval(permissions, id: id, worktree: worktreeId),
            live.request.questionId == questionId, live.request.question.utf8.elementsEqual(question.utf8)
        else { return false }
        return await live.decide(answer, in: permissions)
    }
}
