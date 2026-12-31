import AgentData
import Core
import Foundation
import GRDB
import os

/// What was said in every chat on this Mac, so that ⌘P finds it at each letter (`chat.find`). The words are a second
/// copy, in a file beside Kelp's database that only the user can read. It is made from the agents' own files, again
/// whenever it is gone, and is looked after only while someone searches: a chat its agent deleted goes from it then.
/// Each file is read once and then on from there (`ChatWords`), as a chat at work may have hundreds of megabytes.
final class ChatIndex: Sendable {
    struct Found: Equatable {
        var agent: String, id: String, folder: String, title: String, file: String
        var line = "", isUsers = false, at = Date.distantPast
    }

    private let file: URL
    private let opened = OSAllocatedUnfairLock<DatabasePool?>(initialState: nil)
    private let reading = OSAllocatedUnfairLock<(now: DispatchGroup?, last: Date)>(initialState: (nil, .distantPast))
    /// Below the app's own work: the first time it reads every chat there is.
    private let queue = DispatchQueue(label: "kelp.chat-index", qos: .utility)

    /// The words come in pieces of three letters, so parts of words are found, and Chinese and Japanese.
    static let shortest = 3
    /// A change in how the words are kept makes it anew, under the next number.
    private static let name = "chats-1.db"

    init(root: URL) { file = root.appendingPathComponent(Self.name) }

