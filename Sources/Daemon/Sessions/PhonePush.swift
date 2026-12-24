import Core
import CoreGraphics
import Foundation
import os

/// Sends a push to a phone through a service like ntfy (Settings › Agents, off until it has an address) when an agent
/// needs you and you're away from the Mac. It lives in the daemon, because the push matters most once Kelp's window is
/// closed. It only tells: answering stays on the Mac, so knowing the channel's address never lets anyone approve a
/// command. A failed send is tried once more.
/// The paired phones (PhoneBridge.swift) hear by the same rules, each through its browser's push service.
enum PhonePush {
    /// After this long with no input, you count as away.
    static let awayAfter: TimeInterval = 300
    /// A question asked while you were here goes to the phone no sooner than this, and then once you've left.
    static let askAgainAfter: TimeInterval = 600
    /// How often a question that still stands looks again whether you've left.
    static let checkEvery: TimeInterval = 30

    enum Next: Equatable {
        case send
        case wait(TimeInterval)
    }

    /// What to do about a question asked while you were at the Mac, `waited` seconds later, while it still stands: wait
    /// out `askAgainAfter`, then send once you're away, looking again every `checkEvery` until then.
    static func next(waited: TimeInterval, away: Bool) -> Next {
        if waited < askAgainAfter { return .wait(askAgainAfter - waited) }
        return away ? .send : .wait(checkEvery)
    }

    static func url(_ setting: String?) -> URL? {
        guard let setting, let url = URL(string: setting.trimmingCharacters(in: .whitespaces)) else { return nil }
        return ["https", "http"].contains(url.scheme) && url.host != nil ? url : nil
    }

    /// Whether the session is worth a push: a question, a failure or a plan limit, which stand still until someone
    /// looks. A failure Kelp goes on from by itself isn't.
    static func worthTelling(_ session: Session) -> Bool {
        session.limitHit != nil || session.followAsks || session.status == .waiting
            || (session.status == .error && session.continueAt == nil)
    }

    /// Whether the agent finished: told only to the phones that ask for it, and only if you're away as it finishes.
    /// One already read when it finished has nothing to tell (a routine's quiet run).
    static func finished(_ session: Session) -> Bool {
        session.status == .done && session.unread && !worthTelling(session)
    }

    /// The push's title and body. `name` is the agent's name. By default the body leaves out what the agent said,
    /// because it goes through someone else's server. `planned` names what Agents Overview says by itself.
    static func message(
        _ session: Session, name: String, place: String, details: Bool, planned: String? = nil
    ) -> (title: String, body: String) {
        if let planned, details, session.status == .done, !session.summary.isEmpty { return (planned, session.summary) }
        let what =
            session.limitHit != nil
            ? "hit its limit"
            : session.followAsks || session.status == .waiting
                ? "needs you" : session.status == .done ? "finished" : "ran into an error"
        return ("\(name) \(what)", details && !session.summary.isEmpty ? "\(place): \(session.summary)" : place)
    }

    /// Whether any of `ids` is a row muted past now, as the app keeps mutes (`Mutes`).
    static func muted(_ mutes: JSONValue?, _ ids: [String?], now: Date = Date()) -> Bool {
        guard case .object(let mutedUntil)? = mutes else { return false }
        return ids.contains { id in
            id.flatMap { mutedUntil[$0]?.number }.map { $0 > now.timeIntervalSince1970 } ?? false
        }
    }

    /// ntfy takes the title in the query, because a header would need its own encoding for anything but ASCII.
    static func request(_ url: URL, title: String, body: String) -> URLRequest? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        components.queryItems = (components.queryItems ?? []) + [URLQueryItem(name: "title", value: title)]
        guard let address = components.url else { return nil }
        var request = URLRequest(url: address, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.httpBody = Data(body.utf8)
        return request
    }

    static var inputIdle: TimeInterval {
        guard let any = CGEventType(rawValue: UInt32.max) else { return 0 }   // kCGAnyInputEventType
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
    }
}

extension ExtensionEvents {
    private var phoneAway: Bool { clients.uiState == ShownUI() || PhonePush.inputIdle >= PhonePush.awayAfter }

    /// Called once per stop by `heard`.
    func phoneHeard(_ session: Session) {
        if PhonePush.finished(session) {
            if phone.takesPushes, phoneAway { phoneSend(session) }
            return
        }
        guard PhonePush.worthTelling(session),
            PhonePush.url(settings[SettingKeys.phoneURL]) != nil || phone.takesPushes
        else { return }
        if phoneAway {
            phoneSend(session)
            return
        }
        phoneLook(session, asked: Date(), after: PhonePush.askAgainAfter)
    }

    /// Looks again at a question asked while you were here, while it stands: it goes to the phone once you've left.
    private func phoneLook(_ session: Session, asked: Date, after wait: TimeInterval) {
        queue.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, let now = live[session.id]?.snapshot, now.status == session.status,
                now.statusAt == session.statusAt
            else { return }
            switch PhonePush.next(waited: Date().timeIntervalSince(asked), away: phoneAway) {
            case .send: phoneSend(now)
            case .wait(let wait): phoneLook(session, asked: asked, after: wait)
            }
        }
    }

    private func phoneSend(_ session: Session) {
        let finished = PhonePush.finished(session)
        // The ntfy channel hears only what needs you.
        let url = finished ? nil : PhonePush.url(settings[SettingKeys.phoneURL])
        guard url != nil || phone.takesPushes else { return }
        let worktree = session.worktreeId.flatMap { id in
            Log.session.attempt("reading a workspace") { try store.worktree(id) } ?? nil
        }
        let mutes =
            Log.session.attempt("reading mutes") {
                try store.uiState(prefix: StateKeys.muted)[StateKeys.muted]
            } ?? nil
        guard !PhonePush.muted(mutes, [session.id, worktree?.id, worktree?.repoId]) else { return }
        let name =
            Log.session.attempt("reading a manifest") {
                try setup.manifest(session.agent, command: nil, fallbackArgv: session.argv).name
            }
            ?? session.agent ?? "Agent"
        let (title, body) = PhonePush.message(
            session, name: name, place: worktree?.displayName ?? session.displayTitle,
            details: settings[SettingKeys.phoneDetails], planned: store.plannedName(session))
        phone.hear(.push(title: title, body: body, agent: session.id, finished: finished))
        guard let url, let request = PhonePush.request(url, title: title, body: body) else { return }
        Task.detached {
            // Tries once more a little later, because right after a wake the network often isn't back yet, and the Mac
            // sleeps while you're away.
            for wait in [0, 30] {
                do {
                    try await Task.sleep(for: .seconds(wait))
                    _ = try await URLSession.shared.data(for: request)
                    return
                } catch {
                    Log.session.error("phone push: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }
}
