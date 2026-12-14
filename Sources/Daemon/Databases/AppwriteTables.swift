import Foundation

// Appwrite's tables, columns and indexes: the SQL that makes and drops them, and the calls it becomes.

extension AppwriteSQL {
    struct Column: Equatable {
        /// The end of the path that makes it ("string", "integer"…).
        var name: String, type: String
        var size: Int?, elements: [String] = []
        var required = false, array = false
        var preset: Value?
    }
    struct Index: Equatable {
        var name: String, table: String, type: String, columns: [String], orders: [String]
    }
    enum Change: Equatable {
        case createTable(String, [Column]), dropTable(String)
        case addColumn(String, Column), dropColumn(String, String)
        case createIndex(Index), dropIndex(String, String)
    }

    static let structureHelp =
        "For tables Kelp reads CREATE TABLE t (column type [NOT NULL] [DEFAULT value], …), ALTER TABLE t ADD COLUMN "
        + "column type … | DROP COLUMN column, CREATE [UNIQUE | FULLTEXT] INDEX name ON t (columns), DROP TABLE t, "
        + "DROP INDEX name ON t. Types: varchar(n), text, integer, double, boolean, datetime, email, url, ip, "
        + "enum('a', 'b'), each with [] for a list."

    /// The column types by the names SQL and Appwrite have for them.
    private static let types = [
        "varchar": "string", "string": "string", "char": "string", "text": "string",
        "integer": "integer", "int": "integer", "bigint": "integer",
        "double": "float", "float": "float", "real": "float",
        "boolean": "boolean", "bool": "boolean",
        "datetime": "datetime", "timestamp": "datetime", "timestamptz": "datetime",
        "email": "email", "url": "url", "ip": "ip", "enum": "enum"
    ]
    /// The size in characters of a `text` column, which Appwrite has no type for. Its database counts bytes up to
    /// 65 535, so a size past that gets a column that holds as many characters of any script.
    private static let textSize = 1_000_000

    /// Reads a statement about a table, not its rows. Returns nil when it starts with none of their words.
    static func change(_ parser: inout Parser) throws -> Change? {
        if parser.keyword("CREATE") { return try create(&parser) }
        if parser.keyword("ALTER") {
            try parser.expect("TABLE")
            let table = try parser.name()
            if parser.keyword("ADD") {
                _ = parser.keyword("COLUMN")
                return .addColumn(table, try column(&parser))
            }
            try parser.expect("DROP")
            _ = parser.keyword("COLUMN")
            return .dropColumn(table, try parser.name())
        }
        guard parser.keyword("DROP") else { return nil }
        if parser.keyword("TABLE") { return .dropTable(try parser.name()) }
        try parser.expect("INDEX")
        let index = try parser.name()
        try parser.expect("ON")
        return .dropIndex(try parser.name(), index)
    }

    private static func create(_ parser: inout Parser) throws -> Change {
        if parser.keyword("TABLE") {
            let table = try parser.name()
            return .createTable(table, try parser.list(column))
        }
        let type = parser.keyword("UNIQUE") ? "unique" : parser.keyword("FULLTEXT") ? "fulltext" : "key"
        try parser.expect("INDEX")
        let name = try parser.name()
        try parser.expect("ON")
        let table = try parser.name()
        let columns = try parser.list { parser in
            let column = try parser.name()
            let descending = parser.keyword("DESC")
            if !descending { _ = parser.keyword("ASC") }
            return (column, descending ? "DESC" : "ASC")
        }
        return .createIndex(
            Index(name: name, table: table, type: type, columns: columns.map(\.0), orders: columns.map(\.1)))
    }

    /// Reads a column, and refuses what Appwrite would, so the user isn't asked to allow a table it can't make.
    private static func column(_ parser: inout Parser) throws -> Column {
        let name = try parser.name(), said = try parser.name().lowercased()
        guard !name.hasPrefix("$") else {
            throw DatabaseFailure.failed("Appwrite makes $id, $createdAt and $updatedAt itself: leave \(name) out.")
        }
        guard let type = types[said] else {
            throw DatabaseFailure.failed("Appwrite has no column type \(said). " + structureHelp)
        }
        var column = Column(name: name, type: type)
        if type == "enum" {
            column.elements = try parser.list { parser in
                guard case .text(let element) = try parser.value() else {
                    throw DatabaseFailure.failed("enum takes its values as text: enum('a', 'b').")
                }
                return element
            }
        } else if said == "text" {
            column.size = textSize
        } else if type == "string" {
            guard let size = try parser.list({ try $0.number() }).first else { throw DatabaseFailure.failed(help) }
            column.size = size
        }
        if parser.symbol("[") {
            try parser.expectSymbol("]")
            column.array = true
        }
        while true {
            if parser.keyword("NOT") {
                try parser.expect("NULL")
                column.required = true
            } else if parser.keyword("DEFAULT") {
                let value = try parser.value()
                column.preset = value == .null ? nil : value
            } else if !parser.keyword("NULL") {
                break
            }
        }
        guard column.preset == nil || !column.required && !column.array else {
            throw DatabaseFailure.failed(
                "Appwrite takes no DEFAULT on a NOT NULL column or a list: leave one of them out of \(name).")
        }
        return column
    }
}