    private func database() throws -> DatabasePool {
        try opened.withLock { opened in
            if let opened { return opened }
            let fm = FileManager.default
            if !fm.fileExists(atPath: file.path) {
                fm.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            let pool = try DatabasePool(path: file.path)
            try pool.write {
                try $0.execute(
                    sql: """
                        CREATE TABLE IF NOT EXISTS chats (number INTEGER PRIMARY KEY, file TEXT UNIQUE NOT NULL,
                         stamp TEXT NOT NULL, agent TEXT NOT NULL, id TEXT NOT NULL, folder TEXT NOT NULL,
                         title TEXT NOT NULL, readTo INTEGER, mark BLOB);
                        CREATE TABLE IF NOT EXISTS runs (first INTEGER PRIMARY KEY, last INTEGER NOT NULL,
                         chat INTEGER NOT NULL);
                        CREATE INDEX IF NOT EXISTS runsOfChat ON runs (chat);
                        CREATE VIRTUAL TABLE IF NOT EXISTS said USING fts5(words, chat UNINDEXED, isUsers UNINDEXED,
                         at UNINDEXED, tokenize = 'trigram');
                        """)
            }
            opened = pool
            return pool
        }
    }

    /// Reads the chats that changed since, those of the last few seconds aside. Returns whether all are read `within`
    /// some seconds, or once they are.
    func catchUp(
        every pause: TimeInterval = 5, within wait: TimeInterval?, _ places: @escaping @Sendable () -> [ChatPlace]
    ) async -> Bool {
        let group: DispatchGroup? = reading.withLock { reading in
            guard reading.now == nil, reading.last.timeIntervalSinceNow < -pause else { return reading.now }
            let group = DispatchGroup()
            reading.now = group
            queue.async(group: group) { [self] in
                Log.session.attempt("reading the chats for ⌘P") { try read(places()) }
                self.reading.withLock { $0 = (nil, Date()) }
            }
            return group
        }
        guard let group else { return true }
        let isAnswered = OSAllocatedUnfairLock(initialState: false)
        return await withCheckedContinuation { waiting in
            @Sendable func answer(_ isRead: Bool) {
                if !isAnswered.withLock({ was in
                    defer { was = true }
                    return was
                }) {
                    waiting.resume(returning: isRead)
                }
            }
            group.notify(queue: .global()) { answer(true) }
            if let wait { DispatchQueue.global().asyncAfter(deadline: .now() + wait) { answer(false) } }
        }
    }

    /// The newest first, so what is most likely looked for is found while the rest is read.
    private func read(_ places: [ChatPlace]) throws {
        let database = try database()
        let known = try database.read { db in
            try Row.fetchAll(db, sql: "SELECT file, stamp FROM chats").reduce(into: [String: String]()) {
                $0[$1["file"]] = $1["stamp"]
            }
        }
        let here = Set(places.map(\.file.absoluteString))
        for gone in known.keys where !here.contains(gone) { try database.write { try Self.forget(gone, $0) } }
        for place in places.sorted(by: { $0.at > $1.at }) where known[place.file.absoluteString] != place.stamp {
            // In a pool of its own: what reading leaves would otherwise stay until all are read.
            // One that can't be read doesn't keep the others from it.
            autoreleasepool { Log.session.attempt("reading a chat for ⌘P") { try read(place, database) } }
        }
    }

    private func read(_ place: ChatPlace, _ database: DatabasePool) throws {
        let file = place.file.absoluteString
        // One that nobody had is noted too, without words, so it isn't looked into each time.
        guard let facts = place.facts() else {
            return try database.write {
                try Self.forget(file, $0)
                try Self.note(place, nil, $0)
                try Self.stamp(place, $0)
            }
        }
        let before = try database.read {
            try Row.fetchOne($0, sql: "SELECT readTo, mark FROM chats WHERE file = ?", arguments: [file])
        }
        let known = before.flatMap { row in
            (row["readTo"] as Int?).map { ChatWords.Place(end: $0, mark: row["mark"] ?? Data()) }
        }
        let isPlain = try ChatWords.read(place.file, after: known) { said, end, isNew in
            try database.write {
                if isNew { try Self.forget(file, $0) }
                try Self.keep(said, in: Self.note(place, facts, $0), place, $0)
                try $0.execute(
                    sql: "UPDATE chats SET readTo = ?, mark = ? WHERE file = ?", arguments: [end.end, end.mark, file])
            }
        }
        // As far back as a chat is read for its own find: 64 MB of it, each time it changed.
        let whole = isPlain ? nil : ChatReadings().chat(in: place.file, limit: 4 << 20)
        try database.write {
            if let whole {
                try Self.forget(file, $0)
                let said = whole.turns.filter { $0.role != .did && !$0.text.isEmpty }
                try Self.keep(said, in: Self.note(place, facts, $0), place, $0)
            }
            try Self.stamp(place, $0)
        }
    }

    private static func forget(_ file: String, _ db: Database) throws {
        guard let number = try Int64.fetchOne(db, sql: "SELECT number FROM chats WHERE file = ?", arguments: [file])
        else { return }
        for run in try Row.fetchAll(db, sql: "SELECT first, last FROM runs WHERE chat = ?", arguments: [number]) {
            let (first, last): (Int64, Int64) = (run["first"], run["last"])
            try db.execute(sql: "DELETE FROM said WHERE rowid BETWEEN ? AND ?", arguments: [first, last])
        }
        try db.execute(sql: "DELETE FROM runs WHERE chat = ?", arguments: [number])
        try db.execute(sql: "DELETE FROM chats WHERE number = ?", arguments: [number])
    }

    /// The chat's number in the index. It has no `stamp` before it is read to its end.
    @discardableResult
    private static func note(_ place: ChatPlace, _ facts: ChatPlace.Facts?, _ db: Database) throws -> Int64 {
        try db.execute(
            sql: """
                INSERT INTO chats (file, stamp, agent, id, folder, title) VALUES (?, '', ?, ?, ?, ?)
                 ON CONFLICT (file) DO UPDATE SET folder = excluded.folder,
                 title = CASE excluded.title WHEN '' THEN title ELSE excluded.title END
                """,
            arguments: [
                place.file.absoluteString, place.agent, place.id, facts?.folder ?? "", firstLine(facts?.title ?? "")
            ])
        let number = try Int64.fetchOne(
            db, sql: "SELECT number FROM chats WHERE file = ?", arguments: [place.file.absoluteString])
        return number ?? 0
    }

    private static func stamp(_ place: ChatPlace, _ db: Database) throws {
        try db.execute(
            sql: "UPDATE chats SET stamp = ? WHERE file = ?", arguments: [place.stamp, place.file.absoluteString])
    }

    private static func keep(
        _ said: [SessionConversation.Turn], in number: Int64, _ place: ChatPlace, _ db: Database
    ) throws {
        guard !said.isEmpty else { return }
        let first = try Int64.fetchOne(db, sql: "SELECT coalesce(max(last), 0) + 1 FROM runs") ?? 1
        try db.execute(
            sql: "INSERT INTO runs (first, last, chat) VALUES (?, ?, ?)",
            arguments: [first, first + Int64(said.count) - 1, number])
        for (at, turn) in said.enumerated() {
            let isUsers = turn.role == .user
            try db.execute(
                sql: "INSERT INTO said (rowid, words, chat, isUsers, at) VALUES (?, ?, ?, ?, ?)",
                arguments: [
                    first + Int64(at), plain(isUsers ? TaskBrief.shown(turn.text) : turn.text), number, isUsers,
                    (turn.at ?? place.at).timeIntervalSince1970
                ])
        }
        let title = said.first { $0.role == .user }.map { firstLine($0.text) } ?? ""
        try db.execute(sql: "UPDATE chats SET title = ? WHERE number = ? AND title = ''", arguments: [title, number])
    }

    private static func firstLine(_ text: String) -> String {
        String(text.split(whereSeparator: \.isNewline).first?.prefix(120) ?? "")
    }

    /// An answer without the marks that the chat doesn't show either.
    private static func plain(_ text: String) -> String {
        text.replacing(/\*\*|`+/, with: "").replacing(/(?m)^#{1,6}\s/, with: "")
    }

    /// The chats with `query`, each by its newest words with it. The words said last come first.
    func find(_ query: String, limit: Int = 8) throws -> [Found] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.unicodeScalars.count >= Self.shortest else { return [] }
        let phrase = "\"" + query.replacing("\"", with: "\"\"") + "\""
        let sql = """
            SELECT chats.*, said.words, said.isUsers, said.at FROM
             (SELECT max(rowid) AS row FROM said WHERE said MATCH ? GROUP BY chat) AS newest
             JOIN said ON said.rowid = newest.row JOIN chats ON chats.number = said.chat
             ORDER BY said.at DESC LIMIT ?
            """
        return try database().read { db in
            try Row.fetchAll(db, sql: sql, arguments: [phrase, limit]).map { row in
                var found = Self.found(row)
                found.line = Self.line(with: query, in: row["words"])
                (found.isUsers, found.at) = (row["isUsers"], Date(timeIntervalSince1970: row["at"]))
                return found
            }
        }
    }

    func chat(_ agent: String, _ id: String) throws -> Found? {
        try database().read {
            try Row.fetchOne($0, sql: "SELECT * FROM chats WHERE agent = ? AND id = ?", arguments: [agent, id])
                .map(Self.found)
        }
    }

    private static func found(_ row: Row) -> Found {
        Found(agent: row["agent"], id: row["id"], folder: row["folder"], title: row["title"], file: row["file"])
    }

    /// The last line of `text` with `query`, from a few words before it when it is far in: at most 200 letters.
    static func line(with query: String, in text: String) -> String {
        let lines = text.split(whereSeparator: \.isNewline)
        let found = lines.last { $0.range(of: query, options: .caseInsensitive) != nil }
        // A match over two lines.
        let line = (found.map(String.init) ?? lines.joined(separator: " ")).trimmingCharacters(in: .whitespaces)
        guard let match = line.range(of: query, options: .caseInsensitive),
            line.distance(from: line.startIndex, to: match.lowerBound) > 40
        else { return String(line.prefix(200)) }
        let near = line[line.index(match.lowerBound, offsetBy: -30)..<match.lowerBound]
        let start = near.firstIndex(of: " ").map(line.index(after:)) ?? near.startIndex
        return "…" + line[start...].prefix(200)
    }
}
