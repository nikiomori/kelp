import Agents
import Core
import Darwin
import Foundation
import os

/// Tells whether Codex trusts Kelp's hooks as `CodexHooks` passes them, by asking `codex app-server` (`hooks/list`,
/// about 0.1 s) once per Codex binary (its path, size and date). Only then do its sessions get the hooks. A hash Codex
/// doesn't agree with would stop the start at its "review these hooks" question, where the prompt Kelp types would
/// land. Until then, and with a Codex that has no hooks, the session's status comes from its screen as before.
/// A yes stands for good. A no stands for `noStands`, because it may only mean that Codex gave no answer: it was still
/// setting up its home, or the Mac was too busy.
final class CodexHookCheck: Sendable {
    private let known = OSAllocatedUnfairLock<[String: (answer: Bool, at: Date)]>(initialState: [:])
    private let ask: @Sendable (String) -> [String: Any]?
    private let askHost: @Sendable (RemoteHost) -> [String: Any]?
    private let noStands: TimeInterval

    init(
        ask: @escaping @Sendable (String) -> [String: Any]? = CodexHookCheck.hooksList,
        askHost: @escaping @Sendable (RemoteHost) -> [String: Any]? = CodexHookCheck.hooksList(on:),
        noStands: TimeInterval = 600
    ) {
        self.ask = ask
        self.askHost = askHost
        self.noStands = noStands
    }

    func agrees(_ path: String) -> Bool {
        check(Self.fingerprint(path), "codex at \(path)") { Self.agrees(ask(path)) }
    }

    /// Whether the Codex on a remote project's host trusts the hooks it gets there. It is asked over ssh, once per host
    /// while this kelpd runs (up to 10 s, at its first Codex session). With no Codex there, or one that doesn't know
    /// hooks, its screen is read until the host is asked again (Codex installed or updated there meanwhile).
    func agrees(on host: RemoteHost) -> Bool {
        check("ssh:" + host.host, "codex on \(host.host)") {
            Self.agrees(askHost(host), events: CodexHooks.hostEvents)
        }
    }

    private func check(_ id: String, _ what: String, _ ask: () -> Bool) -> Bool {
        if let known = known.withLock({ $0[id] }), known.answer || Date().timeIntervalSince(known.at) < noStands {
            return known.answer
        }
        let answer = ask()
        if !answer { Log.session.error("\(what, privacy: .public) doesn't take Kelp's hooks: its screen is read") }
        known.withLock { $0[id] = (answer, Date()) }
        return answer
    }

    /// Whether every Kelp hook is listed as trusted.
    static func agrees(
        _ answer: [String: Any]?, events: [CodexHooks.Event] = CodexHooks.events
    ) -> Bool {
        let entries = (answer?["result"] as? [String: Any])?["data"] as? [[String: Any]] ?? []
        let trusted = Set(
            entries.flatMap { $0["hooks"] as? [[String: Any]] ?? [] }
                .filter { $0["trustStatus"] as? String == "trusted" }.compactMap { $0["key"] as? String })
        return events.allSatisfy { trusted.contains(CodexHooks.key($0.label)) }
    }

    @Sendable static func hooksList(_ path: String) -> [String: Any]? {
        // Asks from a folder of its own, because a project's .codex hooks are a separate question and Kelp's hooks are
        // the same everywhere.
        let cwd = NSTemporaryDirectory()
        let params = #"{"cwds":["# + ShellQuote.doubleQuoted(cwd) + "]}"
        return AgentUsage.askCodex(path: path, args: CodexHooks.args, method: "hooks/list", params: params, within: 5)
    }

    /// Asks the host's Codex app server, started as its sessions are and with the hooks they get, about the project's
    /// folder. There is no terminal there and no password is asked (BatchMode), so a host that would ask counts as a
    /// no, at once.
    @Sendable static func hooksList(on host: RemoteHost) -> [String: Any]? {
        let codex = host.command(["codex", "app-server"] + CodexHooks.hostArgs)
        let params = #"{"cwds":["# + ShellQuote.doubleQuoted(host.path) + "]}"
        return AgentUsage.askCodex(
            argv: [host.ssh] + host.sshArgs(tty: false) + [codex], method: "hooks/list", params: params, within: 10)
    }

    /// Identifies the Codex binary, so a new Codex (an update replaces the file) is asked again.
    static func fingerprint(_ path: String) -> String {
        let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        var info = stat()
        guard stat(real, &info) == 0 else { return real }
        return "\(real)|\(info.st_size)|\(info.st_mtimespec.tv_sec)"
    }
}
