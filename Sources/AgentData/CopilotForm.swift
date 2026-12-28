import Core
import Foundation

/// What Copilot asks with `ask_user`: a message, and a form with a field for each question. A form of one field asks
/// what the message says.
struct CopilotForm {
    private let message: String
    /// What each field is called, its answers, and whether it is on or off.
    private var fields: [(name: String, options: [String], isSwitch: Bool)] = []

    /// `line` is the one the call was read from: the order of the fields is only there.
    init(_ sent: [String: Any], in line: Data) {
        message = sent["message"] as? String ?? ""
        let all = (sent["requestedSchema"] as? [String: Any])?["properties"] as? [String: [String: Any]] ?? [:]
        let places = all.keys.map { ($0, line.range(of: Data("\"\($0)\":{".utf8))?.lowerBound ?? .max) }
        for (key, _) in places.sorted(by: { ($0.1, $0.0) < ($1.1, $1.0) }) {
            guard let field = all[key] else { continue }
            let one = field["items"] as? [String: Any] ?? field, isSwitch = field["type"] as? String == "boolean"
            let titled = ((one["oneOf"] ?? one["anyOf"]) as? [[String: Any]])?.compactMap { $0["title"] as? String }
            let options = titled ?? (one["enumNames"] ?? one["enum"]) as? [String] ?? []
            fields.append((field["title"] as? String ?? key, isSwitch ? ["Yes", "No"] : options, isSwitch))
        }
    }

    private func question(_ name: String) -> String { fields.count == 1 && !message.isEmpty ? message : name }

    /// The call as the other agents make theirs.
    var call: [String: Any] {
        [
            "about": fields.count == 1 ? "" : message,
            "questions": fields.map { field in
                ["question": question(field.name), "options": field.options.map { ["label": $0] }] as [String: Any]
            }
        ]
    }

    /// The answers in what came of it: "User responded:", and a line for each field, "name: answer".
    func answers(in result: String?) -> [ChatLines.Answer] {
        ChatLines.answers(in: result ?? "", to: fields.map(\.name)) { "\n\($0): " }.map { name, answer in
            let isSwitch = fields.first { $0.name == name }?.isSwitch == true
            return (question(name), isSwitch ? answer == "true" ? "Yes" : "No" : answer)
        }
    }
}
