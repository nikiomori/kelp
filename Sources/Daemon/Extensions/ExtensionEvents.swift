import Core
import Foundation
import os

/// Runs `contributes.events` (docs/extensions.md): the commands an extension runs when an agent asks, finishes or
/// fails, or when a workspace is added. kelpd runs them, so they work with the window closed, and a push to a phone
/// needs nothing more. The event's details come in environment variables, never in the command's text, because they
/// hold what agents print and a shell would run it. Kelp's own push to a phone goes out from here too
/// (PhonePush.swift).
final class ExtensionEvents: Sendable {
    let root: URL, live: SessionTable, store: Store, settings: SettingsStore, clients: Clients
    let setup: SessionSetup   // which extensions the user allowed, and an agent's name
    let phone: PhoneBridge   // the phones that take pushes
    private let told = OSAllocatedUnfairLock(initialState: [String: AgentStatus]())
    /// Runs on one thread however many events fire. Limit: a command that hangs holds the next one back for its 30 s.
    let queue = DispatchQueue(label: "dev.kelp.extension-events", qos: .utility)
    /// When this daemon started. A status from before then was told by an earlier daemon, so it isn't told again.
    private let started = Date()

    init(
        root: URL, live: SessionTable, store: Store, settings: SettingsStore, clients: Clients, setup: SessionSetup,
        phone: PhoneBridge
    ) {
        self.root = root
        self.live = live
        self.store = store
        self.settings = settings
        self.clients = clients
        self.setup = setup
        self.phone = phone
    }

    /// Returns the event name for a saved session, once per stop. A child session's `done` fires nothing, because its
    /// result is for its parent to read, as with notifications.
    func event(of session: Session) -> String? {
        told.withLock { told in
            if session.status == .working || session.status == .exited { told[session.id] = nil }
            guard session.isAgent,
                told[session.id] != session.status,
                (session.statusAt ?? .distantPast) >= started,
                let name = [.waiting: "agent.waiting", .done: "agent.done", .error: "agent.failed"][session.status],
                session.parent == nil || session.status != .done
            else { return nil }
            told[session.id] = session.status
            return name
        }
    }

    /// How long a status has to stand before its event fires. A program may say idle for a second as a turn starts
    /// (Codex), and a question answered at once didn't need anybody away from the Mac.
    /// KELP_TEST_SLOW stretches it along with the tests' waits (in a sanitizer's run), so a status that has to stand
    /// still does, at the slower pace. Tests that only need events in order shorten it.
    let eventDelay = OSAllocatedUnfairLock(
        initialState: 2.5 * (ProcessInfo.processInfo.environment["KELP_TEST_SLOW"].flatMap(Double.init) ?? 1))

    /// Hears every saved change of a session (`Sessions.said`) and fires its event once per stop.
    func heard(_ session: Session) {
        guard let event = event(of: session) else { return }
        queue.asyncAfter(deadline: .now() + eventDelay.withLock { $0 }) { [weak self] in
            guard let self else { return }
            // When the session ended since, a result still stands, but a question has nobody left to answer it. It is
            // in the table a moment after its program ended.
            let now = live[session.id]?.snapshot.status ?? .exited
            guard now == session.status || (now == .exited && session.status != .waiting) else { return }
            let asks = session.status != .done
            fire(
                event, cwd: session.currentDir,
                values: [
                    "KELP_SESSION_ID": session.id, "KELP_AGENT": session.agent ?? "",
                    "KELP_TITLE": session.displayTitle,
                    "KELP_SUMMARY": asks ? session.summary : "", "KELP_WORKSPACE_ID": session.worktreeId ?? ""
                ])
            phoneHeard(session)
        }
    }

    func workspaceAdded(_ workspace: Worktree) {
        queue.async { [weak self] in
            self?.fire(
                "workspace.created", cwd: workspace.path,
                values: ["KELP_TITLE": workspace.displayName, "KELP_WORKSPACE_ID": workspace.id])
        }
    }

    /// Runs every handler of `event`. The manifests are read from disk each time, because events are rare and what's
    /// installed then takes effect without a reload. It blocks, so never call it on a session's queue or a reader.
    private func fire(_ event: String, cwd: String, values: [String: String]) {
        let env = ProcessInfo.processInfo.environment.merging(values.merging(["KELP_EVENT": event]) { a, _ in a }) {
            _, new in new
        }
        // On a remote project the folder isn't on this Mac.
        let folder = FileManager.default.fileExists(atPath: cwd) ? cwd : NSHomeDirectory()
        for (id, run) in handlers(of: event) {
            let argv = ["/bin/zsh", "-lc", run]
            let result = Log.session.attempt("running \(id)'s \(event)") {
                try Subprocess.run(argv, cwd: folder, env: env, timeLimit: 30)
            }
            if let result, result.status != 0 {
                Log.session.error("\(id, privacy: .public)'s \(event, privacy: .public) exited \(result.status)")
            }
        }
    }

    private func handlers(of event: String) -> [(id: String, run: String)] {
        struct Manifest: ExtensionPart {
            struct Contributes: Decodable { var events: [Handler]? }
            struct Handler: Decodable { var on: String, run: String }
            var id: String, contributes: Contributes?
            func handlers(_ event: String) -> [Handler] { contributes?.events?.filter { $0.on == event } ?? [] }
        }
        return setup.allowedExtensions(Manifest.self) { !$0.handlers(event).isEmpty }.flatMap { _, manifest in
            manifest.handlers(event).map { (manifest.id, $0.run) }
        }
    }
}
