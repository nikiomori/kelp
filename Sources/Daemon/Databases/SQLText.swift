import Core
import CoreDatabases
import Foundation

/// Reads SQL as text: how it splits into statements, and what kind the first one is. Quotes ('…', "…", `…`,
/// $tag$…$tag$) and comments (-- …, /* … */) are skipped, so a ";" inside them doesn't split a statement.
/// Limit: this is Kelp's own reading of each engine's grammar, and what it decides (one statement or several, which
/// kind) guards an agent's writes beyond the READ ONLY transaction the engine enforces. A form it misreads needs a fix
/// of its own, because the category is open-ended and the cases here don't close it.
enum SQLText {
    /// One way an engine may read quotes and comments, where engines differ. MySQL takes \\' as an escaped quote
    /// (unless NO_BACKSLASH_ESCAPES), takes `#` as a comment and `--` as one only before a space, and has no $tag$.
    /// Postgres (and DuckDB, which uses its parser) nests /* */ and decides the \\ escape literal by literal. An E'…'
    /// has it and a plain '…' doesn't, unless standard_conforming_strings is off, when every string has it.
    struct Reading {
        /// Which strings take \\' as an escaped quote. `afterE` means only E'…' (Postgres and DuckDB as they come).
        /// `afterEAndOn` also covers a '…' that continues an E'…' after a line break, which Postgres reads as more of
        /// the E'…' and DuckDB as a plain string. The other prefixes need nothing, because U&'…', B'…', X'…' and N'…'
        /// end at the first quote that isn't doubled, as a plain string does (a \\ in U&'…' spells a character, never
        /// a quote).
        enum Backslash: CaseIterable { case none, all, afterE, afterEAndOn }

        var backslash = Backslash.all, mysql = false, nested = false, dollar = true

        /// Returns each way `engine` may read a statement. Text counts as one statement only if every reading says so
        /// (`single`).
        static func of(_ engine: DatabaseInfo.Engine) -> [Reading] {
            switch engine {
            case .postgres, .duckdb:
                Backslash.allCases.flatMap { backslash in
                    [false, true].map { Reading(backslash: backslash, nested: $0) }
                }
            case .mysql: [.none, .all].map { Reading(backslash: $0, mysql: true, dollar: false) }
            // Appwrite's statements are Kelp's own narrow SQL, translated to its API one statement at a time
            case .sqlite, .appwrite: [Reading(backslash: .none, dollar: false)]
            }
        }
    }

