import Core
import CoreDatabases
import Foundation

/// Talks to Appwrite (1.8, TablesDB) over its REST API: a project's database, its tables and rows. The database's host
/// is the endpoint ("https://appwrite.example.com", with or without /v1), its user is the project's ID, and its
/// password is an API key. Appwrite has no SQL, so the statements that Kelp's tab and agents write are read in a narrow
/// form and sent as Appwrite queries —
/// SELECT * | count(*) | columns FROM t [WHERE …] [ORDER BY …] [LIMIT n] [OFFSET n]; INSERT INTO t (…) VALUES (…), …;
/// UPDATE t SET … WHERE …; DELETE FROM t WHERE …. A WHERE has =, <>, <, <=, >, >=, [NOT] LIKE ('%a%', 'a%', '%a'),
/// IS [NOT] NULL, [NOT] IN (…), [NOT] BETWEEN, AND, OR and brackets. The user's edits go in one Appwrite transaction.
/// Tables, columns and indexes are made and dropped by `change`.
struct AppwriteWire: DatabaseRunner {
    let connection: DatabaseConnection
    /// An Appwrite change can't be tried and taken back, so its count is only how many rows matched when the user was
    /// asked.
    var holdsAllowed: Bool { false }

    struct Endpoint {
        var base: String, project: String, key: String, database: String
    }

    static func endpoint(_ databaseConnection: DatabaseConnection) throws -> Endpoint {
        let db = databaseConnection.database
        var host = (db.host ?? "").trimmingCharacters(in: .whitespaces)
        var scheme = db.ssl == "disable" ? "http" : "https"
        for prefix in ["https://", "http://"] where host.hasPrefix(prefix) {
            scheme = String(prefix.dropLast(3))
            host.removeFirst(prefix.count)
        }
        while host.hasSuffix("/") { host.removeLast() }
        if host.hasSuffix("/v1") { host.removeLast(3) }
        guard !host.isEmpty else { throw DatabaseFailure.failed("\(db.name) has no endpoint (https://…/v1).") }
        guard let project = db.user, !project.isEmpty else {
            throw DatabaseFailure.failed("\(db.name) needs its Project ID: the project's Settings in Appwrite.")
        }
        guard let key = databaseConnection.password, !key.isEmpty else {
            throw DatabaseFailure.failed(
                "Kelp has no password for \(db.name), its API key: Edit… to paste one (the project's Overview › "
                    + "API keys, with databases.read, tables.read, rows.read and rows.write, and tables.write to make "
                    + "tables).")
        }
        return Endpoint(
            base: "\(scheme)://\(host)\(db.port.map { ":\($0)" } ?? "")/v1", project: project, key: key,
            database: db.database ?? "")
    }

    // MARK: What the server says

    /// Returns "Appwrite 1.8.1" or the like, asked without the key.
    func version() async throws -> String? {
        let answer = try await Self.call(try Self.endpoint(connection), "GET", "/health/version", signed: false)
        return "Appwrite " + (answer["version"] as? String ?? "")
    }

    /// Returns the project's databases, by ID.
    func databases() async throws -> [String] {
        let answer = try await Self.call(
            try Self.endpoint(connection), "GET", "/tablesdb", queries: [["method": "limit", "values": [100]]])
        return (answer["databases"] as? [[String: Any]] ?? []).compactMap { $0["$id"] as? String }
    }

    func schema() async throws -> DatabaseSchema {
        let server = try await Self.withDatabase(try Self.endpoint(connection))
        var tables: [DatabaseSchema.Table] = []
        while true {
            let answer = try await Self.call(
                server, "GET", "/tablesdb/\(Self.path(server.database))/tables",
                queries: [["method": "limit", "values": [100]], ["method": "offset", "values": [tables.count]]])
            let page = answer["tables"] as? [[String: Any]] ?? []
            tables += page.map(Self.table)
            if page.isEmpty || tables.count >= answer["total"] as? Int ?? 0 { break }
        }
        return DatabaseSchema(tables: tables)
    }

    /// Turns one table into what Kelp shows: $id first (the key), then the table's columns, then when each row was
    /// made and changed.
    static func table(_ t: [String: Any]) -> DatabaseSchema.Table {
        let id = t["$id"] as? String ?? "", name = t["name"] as? String
        let columns = (t["columns"] as? [[String: Any]] ?? []).compactMap { connection -> DatabaseSchema.Column? in
            guard let key = connection["key"] as? String else { return nil }
            let type = (connection["type"] as? String ?? "string") + (connection["array"] as? Bool == true ? "[]" : "")
            return .init(name: key, type: type, nullable: connection["required"] as? Bool != true, primary: false)
        }
        let indexes = (t["indexes"] as? [[String: Any]] ?? []).map { index in
            let columns = (index["columns"] ?? index["attributes"]) as? [String] ?? []   // TablesDB calls them columns
            return "\(index["key"] as? String ?? "") (\(columns.joined(separator: ", ")))"
        }
        return .init(
            name: id,
            columns: [.init(name: "$id", type: "string", nullable: false, primary: true)] + columns + [
                .init(name: "$createdAt", type: "datetime", nullable: false, primary: false),
                .init(name: "$updatedAt", type: "datetime", nullable: false, primary: false)
            ], indexes: indexes, comment: name == id ? nil : name)
    }

