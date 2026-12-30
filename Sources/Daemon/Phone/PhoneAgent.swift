import Agents
import Core
import Foundation

/// Turns a session into the agent record that the phone's page shows (phone/js/api.js `agentFrom`). The record holds
/// the fields the page reads, with null where a value is missing and dates in ISO 8601.
enum PhoneAgent {
    /// Whether the session has an agent row in Kelp's sidebar. It must be an agent that has not exited, and not a
    /// terminal or a command that an agent started.
    static func shown(_ session: Session) -> Bool {
        session.isAgent && session.status != .exited && session.startedBy == nil
    }

    /// Returns the page's record for the session. `name` is the agent's name from its manifest, `project` is the
    /// project's name, and `workspace` is the workspace's `Worktree.displayName`.
    static func from(
        _ session: Session, name: String, project: String, projectId: String? = nil, workspace: String,
        takesMessages: Bool = false
    ) -> [String: JSONValue] {
        let follow = session.followAsks ? session.follow : nil
        let waiting = session.status == .waiting || follow != nil
        var ask: [String: JSONValue] = ["kind": .string("question"), "text": .string(session.summary)]
        ask["id"] = session.questionId.map(JSONValue.string)
        if let follow {
            ask = asked(follow)
        } else if let choices = session.choices, !choices.isEmpty {
            // One question with one answer to pick: its answers are buttons, as on Kelp's own banner.
            ask["choices"] = .array(choices.map(JSONValue.string))
            if let notes = session.choiceNotes { ask["notes"] = .array(notes.map(JSONValue.string)) }
            if let keys = session.choiceKeys { ask["keys"] = .array(keys.map(JSONValue.string)) }
            if let whole = session.asksWhole { ask["whole"] = .string(whole) }
            if let note = session.asksNote { ask["note"] = .string(note) }
        } else if let questions = session.questions, !questions.isEmpty {
            ask["questions"] = .array(questions.map(\.shown))
        } else if session.questionId != nil, session.asksPermission {
            ask["kind"] = .string("permission")
            // What This Session would allow, in words ("npm test commands"), where the agent offers it.
            if let words = session.allowsForSession { ask["session"] = .string(words) }
        } else if !session.asksInWords {
            ask["elsewhere"] = true
        }
        if takesMessages { ask["takesMessages"] = .bool(true) }   // what is typed is no answer to it
        return [
            "id": .string(session.id), "title": .string(session.displayTitle),
            "agent": .string(session.agent ?? ""), "agentName": .string(name),
            // Overview's chat is the page's field, not a row, and `origin` tells it the chats that one started.
            "role": session.role.map { .string($0.rawValue) } ?? .null,
            "origin": session.origin.map(JSONValue.string) ?? .null,
            "project": .string(project), "projectId": projectId.map(JSONValue.string) ?? .null,
            "workspace": .string(workspace),
            "status": .string((follow == nil ? session.status : .waiting).rawValue),
            "statusAt": iso(follow?.since ?? session.statusAt),
            "unread": .bool(session.unread), "summary": .string(session.summary),
            // The page offers Allow / Deny only for a permission question whose text is shown whole, as Kelp's own
            // banner does, and a question's answers where it lists them. The user answers any other question with text,
            // unless only the agent's terminal, or OpenBot, takes an answer (`elsewhere`): then text is a message.
            "ask": waiting ? .object(ask) : .null,
            "running": session.running.map(JSONValue.string) ?? .null,
            "progress": session.progress.map(JSONValue.int) ?? .null,
            "limit": session.limitHit.map {
                .object(["kind": .string($0.kind), "resets": $0.resets.map(JSONValue.string) ?? .null])
            } ?? .null,
            "continueAt": iso(session.continueAt),
            // Its request to the model fails, and it sends it again: why, how many times, and when.
            "failing": session.failing.map {
                .object([
                    "why": .string($0.why), "times": $0.times.map(JSONValue.int) ?? .null, "again": iso($0.again)
                ])
            } ?? .null,
            // The working agent's plan, as the Mac's hover card lists it: each step's words and whether it is done,
            // under way or still to do.
            "plan": session.plan.map { plan in
                .array(plan.items.map { .object(["text": .string($0.text), "state": .string($0.state.rawValue)]) })
            } ?? .null,
            // What was sent while it works and waits for its turn to end, oldest first. The first `held` of them are
            // the user's to send: no turn's end does (`Session.nextHeld`).
            "next": .array((session.next ?? []).map(JSONValue.string)), "held": .int(session.nextHeld ?? 0)
        ]
    }

    /// What a followed pull request waits for: the merge, with its two answers, or a word that a message can answer.
    private static func asked(_ follow: PRFollow) -> [String: JSONValue] {
        guard follow.state != .ready else {
            // `later`: the page's Deny says Not Now, because the pull request stays open.
            return [
                "kind": "permission", "text": .string(follow.question), "id": .string(follow.ask), "later": .bool(true)
            ]
        }
        let what = follow.what.map { "“\($0)”" } ?? "the conflict with \(follow.base)"
        let words =
            switch follow.state {
            case .review: "a reviewer asked for changes."
            case .tried: "\(PRFollow.most) tries didn’t fix \(what)."
            case .unpushed: "the agent stopped and pushed no fix for \(what)."
            case .watching, .fixing, .ready, .blocked: "the repository’s rules block the merge."
            }
        return ["kind": "question", "text": .string("#\(follow.number): \(words)")]
    }

    private static func iso(_ date: Date?) -> JSONValue {
        date.map { .string($0.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))) } ?? .null
    }
}

extension SessionQuestion {
    /// The question as the page reads it.
    fileprivate var shown: JSONValue {
        .object([
            "question": .string(question), "several": .bool(several),
            "options": .array(options.map { .object(["label": .string($0.label), "about": .string($0.about)]) })
        ])
    }
}
