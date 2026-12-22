import Core
import Foundation

// The list panels of the user's extensions, on a phone. kelpd runs a panel's command itself, so the rows come with
// Kelp's window closed. A panel that is a web page stays on the Mac, since a page may run any command.

/// A list panel a phone may open: of an extension that is on, allowed as it is now, and has the tools it needs.
struct PhonePanel: Sendable {
    /// The extension's folder name and the panel's id.
    var id: String
    var title: String, list: ExtensionList, folder: String
    /// The extension's own settings, as its manifest sets them. settings.json holds only the changed ones.
    /// Limit: a template that reads one of Kelp's own settings gets nothing while that one is at its default, because
    /// those defaults are the window's.
    var defaults: [String: JSONValue]

    static func all(_ setup: SessionSetup) -> [PhonePanel] {
        struct Manifest: ExtensionPart {
            struct Panel: Decodable { var id: String, title: String, list: ExtensionList? }
            struct Setting: Decodable { var key: String, `default`: JSONValue? }
            struct Contributes: Decodable { var panels: [Panel]?, settings: [Setting]? }
            var id: String, requires: [String]?, contributes: Contributes?
        }
        let found = setup.allowedExtensions(Manifest.self) { manifest in
            manifest.contributes?.panels?.contains { $0.list != nil } == true
        }
        return found.flatMap { folder, manifest -> [PhonePanel] in
            guard (manifest.requires ?? []).allSatisfy({ LoginPath.find($0) != nil }) else { return [] }
            let name = folder.lastPathComponent
            let defaults = Dictionary(
                (manifest.contributes?.settings ?? []).compactMap { one in one.default.map { (one.key, $0) } },
                uniquingKeysWith: { first, _ in first })
            return (manifest.contributes?.panels ?? []).compactMap { panel in
                panel.list.map {
                    PhonePanel(
                        id: "\(name)/\(panel.id)", title: panel.title, list: $0, folder: name, defaults: defaults)
                }
            }
        }
    }

    /// The row as the page shows it. `item` is the row as the command printed it, which the page sends back with an
    /// action. The actions are those that only run a command: a terminal, a file or an agent opens on the Mac.
    func row(_ item: JSONValue, _ values: ExtensionValues) -> JSONValue {
        var fields: [String: JSONValue] = [
            "title": .string(values.text(list.rowTitle, item).plainLine), "item": item,
            "actions": .array(
                (list.actions ?? []).enumerated().compactMap { at, action in
                    guard let run = action.run, action.offered(on: item) else { return nil }
                    return .object([
                        "at": .int(at), "title": .string(action.title), "runs": .string(values.text(run, item)),
                        "asks": action.confirm.map { .string(values.text($0, item)) } ?? .null
                    ])
                })
        ]
        let subtitle = list.subtitle.map { values.text($0, item).plainLine } ?? ""
        if !subtitle.trimmingCharacters(in: .whitespaces).isEmpty { fields["subtitle"] = .string(subtitle) }
        if let status = list.status(of: item) { fields["status"] = .string(status) }
        return .object(fields)
    }
}

extension PhoneBridge {
    /// A phone's call is answered within this many seconds: a relay gives up on the Mac after 20.
    static let panelWait = 15.0
    /// The most bytes of rows sent, since a relay passes at most two megabytes and sealing adds a third.
    static let panelBytes = 1 << 20

    func panels() async -> [PhonePanel] {
        let setup = setup
        return await offloaded { PhonePanel.all(setup) } ?? []
    }

    /// The panel that a call names, with the project's workspace it runs in and what its templates read there.
    private func panel(_ sent: JSONValue?, in repo: Repo) async -> (PhonePanel, Worktree, ExtensionValues)? {
        guard let id = sent?["panel"]?.string, let panel = await panels().first(where: { $0.id == id }),
            let workspace = firstWorkspace(of: repo)
        else { return nil }
        let settings = settings
        // No file is focused: that is the window's.
        let values = ExtensionValues(places: [
            "workspace.path": workspace.path, "workspace.branch": workspace.branch,
            "workspace.name": workspace.displayName, "project.path": repo.path, "file": ""
        ]) { settings[$0] ?? panel.defaults[$0] }
        return (panel, workspace, values)
    }

    private static let noPanel = Reply.failed(404, "This panel is gone.")

    private func command(_ line: String, of panel: PhonePanel, in workspace: Worktree, limit: Double) -> ProcessRun {
        ProcessRun(
            argv: ["/bin/zsh", "-lc", line], cwd: workspace.path, timeLimit: limit, extensionId: panel.folder)
    }

    /// GET projects/<id>/panel {panel}: runs the panel's command and returns its rows, or in `error` why it failed.
    func panelRows(in repo: Repo, _ sent: JSONValue?) async -> Reply {
        guard let (panel, workspace, values) = await panel(sent, in: repo) else { return Self.noPanel }
        let list = panel.list, line = values.command(list.command, nil)
        let result: ProcessRun.Result
        do {
            result = try await call(command(line, of: panel, in: workspace, limit: Self.panelWait))
        } catch { return .failed(error) }
        var body: [String: JSONValue] = ["rows": .array([])]
        if let refresh = list.refresh { body["refresh"] = .double(refresh) }
        if let empty = list.empty { body["empty"] = .string(empty) }
        if result.timedOut {
            body["error"] = .string("The list's command took over \(Int(Self.panelWait)) seconds.")
        } else if result.code != 0, result.stdout.isEmpty {
            body["error"] = .string(Self.failure(result))
        } else {
            let all = ExtensionList.rows(result.stdout)
            var left = Self.panelBytes
            let rows = all.lazy.map { panel.row($0, values) }.prefix {
                let row = $0
                left -= Log.session.attempt("measuring a panel's row") { try JSONEncoder().encode(row).count } ?? left
                return left > 0
            }
            body["rows"] = .array(Array(rows))
            body["all"] = .int(all.count)
        }
        return Reply(status: 200, body: .object(body))
    }

    /// POST projects/<id>/panelrun {panel, at, item, runs}: runs the row's action numbered `at`. `runs` is the command
    /// the phone showed; when the panel's file now makes another of that row, nothing runs. A command still going
    /// after `wait` seconds goes on, and the phone is told so.
    func runPanelAction(in repo: Repo, _ sent: JSONValue?, wait: Double = panelWait) async -> Reply {
        guard let (panel, workspace, values) = await panel(sent, in: repo) else { return Self.noPanel }
        let actions = panel.list.actions ?? []
        guard let at = sent?["at"]?.int, actions.indices.contains(at), let run = actions[at].run,
            let item = sent?["item"], actions[at].offered(on: item),
            sent?["runs"]?.string == values.text(run, item)
        else { return .failed(409, "The panel changed. Check it and try again.") }
        let work = command(values.command(run, item), of: panel, in: workspace, limit: 60)
        let (answers, answer) = AsyncStream.makeStream(of: Reply.self)
        Task {
            do {
                let result = try await call(work)
                let error = result.code == 0 ? JSONValue.null : .string(Self.failure(result))
                answer.yield(Reply(status: 200, body: .object(["error": error])))
            } catch { answer.yield(.failed(error)) }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + wait) {
            answer.yield(Reply(status: 200, body: .object(["running": .bool(true)])))
        }
        return await answers.first { _ in true } ?? .failed(503, "The Mac is not answering.")
    }

    private static func failure(_ result: ProcessRun.Result) -> String {
        let said = (result.stderr.isEmpty ? result.stdout : result.stderr)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return said.isEmpty ? "Exit code \(result.code)" : String(said.suffix(600))
    }
}