    /// Splits SQL into statements, each trimmed, and drops empty ones (after a trailing ";", or only a comment).
    static func statements(_ sql: String, _ reading: Reading = Reading()) -> [String] {
        let chars = Array(sql)
        var parts: [String] = [], start = 0
        walk(chars, reading, comment: { _ in }) { at in
            parts.append(String(chars[start..<at]))
            start = at + 1
        }
        if start < chars.count { parts.append(String(chars[start...])) }
        return parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !code($0).isEmpty }
    }

    /// Returns the statement with each comment turned into a space, as its engine reads it (`reading`). Text checks
    /// read this form, because the engine takes `INTO/**/OUTFILE` as `INTO OUTFILE`.
    static func uncommented(_ sql: String, _ reading: Reading) -> String {
        let chars = Array(sql)
        var out = "", from = 0
        walk(
            chars, reading,
            comment: { range in
                out += String(chars[from..<range.lowerBound]) + " "
                from = range.upperBound
            }
        ) { _ in }
        return out + String(chars[from...])
    }

    /// Reads `chars` as `reading` says and skips quotes. It reports each comment's range, each quoted text's, and each
    /// ";" that ends a statement.
    static func walk(
        _ chars: [Character], _ reading: Reading, comment: (Range<Int>) -> Void,
        quote: (Range<Int>) -> Void = { _ in }, ends: (Int) -> Void
    ) {
        var i = 0
        func at(_ index: Int) -> Character? { index < chars.count ? chars[index] : nil }
        func skip(to end: String, from index: Int) -> Int {
            let target = Array(end)
            var position = index
            while position < chars.count {
                if Array(chars[position..<min(position + target.count, chars.count)]) == target {
                    return position + target.count
                }
                position += 1
            }
            return chars.count
        }
        func endOfComment(from index: Int) -> Int {
            var depth = 1, j = index
            while j < chars.count {
                if chars[j] == "*", at(j + 1) == "/" {
                    depth -= 1
                    j += 2
                    if depth == 0 || !reading.nested { return j }
                } else if reading.nested, chars[j] == "/", at(j + 1) == "*" {
                    depth += 1
                    j += 2
                } else {
                    j += 1
                }
            }
            return chars.count
        }
        /// Whether `index` continues a name that comes before it (`nameE'…'`, `a1$$`), as Postgres' lexer reads it.
        /// Digits and `$` belong to a name only after a letter or `_`, so `1E'…'` is a number followed by an E'…'.
        func inName(_ index: Int) -> Bool {
            var j = index - 1
            while j >= 0, ("0"..."9").contains(chars[j]) || chars[j] == "$" { j -= 1 }
            return j >= 0 && (chars[j].isLetter || chars[j] == "_" || !chars[j].isASCII)
        }
        /// Whether the ' at `index` opens an E'…', which needs an E or e right before it that isn't part of a name.
        func afterE(_ index: Int) -> Bool {
            index > 0 && (chars[index - 1] == "E" || chars[index - 1] == "e") && !inName(index - 1)
        }
        // True when an E'…' just closed with only spaces and comments since, so a ' here continues it (`afterEAndOn`)
        var goesOn = false
        while i < chars.count {
            let char = chars[i], next = at(i + 1)
            let continues = goesOn
            if !char.isWhitespace { goesOn = false }
            switch char {
            case "'", "\"", "`":
                let escapes =
                    switch reading.backslash {
                    case .none: false
                    case .all: char != "`"
                    case .afterE: char == "'" && afterE(i)
                    case .afterEAndOn: char == "'" && (afterE(i) || continues)
                    }
                goesOn = escapes && reading.backslash == .afterEAndOn
                var end = i + 1
                while end < chars.count {
                    if chars[end] == char {
                        if at(end + 1) == char {
                            end += 2   // '' inside a string
                            continue
                        }
                        break
                    }
                    if escapes, chars[end] == "\\", end + 1 < chars.count { end += 1 }
                    end += 1
                }
                quote(i..<min(end + 1, chars.count))
                i = end + 1
            case "-" where next == "-" && (!reading.mysql || at(i + 2).map { $0.isWhitespace } ?? true):
                let from = i
                i = skip(to: "\n", from: i + 2)
                comment(from..<i)
                goesOn = continues
            case "#" where reading.mysql:
                let from = i
                i = skip(to: "\n", from: i + 1)
                comment(from..<i)
                goesOn = continues
            case "/" where next == "*":
                let from = i
                i = endOfComment(from: i + 2)
                comment(from..<i)
                goesOn = continues
            case "$" where reading.dollar && !inName(i):
                // $$ or $tag$ opens a Postgres dollar-quoted string, which runs to the same tag (a tag doesn't start
                // with a digit).
                var end = i + 1
                while end < chars.count,
                    chars[end].isLetter || chars[end] == "_" || (end > i + 1 && chars[end].isNumber)
                {
                    end += 1
                }
                if end < chars.count, chars[end] == "$" {
                    let from = i
                    i = skip(to: String(chars[i...end]), from: end + 1)
                    quote(from..<i)
                } else {
                    i += 1
                }
            case ";":
                ends(i)
                i += 1
            default: i += 1
            }
        }
    }

    /// Returns the statement without its leading comments, for telling what kind of statement it is.
    static func code(_ sql: String) -> String {
        var text = sql
        while true {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("--") || trimmed.hasPrefix("#") {
                text = trimmed.firstIndex(of: "\n").map { String(trimmed[trimmed.index(after: $0)...]) } ?? ""
            } else if trimmed.hasPrefix("/*"), let end = trimmed.range(of: "*/") {
                text = String(trimmed[end.upperBound...])
            } else {
                return trimmed
            }
        }
    }

    /// Returns the statement's first word, upper-cased: SELECT, UPDATE, WITH…
    static func verb(_ sql: String) -> String {
        String(code(sql).prefix { $0.isLetter }).uppercased()
    }

    /// Whether the count a statement reports is the rows it changes: an INSERT, UPDATE, DELETE, MERGE or REPLACE.
    static func countsItsRows(_ sql: String) -> Bool {
        ["UPDATE", "DELETE", "INSERT", "MERGE", "REPLACE"].contains(verb(sql))
    }

    /// Whether a statement that reads as a query changed rows from inside: a change in a WITH (`WITH d AS (DELETE …)
    /// SELECT 1`), an EXPLAIN ANALYZE of one, a function or procedure that writes. Its count is of what it returns
    /// (or nothing), not of the rows it changes, so the number of rows it may change can't be held to the trial's.
    static func changesUncounted(_ sql: String) -> Bool {
        ["WITH", "EXPLAIN", "SELECT", "CALL", "EXEC", "EXECUTE", "VALUES", "TABLE"].contains(verb(sql))
    }

    /// Returns the one statement a call may run. More than one statement, or a client command (psql's \…, duckdb's
    /// .…), is refused before anything runs. Running one at a time keeps a read-only transaction whole (a "COMMIT;
    /// DELETE …" would end it), and makes what the user allowed everything that runs. The text is read every way its
    /// engine might read it (`Reading`), because a client that splits a script itself (psql -c, mysql, MySQL's
    /// multi-statements) splits it the way that engine does. When the readings disagree on where the statement ends,
    /// it is refused.
    static func single(_ sql: String, _ engine: DatabaseInfo.Engine) throws -> String {
        let readings = Reading.of(engine)
        let all = statements(sql, readings[0])
        guard let only = all.first else { throw DatabaseFailure.failed("There's no statement to run.") }
        guard all.count == 1 else {
            throw DatabaseFailure.failed("One statement at a time: this has \(all.count). Run them one by one.")
        }
        guard readings.allSatisfy({ statements(sql, $0).count <= 1 }) else {
            throw DatabaseFailure.failed(
                "Kelp can't tell where this statement ends (a \\' or --x reads differently in each engine, a \\' in "
                    + "E'…' too): write the quote as '' and put a space after --.")
        }
        let code = code(only)
        guard !code.hasPrefix("\\"), !code.hasPrefix(".") else {
            throw DatabaseFailure.failed(
                "That's a client's command (psql's \\…, duckdb's .…), not SQL: Kelp runs SQL only.")
        }
        guard !only.contains("/*!"), !only.contains("/*M!") else {
            throw DatabaseFailure.failed(
                "MySQL runs what's in /*! … */: Kelp doesn't send those. Write it as plain SQL.")
        }
        return only
    }

    /// The verbs that start, end or hand over a transaction (PREPARE TRANSACTION, XA). None of them may be one of
    /// several statements.
    private static let endsATransaction: Set<String> = [
        "BEGIN", "START", "COMMIT", "END", "ROLLBACK", "ABORT", "SAVEPOINT", "RELEASE", "PREPARE", "XA"
    ]

    /// Returns the statements a call may run: one (`single`), or several to run in one transaction, each checked as a
    /// single one is. They are refused when the engine's readings don't agree on where they end, or when one of them
    /// starts or ends a transaction, because they run in Kelp's own transaction.
    static func several(_ sql: String, _ engine: DatabaseInfo.Engine) throws -> [String] {
        let readings = Reading.of(engine)
        let all = statements(sql, readings[0])
        guard all.count > 1 else { return [try single(sql, engine)] }
        guard readings.allSatisfy({ statements(sql, $0) == all }) else {
            throw DatabaseFailure.failed(
                "Kelp can't tell where these statements end (a \\' or --x reads differently in each engine, a \\' in "
                    + "E'…' too): write the quote as '' and put a space after --.")
        }
        for one in all {
            _ = try single(one, engine)
            if Self.endsATransaction.contains(verb(one)) {
                throw DatabaseFailure.failed(
                    "Several statements run in one transaction of Kelp's own, all of them or none: leave out "
                        + "\(verb(one)).")
            }
        }
        return all
    }

    /// Returns why a statement is refused to agents when it reaches past the database to the server it runs on, in a
    /// way a read-only transaction lets through, and nil when it doesn't. For Postgres that is COPY (to a file or a
    /// program), a DO block (whose EXECUTE builds a statement no text check sees), the functions that read or write
    /// the server's files or end others' sessions, and the built-in ones that run a query given as text
    /// (`query_to_xml('pg_read' || '_file(…)', …)`, `ts_stat`), which no text check reads. It is also a name spelled
    /// in Unicode escapes (`U&"…"`), which the check couldn't read either. MySQL has `pastTheMySQLDatabase`.
    /// This is a text check, so a function of the database's own can still do these things. The role Kelp connects
    /// as bounds that (a production database refuses agents a superuser, `Databases.query`).
    static func pastTheDatabase(_ sql: String, _ engine: DatabaseInfo.Engine) -> String? {
        // Check the text as the engine reads it, each comment as a space, in every way it may read it (`Reading.of`)
        for reading in Reading.of(engine) {
            if let why = pastTheDatabase(read: uncommented(sql, reading), engine) { return why }
        }
        return nil
    }

    private static func pastTheDatabase(read sql: String, _ engine: DatabaseInfo.Engine) -> String? {
        // DuckDB needs no check here, because -safe holds it to its file
        if engine == .mysql { return pastTheMySQLDatabase(sql) }
        guard engine == .postgres else { return nil }
        switch verb(sql) {
        case "COPY": return "COPY reaches the server's files and programs: read with SELECT instead."
        case "DO": return "A DO block runs statements Kelp can't read first: run each as a statement of its own."
        default: break
        }
        // U&"pg_read_fil\0065" spells a name in escapes, which no word check reads
        if sql.range(of: #"\bU&\s*["']"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return "Kelp doesn't run U&'…' or U&\"…\" for agents: write the name or text as it is."
        }
        let pattern =
            #"\b(lo_import|lo_export|pg_read_file|pg_read_binary_file|pg_ls_\w+|pg_stat_file|pg_promote|"#
            + #"pg_file_write|pg_terminate_backend|pg_cancel_backend|pg_reload_conf|pg_rotate_logfile|dblink\w*|"#
            + #"query_to_xml\w*|query_to_xmlschema|ts_stat|ts_rewrite)\b"#
        guard let found = sql.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return nil }
        return "\(sql[found].lowercased()) can reach past the database to its server: Kelp doesn't run it for agents."
    }

    /// Checks for MySQL's own ways past the database to the server's files, which a read-only transaction lets through
    /// with the FILE privilege: SELECT … INTO OUTFILE / DUMPFILE, LOAD_FILE(), LOAD DATA … INFILE.
    private static func pastTheMySQLDatabase(_ sql: String) -> String? {
        let pattern = #"\b(INTO\s+(OUTFILE|DUMPFILE)|LOAD_FILE\s*\(|LOAD\s+(DATA|XML)\b)"#
        guard sql.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil else { return nil }
        return "It reads or writes the server's files: Kelp doesn't run it for agents."
    }

    /// Whether a statement may run as a read, with the database refusing a change in its read-only transaction. On
    /// MySQL only reads may, not DDL or anything else, because MySQL commits the transaction before a DROP or ALTER and
    /// runs it outside.
    static func mayTryAsRead(_ sql: String, _ engine: DatabaseInfo.Engine) -> Bool {
        engine != .mysql
            || ["SELECT", "SHOW", "DESC", "DESCRIBE", "EXPLAIN", "WITH", "TABLE", "VALUES"].contains(verb(sql))
    }

    /// Whether a change can be tried and rolled back. MySQL rolls back only row changes (INSERT, UPDATE, DELETE,
    /// REPLACE). Its DDL commits as it runs, so the user is asked about it untried, as about a change to Appwrite's
    /// tables.
    static func mayTry(_ sql: String, _ engine: DatabaseInfo.Engine) -> Bool {
        ![.mysql, .appwrite].contains(engine) || ["INSERT", "UPDATE", "DELETE", "REPLACE"].contains(verb(sql))
    }

    /// Adds `RETURNING *` to an UPDATE, DELETE or INSERT that doesn't already return rows, so a trial's preview can
    /// show what it changed. Returns nil when the statement should be left as it is.
    static func returning(_ statement: String) -> String? {
        guard ["UPDATE", "DELETE", "INSERT"].contains(verb(statement)),
            code(statement).range(of: #"\breturning\b"#, options: [.regularExpression, .caseInsensitive]) == nil
        else { return nil }
        return statement + "\nRETURNING *"   // on a line of its own, because the statement can end in a -- comment
    }
}

/// Why a statement didn't run, in words for the agent or the user.
enum DatabaseFailure: Error, Equatable {
    /// A read that would change something: the database refused it in a read-only transaction.
    case change
    case failed(String)

    /// What a runner that can't run several statements in one transaction says (`DatabaseRunner.batch`).
    static let noBatch = failed("Several statements in one go aren't run on this database yet: run them one by one.")

    var message: String {
        switch self {
        case .change: "It changes the database."
        case .failed(let text): text
        }
    }
}