    // MARK: Statements

    func read(_ sql: String, timeout: TimeInterval) async throws -> DatabaseRows {
        if sql == "SELECT 1" {   // the panel's "is it there?" check, which the key and the project answer
            _ = try await Self.call(
                try Self.endpoint(connection), "GET", "/tablesdb", queries: [["method": "limit", "values": [1]]])
            return DatabaseRows(columns: ["?column?"], rows: [["1"]], total: 1)
        }
        guard case .select(let select) = try AppwriteSQL.parse(sql) else { throw DatabaseFailure.change }
        let server = try await Self.withDatabase(try Self.endpoint(connection))
        let kinds = try await Self.kinds(server, select.table)
        var queries = select.condition.map { kinds.queries($0) } ?? []
        if select.count {
            let answer = try await Self.call(
                server, "GET", Self.rows(server, select.table), queries: queries + [["method": "limit", "values": [1]]])
            return DatabaseRows(columns: ["count"], rows: [[String(answer["total"] as? Int ?? 0)]], total: 1)
        }
        if let names = select.columns { queries.append(["method": "select", "values": names]) }
        for order in select.orders {
            queries.append(["method": order.ascending ? "orderAsc" : "orderDesc", "attribute": order.column])
        }
        queries.append(["method": "limit", "values": [min(select.limit ?? DatabaseEngines.keep, DatabaseEngines.keep)]])
        if let offset = select.offset { queries.append(["method": "offset", "values": [offset]]) }
        let answer = try await Self.call(server, "GET", Self.rows(server, select.table), queries: queries)
        let found = answer["rows"] as? [[String: Any]] ?? []
        let columns = select.columns ?? kinds.columns
        let total =
            select.limit == nil ? min(answer["total"] as? Int ?? found.count, DatabaseEngines.countLimit) : found.count
        return DatabaseRows(
            columns: columns, rows: found.map { row in columns.map { Self.text(row[$0]) } },
            total: max(total, found.count))
    }

    /// Doesn't run the change but counts what it would touch, because Appwrite can't run a change and take it back.
    func trial(_ sql: String) async throws -> DatabaseRows {
        let statement = try AppwriteSQL.parse(sql)
        let server = try await Self.withDatabase(try Self.endpoint(connection))
        switch statement {
        case .select: throw DatabaseFailure.failed("It doesn't change anything.")
        case .change: throw DatabaseFailure.failed("Appwrite can't try a change to its tables.")
        case .insert(let insert): return DatabaseRows(changed: insert.rows.count)
        case .update(let table, _, let condition), .delete(let table, let condition):
            let kinds = try await Self.kinds(server, table)
            return DatabaseRows(changed: try await Self.ids(server, table, condition, kinds).count)
        }
    }

    func write(_ sql: String, allowed: Int?) async throws -> DatabaseRows {
        if case .change(let change) = try AppwriteSQL.parse(sql) {
            try await Self.change(try await Self.withDatabase(try Self.endpoint(connection)), change)
            return DatabaseRows(changed: 0)
        }
        let changed = try await apply([sql])
        return DatabaseRows(changed: changed)
    }

    /// Runs all the statements in one Appwrite transaction, so they are committed together or rolled back.
    func apply(_ statements: [String]) async throws -> Int {
        let parsed = try statements.map(AppwriteSQL.parse)
        let server = try await Self.withDatabase(try Self.endpoint(connection))
        let started = try await Self.call(server, "POST", "/tablesdb/transactions", body: ["ttl": 300])
        guard let tx = started["$id"] as? String else {
            throw DatabaseFailure.failed("Appwrite didn't start a transaction.")
        }
        do {
            var changed = 0
            for statement in parsed { changed += try await Self.run(server, statement, tx) }
            _ = try await Self.call(server, "PATCH", "/tablesdb/transactions/\(Self.path(tx))", body: ["commit": true])
            return changed
        } catch {
            // Roll the transaction back. If that fails too, it lapses uncommitted at its ttl. The error reported is the
            // statement's.
            do {
                _ = try await Self.call(
                    server, "PATCH", "/tablesdb/transactions/\(Self.path(tx))", body: ["rollback": true])
            } catch {}
            throw error
        }
    }

