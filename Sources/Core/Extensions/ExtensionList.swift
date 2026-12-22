import Foundation

// An extension's list panel as extension.json declares it, and what its templates come to. Kelp's window shows these
// lists, and kelpd hands them to a paired phone, so both read them here.

/// `contributes.panels[].list`: a command whose output is the rows, and how each row reads.
public struct ExtensionList: Decodable, Sendable {
    public struct StatusMap: Decodable, Sendable {
        public var field: String
        public var map: [String: String]
    }
    public var command: String
    public var refresh: Double?
    public var title: String?, subtitle: String?, icon: String?
    /// A file path: dragging the row drags that file.
    public var drag: String?
    public var status: StatusMap?
    public var empty: String?
    public var actions: [ExtensionAction]?, toolbar: [ExtensionAction]?

    /// What the list's command printed, as rows: a JSON array, or one JSON object per line.
    public static func rows(_ output: String) -> [JSONValue] {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("["), let data = trimmed.data(using: .utf8),
            case .array(let array)? = try? JSONDecoder().decode(JSONValue.self, from: data)
        {
            return array
        }
        return trimmed.split(whereSeparator: \.isNewline).compactMap { line in
            line.data(using: .utf8).flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) }
        }
    }

    /// The template of a row's title.
    public var rowTitle: String { title ?? "${name}" }

    /// The status the row's field maps to (`working`, `waiting`, `done`, `idle`, `ended`), as the manifest writes it.
    public func status(of item: JSONValue) -> String? {
        guard let rule = status, let value = item[rule.field]?.shown else { return nil }
        return rule.map[value] ?? rule.map[value.lowercased()]
    }
}

/// A list action, toolbar button or command: exactly one of terminal / run / open / agent / session.
public struct ExtensionAction: Decodable, Sendable {
    /// The agent a `session` action starts, and what goes on top of its own launch (`SessionCreate.env`, `args`).
    public struct SessionStart: Decodable, Sendable {
        public var agent: String
        public var model: String?
        public var env: [String: String]?
        public var args: [String]?
    }
    public var id: String?
    public var title: String
    public var icon: String?, key: String?, confirm: String?
    /// For commands only: the menu bar menu the command is listed in (Tools when left out).
    public var menu: String?
    public var terminal: String?, run: String?, open: String?, agent: String?
    /// Starts an agent in a tab, as the window does: a command can't, since what Kelp runs for an extension is held to
    /// an agent's rules.
    public var session: SessionStart?
    /// A row's field: the row offers the action only while that field is true or has text (`offered(on:)`).
    public var when: String?

    private enum CodingKeys: String, CodingKey {
        case id, title, icon, key, confirm, menu, terminal, run, open, agent, session, when = "if"
    }

    /// The title in a menu or on a button: an action that asks first (`confirm`) ends in "…".
    public var shownTitle: String { confirm == nil || title.hasSuffix("…") ? title : title + "…" }

    /// Whether a row offers the action: always, or, with `if`, while that field of the row is true or has text. A
    /// toolbar's or a command's action has no row and is always there.
    public func offered(on item: JSONValue?) -> Bool {
        guard let when, let item else { return true }
        return !["", "false", "0"].contains(item[when]?.shown ?? "")
    }
}

extension JSONValue {
    /// The value as text: a string as it is, a whole number without ".0", null as nothing, anything else as JSON.
    public var shown: String {
        switch self {
        case .string(let text): text
        case .int(let number): String(number)
        case .double(let number): String(format: number == number.rounded() ? "%.0f" : "%g", number)
        case .bool(let flag): flag ? "true" : "false"
        case .null: ""
        default: (try? String(data: JSONEncoder().encode(self), encoding: .utf8)) ?? ""
        }
    }
}

/// Fills an extension's templates: `${Field}`, `${a.b}`, `${setting:key}`, and what `places` holds (`workspace.path`,
/// `workspace.branch`, `workspace.name`, `project.path`, `file`).
public struct ExtensionValues {
    public var places: [String: String], setting: (String) -> JSONValue?
    public init(places: [String: String], setting: @escaping (String) -> JSONValue?) {
        self.places = places
        self.setting = setting
    }

    private func value(_ key: String, _ item: JSONValue?) -> String {
        if let place = places[key] { return place }
        if key.hasPrefix("setting:") { return setting(String(key.dropFirst(8)))?.shown ?? "" }
        return key.split(separator: ".").reduce(item) { $0?[String($1)] }?.shown ?? ""
    }

    /// A template that is read (a title, a question, a prompt): the values go in as they are.
    public func text(_ template: String, _ item: JSONValue?) -> String {
        ShellTemplate.substitute(template) { value($0, item) }
    }

    /// A template that a shell runs. It gets the values as shell variables, never as text inside the command, so $(…)
    /// or a newline in a title can't run.
    public func command(_ template: String, _ item: JSONValue?) -> String {
        // Each value (the item's fields and the workspace's) is also given as KELP_<name>, for a command that reads
        // them that way.
        guard template.contains("KELP_") else { return ShellTemplate.fill(template) { value($0, item) } }
        var named = places
        if case .object(let fields)? = item { for (key, field) in fields { named[key] = field.shown } }
        return ShellTemplate.fill(template, named: named) { value($0, item) }
    }
}
