import Foundation

/// The HTML form that oh-my-pi's `ask` tool asks with, read as its questions and the words around them.
public struct AskForm {
    public private(set) var questions: [SessionQuestion] = []
    /// What the form says beside its questions (findings, tables, drafts), as Markdown.
    public private(set) var about = ""

    /// What was said since the last question: what of it could ask the next one, whether it surely does, and all of it.
    private var said: [(asks: String, sure: Bool, text: String)] = []
    /// Where the question of each group of options is, by the name the options share.
    private var groups: [String: Int] = [:]
    /// The names of the boxes in the form: one alone is a question of its own.
    private var boxes: [String] = []

    private static let fields = ["input", "select", "textarea"]
    private static let headings = ["h1", "h2", "h3", "h4", "h5", "h6"]
    /// What stands on its own, asks nothing, and is shown as it is.
    private static let shown = ["ul", "ol", "table", "pre", "img"]
    private static let blocks = headings + shown + ["blockquote", "div", "fieldset", "legend", "p", "section"]

    /// nil for a form that asks nothing, or has a picture only the terminal can draw.
    public init?(html: String) {
        // A deck of cards, each answered yes or no, has tags of its own, which would be dropped as unknown.
        let known = html.replacing(/<(\/?)(booldeck|card)\b/) { $0.1.isEmpty ? "<div class=\"\($0.2)\"" : "</div" }
        guard
            let page = try? XMLDocument(xmlString: known, options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever]),
            let form = page.rootElement()?.all(["form"]).first, !html.contains(/<svg\b/.ignoresCase()),
            form.all(["img"]).allSatisfy({ $0.around("label") != nil || $0["src"]?.hasPrefix("data:") == false })
        else { return nil }
        boxes = form.all(["input"]).filter { $0["type"]?.lowercased() == "checkbox" }.compactMap { $0["name"] }
        read(form)
        if questions.isEmpty { return nil }
        tell()
    }

    /// Reads what is in `element`. The words between two blocks or fields go together.
    private mutating func read(_ element: XMLElement) {
        var words: [XMLNode] = []
        for child in element.children ?? [] {
            let part = child as? XMLElement, own = Self.fields + Self.blocks + ["label"]
            guard let part, own.contains(part.name ?? "") || !part.all(own).isEmpty else {
                if !["script", "style", "button"].contains(child.name) { words.append(child) }
                continue
            }
            say(words)
            words = []
            read(part: part)
        }
        say(words)
    }

    private mutating func read(part: XMLElement) {
        let fields = part.all(Self.fields)
        switch part.name {
        case "input", "select", "textarea": ask(part)
        case "label" where !fields.isEmpty: fields.forEach { ask($0) }
        case "label" where part["for"] != nil: break   // read with its field
        case "div" where part["class"] == "card":
            let before = said.count, deck = part.around("div")
            read(part)
            let first = said[before...].firstIndex { !$0.asks.isEmpty }
            add(
                first.map { said.remove(at: $0).asks } ?? part["name"] ?? "",
                [part["yes"] ?? deck?["yes"] ?? "Yes", part["no"] ?? deck?["no"] ?? "No"])
        case "legend":
            // It asks the one question of its fieldset, whatever is explained under it.
            let names = part.around("fieldset")?.all(Self.fields).compactMap { $0["name"] } ?? []
            say([part], sure: Set(names).count == 1)
        case let name? where fields.isEmpty && Self.shown.contains(name): say([part], asks: false)
        default: if fields.isEmpty && part.all(Self.blocks).isEmpty { say([part]) } else { read(part) }
        }
    }

    private mutating func say(_ nodes: [XMLNode], asks: Bool = true, sure: Bool = false) {
        let text = nodes.map(\.markdown).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { said.append((asks ? nodes.map(\.words).joined(separator: " ") : "", sure, text)) }
    }

    /// The words that ask the next question.
    private mutating func asking() -> String? {
        let index = said.firstIndex(where: \.sure) ?? said.lastIndex { !$0.asks.isEmpty }
        return index.map { said.remove(at: $0).asks }
    }

    /// Reads one field: a question of its own, or an option of its group's.
    private mutating func ask(_ field: XMLElement) {
        let kind = field.name == "input" ? field["type"]?.lowercased() ?? "text" : field.name
        guard let name = field["name"], !["hidden", "submit", "button", "reset", "image"].contains(kind) else { return }
        let label = field.label
        switch kind {
        case "radio", "checkbox":
            let option = label ?? field["value"] ?? name
            if kind == "checkbox", boxes.count(where: { $0 == name }) == 1 {
                return add(option, [field.marked("Yes"), "No"])
            }
            if groups[name] == nil {
                groups[name] = questions.count
                add(asking() ?? name, [], several: kind == "checkbox")
            }
            groups[name].map { questions[$0].options.append(.init(label: field.marked(option))) }
        case "select":
            let options = field.all(["option"]).filter { $0["value"] != "" }
            add(label ?? asking() ?? name, options.map { $0.marked($0.words) }, several: field["multiple"] != nil)
        default: add(label ?? asking() ?? name, field["value"].map { [$0 + Self.recommended] } ?? [])
        }
    }

    private mutating func add(_ question: String, _ options: [String], several: Bool = false) {
        questions.append(.init(question: question, options: options.map { .init(label: $0) }, several: several))
        tell()
    }

    private mutating func tell() {
        about = ([about] + said.map(\.text)).filter { !$0.isEmpty }.joined(separator: "\n\n")
        said = []
    }

    /// What an option the form picks by itself ends in: agents are told to pick the one they recommend.
    static let recommended = " (Recommended)"
}