    private static func run(_ endpoint: Endpoint, _ statement: AppwriteSQL.Statement, _ tx: String) async throws -> Int
    {
        switch statement {
        case .select: throw DatabaseFailure.failed("A SELECT changes nothing: run it as a read.")
        case .change: throw DatabaseFailure.failed("A change to Appwrite's tables runs on its own.")
        case .insert(let insert):
            let kinds = try await kinds(endpoint, insert.table)
            for row in insert.rows {
                var data: [String: Any] = [:], id = "unique()"
                for (column, value) in zip(insert.columns, row) {
                    if column == "$id", case .text(let given) = value {
                        id = given
                    } else {
                        data[column] = kinds.value(value, column)
                    }
                }
                _ = try await call(
                    endpoint, "POST", rows(endpoint, insert.table),
                    body: ["rowId": id, "data": data, "transactionId": tx])
            }
            return insert.rows.count
        case .update(let table, let set, let condition):
            let kinds = try await kinds(endpoint, table)
            var data: [String: Any] = [:]
            for each in set { data[each.column] = kinds.value(each.value, each.column) }
            let found = try await ids(endpoint, table, condition, kinds)
            for id in found {
                _ = try await call(
                    endpoint, "PATCH", rows(endpoint, table) + "/" + path(id), body: ["data": data, "transactionId": tx]
                )
            }
            return found.count
        case .delete(let table, let condition):
            let found = try await ids(endpoint, table, condition, try await kinds(endpoint, table))
            for id in found {
                _ = try await call(
                    endpoint, "DELETE", rows(endpoint, table) + "/" + path(id), body: ["transactionId": tx])
            }
            return found.count
        }
    }

    /// Returns the IDs of the rows a WHERE names. A plain "$id" = '…' (the tab's edits) is used as it is, and any
    /// other WHERE is asked of Appwrite (5 000 rows at most).
    private static func ids(_ endpoint: Endpoint, _ table: String, _ condition: AppwriteSQL.Condition, _ kinds: Kinds)
        async throws -> [String]
    {
        if case .test("equal", "$id", let values) = condition {
            return values.compactMap { if case .text(let id) = $0 { id } else { nil } }
        }
        let limit = 5000
        let answer = try await call(
            endpoint, "GET", rows(endpoint, table),
            queries: kinds.queries(condition) + [
                ["method": "select", "values": ["$id"]], ["method": "limit", "values": [limit]]
            ])
        guard answer["total"] as? Int ?? 0 <= limit else {
            throw DatabaseFailure.failed(
                "That's more than \(limit) rows: Kelp changes Appwrite's rows \(limit) at a time.")
        }
        return (answer["rows"] as? [[String: Any]] ?? []).compactMap { $0["$id"] as? String }
    }

    // MARK: Columns and values

    /// A table's columns in order, with each column's type, so values are sent as Appwrite wants them (2025, not
    /// '2025').
    struct Kinds {
        var columns: [String]
        var types: [String: (type: String, array: Bool)]

        func value(_ value: AppwriteSQL.Value, _ column: String) -> Any {
            let kind = types[column]
            switch value {
            case .null: return NSNull()
            case .bool(let flag): return flag
            case .text(let given), .number(let given): return Kinds.coerce(given, kind)
            }
        }

        static func coerce(_ text: String, _ kind: (type: String, array: Bool)?) -> Any {
            let structured = kind?.array == true || ["point", "line", "polygon", "relationship"].contains(kind?.type)
            if structured, text.first == "[" || text.first == "{" {
                do { return try JSONSerialization.jsonObject(with: Data(text.utf8)) } catch {}   // else it goes as text
            }
            switch kind?.type {
            case "integer": return Int(text) ?? text
            case "double": return Double(text) ?? text
            case "boolean":
                if ["true", "t", "1", "yes"].contains(text.lowercased()) { return true }
                if ["false", "f", "0", "no"].contains(text.lowercased()) { return false }
                return text
            default: return text
            }
        }

        /// Sends top-level ANDs as separate queries, because Appwrite ANDs separate queries together.
        func queries(_ condition: AppwriteSQL.Condition) -> [[String: Any]] {
            if case .all(let parts) = condition { return parts.map(query) }
            return [query(condition)]
        }

        func query(_ condition: AppwriteSQL.Condition) -> [String: Any] {
            switch condition {
            case .all(let parts): return ["method": "and", "values": parts.map(query)]
            case .any(let parts): return ["method": "or", "values": parts.map(query)]
            case .test(let method, let column, let values):
                var query: [String: Any] = ["method": method, "attribute": column]
                if !values.isEmpty { query["values"] = values.map { value($0, column) } }
                return query
            }
        }
    }