extension AppwriteSQL.Parser {
    /// Reads "(one, two, …)".
    mutating func list<T>(_ one: (inout Self) throws -> T) throws -> [T] {
        try expectSymbol("(")
        var out: [T] = []
        repeat { out.append(try one(&self)) } while symbol(",")
        try expectSymbol(")")
        return out
    }
}

extension AppwriteWire {
    /// How long Appwrite may take to make a table's columns or an index, which it does after it has answered.
    private static let madeWithin: TimeInterval = 60

    /// Makes one change to the tables. Appwrite's transactions hold rows only, so what was made in part is dropped
    /// again when the rest fails.
    /// Limit: a table is made with no permissions, so only API keys reach its rows until the user gives it some.
    static func change(_ endpoint: Endpoint, _ change: AppwriteSQL.Change) async throws {
        switch change {
        case .createTable(let table, let columns):
            _ = try await call(
                endpoint, "POST", "/tablesdb/\(path(endpoint.database))/tables", body: ["tableId": table, "name": table]
            )
            try await orDropped(endpoint, at(endpoint, table)) {
                for column in columns { try await add(endpoint, table, column) }
                try await settled(endpoint, table, "columns", columns.map(\.name))
            }
        case .addColumn(let table, let column):
            try await add(endpoint, table, column)
            try await orDropped(endpoint, at(endpoint, table, "columns", column.name)) {
                try await settled(endpoint, table, "columns", [column.name])
            }
        case .createIndex(let index):
            _ = try await call(
                endpoint, "POST", at(endpoint, index.table) + "/indexes",
                body: ["key": index.name, "type": index.type, "columns": index.columns, "orders": index.orders])
            try await orDropped(endpoint, at(endpoint, index.table, "indexes", index.name)) {
                try await settled(endpoint, index.table, "indexes", [index.name])
            }
        case .dropTable(let table): _ = try await call(endpoint, "DELETE", at(endpoint, table))
        case .dropColumn(let table, let column):
            _ = try await call(endpoint, "DELETE", at(endpoint, table, "columns", column))
            try await settled(endpoint, table, "columns", [column], gone: true)
        case .dropIndex(let table, let index):
            _ = try await call(endpoint, "DELETE", at(endpoint, table, "indexes", index))
            try await settled(endpoint, table, "indexes", [index], gone: true)
        }
    }

    private static func at(_ endpoint: Endpoint, _ table: String, _ parts: String...) -> String {
        (["/tablesdb/\(path(endpoint.database))/tables", path(table)] + parts.map(path)).joined(separator: "/")
    }

    private static func add(_ endpoint: Endpoint, _ table: String, _ column: AppwriteSQL.Column) async throws {
        var body: [String: Any] = ["key": column.name, "required": column.required, "array": column.array]
        if let size = column.size { body["size"] = size }
        if !column.elements.isEmpty { body["elements"] = column.elements }
        if let preset = column.preset {
            let type = column.type == "float" ? "double" : column.type   // what Appwrite calls it once it's made
            body["default"] = Kinds(columns: [], types: [column.name: (type, false)]).value(preset, column.name)
        }
        _ = try await call(endpoint, "POST", at(endpoint, table) + "/columns/" + column.type, body: body)
    }

    /// Runs `rest`, and drops what is at `made` when it fails. The error reported is the one `rest` failed with.
    private static func orDropped(_ endpoint: Endpoint, _ made: String, _ rest: () async throws -> Void) async throws {
        do { try await rest() } catch {
            // In a task of its own, so a stopped call still drops it
            let dropped = await Task { _ = try await call(endpoint, "DELETE", made) }.result
            guard case .failure(let why) = dropped else { throw error }
            Log.session.info("db half-made \(made) wasn't dropped: \(why)")
            let said = (error as? DatabaseFailure)?.message ?? error.localizedDescription
            throw DatabaseFailure.failed(said + " What was made before that is still there: drop it before you retry.")
        }
    }

    /// Waits until Appwrite has made the columns or indexes `keys` (or, with `gone`, dropped them): rows and indexes
    /// sent before that are refused. One that failed to be made earlier keeps that status while it is dropped.
    private static func settled(
        _ endpoint: Endpoint, _ table: String, _ what: String, _ keys: [String], gone: Bool = false
    ) async throws {
        let end = Date().addingTimeInterval(madeWithin)
        while true {
            let now = try await call(endpoint, "GET", at(endpoint, table))[what] as? [[String: Any]] ?? []
            let mine = now.filter { keys.contains($0["key"] as? String ?? "") }
            if !gone, let bad = mine.first(where: { $0["status"] as? String == "failed" }) {
                let why = bad["error"] as? String ?? ""
                throw DatabaseFailure.failed(
                    "Appwrite couldn't make \(bad["key"] as? String ?? "")" + (why.isEmpty ? "." : ": \(why)"))
            }
            let ready = mine.filter { $0["status"] as? String == "available" }
            if gone ? mine.isEmpty : ready.count == keys.count { return }
            guard Date() < end else {
                throw DatabaseFailure.failed(
                    "Appwrite hasn't finished with \(keys.joined(separator: ", ")) in \(Int(madeWithin)) s: is its "
                        + "databases worker running?")
            }
            try await Task.sleep(for: .milliseconds(300))
        }
    }
}