extension AskForm {
    /// A hook's payload with such a form as the questions of Claude Code's dialog, which the rest of Kelp reads. Any
    /// other payload stays as it is; nil for a form only the terminal can show.
    public static func translated(_ payload: JSONValue) -> JSONValue? {
        guard payload["tool_name"]?.string == "ask", case .object(var fields) = payload else { return payload }
        guard let form = payload["tool_input"]?["html"]?.string.flatMap(AskForm.init) else { return nil }
        let questions = form.questions.map { one -> JSONValue in
            let options = one.options.map { JSONValue.object(["label": .string($0.label)]) }
            return .object([
                "question": .string(one.question), "multiSelect": .bool(one.several), "options": .array(options)
            ])
        }
        fields["tool_name"] = .string("AskUserQuestion")
        fields["tool_input"] = .object(["questions": .array(questions)])
        return .object(fields)
    }
}

extension XMLNode {
    /// Its text on one line, with a picture's words, and without what is in a field.
    fileprivate var words: String {
        func text(_ node: XMLNode) -> String {
            guard let element = node as? XMLElement else { return node.stringValue ?? "" }
            if element.name == "img" { return element["alt"] ?? "" }
            if node != self, ["select", "textarea"].contains(element.name) { return "" }
            return (element.children ?? []).map(text).joined()
        }
        return text(self).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    fileprivate var markdown: String {
        guard let element = self as? XMLElement else { return (stringValue ?? "").replacing(/\s+/, with: " ") }
        let inside = (element.children ?? []).map(\.markdown).joined()
        let line = inside.trimmingCharacters(in: .whitespacesAndNewlines)
        switch element.name {
        case "br": return "\n"
        case "code": return "`\(line)`"
        case "b", "strong", "legend": return line.isEmpty ? "" : "**\(line)**"
        case "i", "em": return line.isEmpty ? "" : "*\(line)*"
        case "h1", "h2", "h3", "h4", "h5", "h6": return line.isEmpty ? "" : "### \(line)"
        case "a": return "[\(line)](\(element["href"] ?? ""))"
        case "img": return "![\(element["alt"] ?? "")](<\(element["src"] ?? "")>)"
        case "pre":
            let kind = ([element] + element.all(["code"])).compactMap { $0["class"] }.joined(separator: " ")
            let language = kind.contains("mermaid") ? "mermaid" : kind.firstMatch(of: /language-(\w+)/)?.1 ?? ""
            return "```\(language)\n\((stringValue ?? "").trimmingCharacters(in: .newlines))\n```"
        case "ul", "ol":
            let items = (element.children ?? []).map(\.markdown).filter { !$0.allSatisfy(\.isWhitespace) }
            let lines = items.enumerated().map { index, item in
                (element.name == "ol" ? "\(index + 1). " : "- ")
                    + item.trimmingCharacters(in: .whitespacesAndNewlines).replacing("\n", with: "\n   ")
            }
            return "\n" + lines.joined(separator: "\n")
        case "table":
            var rows = element.all(["tr"]).map { row in
                row.all(["th", "td"]).map { $0.words.replacing("|", with: "\\|") }
            }
            guard let first = rows.first else { return "" }
            rows.insert(first.map { _ in "---" }, at: 1)
            return rows.map { "| " + $0.joined(separator: " | ") + " |" }.joined(separator: "\n")
        default: return inside
        }
    }
}

extension XMLElement {
    fileprivate subscript(name: String) -> String? { attribute(forName: name)?.stringValue }

    /// The elements of these names in it. A path (`.//input`) finds some that come after it as well.
    fileprivate func all(_ names: [String]) -> [XMLElement] {
        (children ?? []).compactMap { $0 as? XMLElement }.flatMap {
            (names.contains($0.name ?? "") ? [$0] : []) + $0.all(names)
        }
    }

    /// The nearest element of this name it is in.
    fileprivate func around(_ name: String) -> XMLElement? {
        (parent as? XMLElement).flatMap { $0.name == name ? $0 : $0.around(name) }
    }

    /// What the form says of a field. nil when it says nothing.
    fileprivate var label: String? {
        let named = self["id"].flatMap { id in
            rootDocument?.rootElement()?.all(["label"]).first { $0["for"] == id }
        }
        return (around("label") ?? named).map(\.words).flatMap { $0.isEmpty ? nil : $0 }
    }

    fileprivate func marked(_ option: String) -> String {
        self["checked"] ?? self["selected"] == nil ? option : option + AskForm.recommended
    }
}