    private static func kinds(_ endpoint: Endpoint, _ table: String) async throws -> Kinds {
        let found = self.table(
            try await call(endpoint, "GET", "/tablesdb/\(path(endpoint.database))/tables/\(path(table))"))
        var types: [String: (type: String, array: Bool)] = ["$sequence": ("integer", false)]
        for connection in found.columns {
            let array = connection.type.hasSuffix("[]")
            types[connection.name] = (array ? String(connection.type.dropLast(2)) : connection.type, array)
        }
        return Kinds(columns: found.columns.map(\.name), types: types)
    }

    /// Returns a value as text: numbers as written, true/false, and a list or an object as JSON.
    static func text(_ value: Any?) -> String? {
        switch value {
        case nil, is NSNull: return nil
        case let text as String: return text
        case let number as NSNumber:
            return CFGetTypeID(number) == CFBooleanGetTypeID()
                ? (number.boolValue ? "true" : "false") : number.stringValue
        case let other?:
            guard JSONSerialization.isValidJSONObject(other) else { return "\(other)" }
            do {
                let data = try JSONSerialization.data(withJSONObject: other, options: [.withoutEscapingSlashes])
                return String(decoding: data, as: UTF8.self)
            } catch { return "\(other)" }
        }
    }

    // MARK: HTTP

    /// Fills in a database ID that was left out with the project's only database.
    static func withDatabase(_ endpoint: Endpoint) async throws -> Endpoint {
        guard endpoint.database.isEmpty else { return endpoint }
        let answer = try await call(endpoint, "GET", "/tablesdb", queries: [["method": "limit", "values": [2]]])
        let ids = (answer["databases"] as? [[String: Any]] ?? []).compactMap { $0["$id"] as? String }
        guard ids.count == 1 else {
            throw DatabaseFailure.failed(
                ids.isEmpty ? "The project has no database." : "Pick one of the project's databases: Edit… › Database.")
        }
        var one = endpoint
        one.database = ids[0]
        return one
    }

    private static func rows(_ endpoint: Endpoint, _ table: String) -> String {
        "/tablesdb/\(path(endpoint.database))/tables/\(path(table))/rows"
    }

    static func path(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~")))
            ?? text
    }

    static func call(
        _ endpoint: Endpoint, _ method: String, _ path: String, queries: [[String: Any]] = [],
        body: [String: Any]? = nil,
        signed: Bool = true
    ) async throws -> [String: Any] {
        var parts = URLComponents(string: endpoint.base + path)
        if !queries.isEmpty {
            parts?.queryItems = try queries.map { query in
                let data = try JSONSerialization.data(withJSONObject: query, options: [.withoutEscapingSlashes])
                return URLQueryItem(name: "queries[]", value: String(decoding: data, as: UTF8.self))
            }
            // PHP reads "+" in a query as a space
            let encoded = parts?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            parts?.percentEncodedQuery = encoded
        }
        guard let url = parts?.url else { throw DatabaseFailure.failed("Not an address: \(endpoint.base + path)") }
        var request = URLRequest(url: url, timeoutInterval: DatabaseEngines.readTimeout)
        request.httpMethod = method
        if signed {   // a wrong project fails even a call that needs no key
            request.setValue(endpoint.project, forHTTPHeaderField: "X-Appwrite-Project")
            request.setValue(endpoint.key, forHTTPHeaderField: "X-Appwrite-Key")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response): (Data, URLResponse)
        let host = URL(string: endpoint.base)?.host ?? endpoint.base
        do { (data, response) = try await DatabaseEngines.answer(request, from: host) } catch let error as URLError {
            throw failure(error, endpoint)
        }
        var object: [String: Any] = [:]
        if !data.isEmpty {   // a proxy's HTML page instead of JSON is reported by its status below
            do { object = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:] } catch {}
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status < 400 else {
            throw DatabaseFailure.failed(object["message"] as? String ?? "Appwrite answered \(status).")
        }
        return object
    }

    private static func failure(_ error: URLError, _ endpoint: Endpoint) -> DatabaseFailure {
        let host = URL(string: endpoint.base)?.host ?? endpoint.base
        switch error.code {
        case .cannotFindHost, .dnsLookupFailed:
            return .failed("Can't find \(host) on the network: is a VPN or SSH needed to reach it?")
        case .timedOut: return .failed("\(host) didn't answer in \(Int(DatabaseEngines.readTimeout)) s.")
        case .cannotConnectToHost: return .failed("Can't connect: Connection refused")
        default: return .failed(error.localizedDescription)
        }
    }
}
