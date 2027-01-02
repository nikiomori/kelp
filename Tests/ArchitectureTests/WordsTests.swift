import Foundation
import Testing

/// Every phrase the app says, through `String(localized:)` or as a SwiftUI view's words, is in the String Catalog: one
/// left out shows in English in every language, and nothing else says so. A phrase's values (`\(name)`, or `%d` filled in
/// later) match any mark.
@Test func everyPhraseIsInTheCatalog() throws {
    let file = root.appendingPathComponent("Resources/Localizable.xcstrings")
    let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    let mark = #/%(\d+\$)?(@|l{0,2}[dufx]|\.\d+f|arg)/#
    let keys = try #require(json["strings"] as? [String: Any]).keys.map { $0.replacing(mark, with: "\u{0}") }
    let known = Set(keys.map { $0.replacing("%%", with: "%") })
    var missing: [String] = [], read = 0
    let view =
        #"\b(?:Text|Button|Toggle|Picker|Label|LabeledContent|Section|TitledSection|SettingField|Menu|help)\(\s*"#
    let heads = try [
        #"String\(\s*localized:\s*"#, view,
        view + #"[\w.]+ \? "#, view + #"[\w.]+ \? "[^"\n]*" : "#   // each side of `Text(months ? "…" : "…")`
    ].map { try NSRegularExpression(pattern: $0 + #""(?!"")"#) }
    for file in sources(appDirs + ["Sources/DesignKit", "Sources/EditorKit"]) {
        let whole = NSRange(file.text.startIndex..., in: file.text)
        for head in heads.flatMap({ $0.matches(in: file.text, range: whole) }) {
            guard let head = Range(head.range, in: file.text),
                let phrase = phrase(file.text[head.upperBound...])?.replacing(mark, with: "\u{0}")
            else { continue }
            read += 1
            // Only values and signs ("%lld%%"): nothing to translate.
            guard phrase.contains(where: \.isLetter), !known.contains(phrase) else { continue }
            let start = file.text[..<head.lowerBound].lastIndex(of: "\n") ?? file.text.startIndex
            guard !file.text[start..<head.lowerBound].contains("//") else { continue }   // an example in a comment
            missing.append("\(file.path):\(line(of: head.upperBound, in: file.text)) \(phrase)")
        }
    }
    #expect(read > 3000, "\(read): the phrases weren't found")
    #expect(missing == [], "add to Resources/Localizable.xcstrings")
}

/// The catalog stands in order, each phrase once. New phrases all added at its end kept two branches from being merged.
@Test func theCatalogIsInOrder() throws {
    let text = try String(contentsOf: root.appendingPathComponent("Resources/Localizable.xcstrings"), encoding: .utf8)
    let keys = text.split(separator: "\n").filter { $0.hasPrefix("    \"") && $0.hasSuffix("\": {") }
    #expect(keys.count > 5000, "\(keys.count): the phrases weren't found")
    let late = zip(keys, keys.dropFirst()).filter { !$0.unicodeScalars.lexicographicallyPrecedes($1.unicodeScalars) }
    #expect(late.map(\.1) == [], "run scripts/strings.sh sort")
}

/// The German texts say Sie to the user, and call an agent's turn a Runde.
@Test func theGermanTextsSpeakInOneVoice() throws {
    let file = root.appendingPathComponent("Resources/Localizable.xcstrings")
    let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    func values(_ part: Any?) -> [String] {   // one, or a plural's forms
        guard let part = part as? [String: Any] else { return [] }
        return (part["value"] as? String).map { [$0] } ?? part.values.flatMap(values)
    }
    let texts = try #require(json["strings"] as? [String: [String: Any]]).values.flatMap {
        values(($0["localizations"] as? [String: Any])?["de"])
    }
    let wrong = #/\b(?:[Dd]u|[Dd]ich|[Dd]ir|[Dd]eine?[mnrs]?|Zug|Antworte|Melde|Sag|Stoppe|Wähle)\b/#
    #expect(texts.count > 3000, "\(texts.count): the texts weren't found")
    #expect(texts.filter { $0.contains(wrong) } == [])
}

/// The number of a pull request, a line, a port or a process is a name, not an amount. In a text that is translated a
/// number gets a thousands' sign ("http://127.0.0.1:48,790"), unless it goes in as its digits.
@Test func aNumberThatIsANameKeepsItsDigits() throws {
    let grouped = try NSRegularExpression(
        pattern: #"(?:localized:\s*|\b(?:Text|Button|Toggle|Label|help)\(\s*)"(?:"")?[^"]*?"#
            + #"(?:#|PID |[Ll]ine |Column |(?<=[0-9"]):)\\\((?!String\()"#)
    let found = sources(appDirs + ["Sources/DesignKit", "Sources/EditorKit"]).flatMap { file in
        grouped.matches(in: file.text, range: NSRange(file.text.startIndex..., in: file.text)).compactMap {
            Range($0.range, in: file.text).map { "\(file.path):\(line(of: $0.upperBound, in: file.text))" }
        }
    }
    #expect(found == [], "say \\(String(number))")
}

/// A literal's words up to its closing quote, each value in it a "\0"; nil when it isn't closed on its line.
private func phrase(_ text: Substring) -> String? {
    var out = "", rest = text
    while let c = rest.popFirst() {
        if c == "\"" { return out }
        if c == "\n" { return nil }
        guard c == "\\" else {
            out.append(c)
            continue
        }
        switch rest.popFirst() {
        case "(":
            var depth = 1
            while depth > 0, let inner = rest.popFirst() {
                if inner == "(" { depth += 1 } else if inner == ")" { depth -= 1 }
                if inner == "\"" {   // a literal inside the value, with brackets of its own
                    guard phrase(rest) != nil else { return nil }
                    rest = afterLiteral(rest)
                }
            }
            out.append("\u{0}")
        case "n": out.append("\n")
        case "t": out.append("\t")
        case "u":
            guard let code = rest.prefixMatch(of: #/\{([0-9a-fA-F]+)\}/#) else { return nil }
            out.append(UInt32(code.1, radix: 16).flatMap(Unicode.Scalar.init).map(String.init) ?? "")
            rest = rest[code.range.upperBound...]
        case let other?: out.append(other)
        case nil: return nil
        }
    }
    return nil
}
/// What follows a literal whose opening quote was just read.
private func afterLiteral(_ text: Substring) -> Substring {
    var rest = text
    while let c = rest.popFirst(), c != "\"" { if c == "\\" { _ = rest.popFirst() } }
    return rest
}
