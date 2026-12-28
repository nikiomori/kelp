import Foundation
import Testing

/// Every phrase the app says through `String(localized:)` is in the String Catalog: one left out shows in English in
/// every language, and nothing else says so. A phrase's values (`\(name)`, or `%d` filled in later) match any mark.
@Test func everyPhraseIsInTheCatalog() throws {
    let file = root.appendingPathComponent("Resources/Localizable.xcstrings")
    let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    let mark = #/%(\d+\$)?(@|l{0,2}[dufx]|\.\d+f|arg)/#
    let keys = try #require(json["strings"] as? [String: Any]).keys.map { $0.replacing(mark, with: "\u{0}") }
    let known = Set(keys.map { $0.replacing("%%", with: "%") })
    var missing: [String] = [], read = 0
    for file in sources(appDirs + ["Sources/DesignKit"]) {
        for head in file.text.matches(of: #/String\(\s*localized:\s*"(?!"")/#) {
            guard let phrase = phrase(file.text[head.range.upperBound...])?.replacing(mark, with: "\u{0}")
            else { continue }
            read += 1
            // Only values and signs ("%lld%%"): nothing to translate.
            guard phrase.contains(where: \.isLetter), !known.contains(phrase) else { continue }
            missing.append("\(file.path):\(line(of: head.range.lowerBound, in: file.text)) \(phrase)")
        }
    }
    #expect(read > 3000, "\(read): the phrases weren't found")
    #expect(missing == [], "add to Resources/Localizable.xcstrings")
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
