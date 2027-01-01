import Core
import CoreDatabases
import Foundation

// Which changes ask even in a chat the user let change databases without asking (`DatabaseAllowAll`).

extension SQLText {
    /// Whether a change asks even after Allow All in This Chat. Only an INSERT, UPDATE, DELETE or REPLACE that was
    /// tried, and whose rows were counted (`changed`), goes through, and an UPDATE or DELETE only with a WHERE or LIMIT
    /// of its own. All else asks: a DROP, a TRUNCATE, any other DDL, a change inside another statement. The text is
    /// read every way its engine may read it (`Reading`), and one reading that says so is enough.
    /// Limit: it reads the text, so it stops accidents and not tricks. `DELETE FROM t WHERE true` goes through.
    static func alwaysAsks(_ sql: String, _ engine: DatabaseInfo.Engine, changed: Int?) -> Bool {
        guard changed != nil, ["INSERT", "UPDATE", "DELETE", "REPLACE"].contains(verb(sql)) else { return true }
        func has(_ text: String, _ pattern: String) -> Bool {
            text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
        return Reading.of(engine).contains { reading in
            let bare = bare(sql, reading)
            // INSERT INTO log WITH gone AS (DELETE FROM orders RETURNING *) SELECT …: its count is the INSERT's
            if has(bare, #"\(\s*(INSERT|UPDATE|DELETE|MERGE)\b"#) { return true }
            return ["UPDATE", "DELETE"].contains(verb(bare)) && !has(Databases.topLevel(bare), #"\b(WHERE|LIMIT)\b"#)
        }
    }

    /// Returns the statement with its comments turned into spaces and its quoted texts emptied, as `reading` has them.
    private static func bare(_ sql: String, _ reading: Reading) -> String {
        let chars = Array(sql)
        var out = "", from = 0
        func cut(_ range: Range<Int>, _ instead: String) {
            out += String(chars[from..<range.lowerBound]) + instead
            from = range.upperBound
        }
        walk(chars, reading, comment: { cut($0, " ") }, quote: { cut($0, "''") }, ends: { _ in })
        return out + String(chars[from...])
    }

    /// Returns the table a read is of, for the chat's card: the first name after a FROM, past the FROM of a function
    /// (`extract(year FROM at)`).
    static func readTable(_ sql: String, _ engine: DatabaseInfo.Engine) -> String? {
        let inFunction = #/\b(?:extract|trim|substring|overlay)\s*\([^()]*\)/#.ignoresCase()
        let text = uncommented(sql, Reading.of(engine)[0]).replacing(inFunction, with: "")
        let from = #/\bFROM\s+(?<name>(?:"[^"]+"|`[^`]+`|[\w$]+)(?:\.(?:"[^"]+"|`[^`]+`|[\w$]+))*)/#.ignoresCase()
        return text.firstMatch(of: from).map { $0.output.name.filter { !"\"`".contains($0) } }
    }
}
