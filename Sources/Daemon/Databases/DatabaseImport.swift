import Core
import CoreDatabases
import Foundation

/// Import Connections copies the connections that the apps on this Mac keep (`ImportReaders`) into All my projects.
/// Passwords come only when the user asked for them, and Kelp asks macOS for each keychain item. After one "Don't
/// Allow", the remaining databases come without their passwords.
extension Databases {
    func importSources(home: URL = URL(fileURLWithPath: NSHomeDirectory())) -> [ImportSource] {
        let found = ImportReaders.apps.compactMap { app -> ImportSource? in
            let entries = ImportReaders.read(app.id, home: home, file: nil)
            guard !entries.isEmpty else { return nil }
            let engines = DatabaseInfo.Engine.allCases.filter { engine in
                entries.contains { $0.imported.database.engine == engine }
            }
            return ImportSource(
                id: app.id, name: app.name, count: entries.count, engines: engines, passwords: app.passwords)
        }
        return found
            + ImportReaders.files.map {
                ImportSource(id: $0.id, name: $0.name, count: 0, engines: [], passwords: $0.passwords)
            }
    }

    func importRead(_ read: DatabaseImportRead, home: URL = URL(fileURLWithPath: NSHomeDirectory())) throws
        -> [ImportedDatabase]
    {
        // An entry is known when Kelp has the database with its password (or knows where to read the password). A
        // library database kept without a password is offered again, so the import can mend it.
        let mine = try library().filter(hasPassword) + connections(read.worktreeId).map(\.database)
        return ImportReaders.read(read.source, home: home, file: read.file).map { entry in
            var item = entry.imported
            item.known = mine.contains { Self.sameAddress($0, item.database) }
            return item
        }
    }

    func importNow(_ databaseImport: DatabaseImport, home: URL = URL(fileURLWithPath: NSHomeDirectory())) throws
        -> ImportOutcome
    {
        let wanted = Set(databaseImport.ids)
        let had = try library()
        var taken = Set(had.map(\.name)), mended: Set<String> = [], denied = false
        var outcome = ImportOutcome(imported: [], withPasswords: 0, later: 0, denied: false, skipped: [])
        for entry in ImportReaders.read(databaseImport.source, home: home, file: databaseImport.file)
        where wanted.contains(entry.imported.id) {
            var db = entry.imported.database
            var password: String?
            if databaseImport.passwords, !denied, let secret = entry.secret {
                do {
                    let got = try secret()
                    password = got.password
                    db.user = db.user ?? got.user
                } catch is Keychain.Denied {
                    denied = true
                } catch {
                    Log.store.info("db import: \(db.name)'s password: \(error)")
                }
            }
            // A password not taken now from another app's keychain is read when the database is first opened, and
            // macOS asks the user then.
            if password == nil, let item = entry.keychain { db.passwordIn = item }
            // A database imported before (an older Kelp kept it without its password) is mended in place, under its
            // old name. Each is mended once: two connections at one address, whose users aren't known, are two.
            let left = had.filter { !mended.contains($0.name) && Self.sameAddress($0, db) }
            if let old = left.first(where: { $0.user == db.user }) ?? left.first {
                mended.insert(old.name)
                db.name = old.name
                db.access = old.access
                db.environment = old.environment
                db.production = old.production
                taken.remove(old.name)
            } else {
                db.access = DatabaseInfo.Access(rawValue: settings[SettingKeys.databaseAccess]) ?? .ask
            }
            let base = db.name.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespaces)
            var name = base.isEmpty ? "imported" : base, n = 2
            while taken.contains(name) {
                name = "\(base)-\(n)"
                n += 1
            }
            db.name = name
            do {
                // A nil password leaves the password already in the keychain as it is.
                outcome.imported.append(try saveInLibrary(databaseImport.worktreeId, db, password: password))
                taken.insert(name)
                if password != nil { outcome.withPasswords += 1 } else if db.passwordIn != nil { outcome.later += 1 }
                if databaseImport.useHere {
                    _ = try use(
                        databaseImport.worktreeId, name,
                        access: db.production || db.isRemote ? .read : nil)
                }
            } catch let error as RPCError {
                outcome.skipped.append("\(entry.imported.database.name): \(error.message)")
            }
        }
        outcome.denied = denied
        return outcome
    }

    /// Whether the database's password is in Kelp's keychain, or Kelp knows which app to read it from (a file database
    /// needs none).
    func hasPassword(_ db: DatabaseInfo) -> Bool {
        db.engine.isFile || db.passwordIn != nil || Keychain.get(Self.libraryAccount(db.name)) != nil
    }

    /// Whether two entries name the same server and database, or the same file.
    static func sameAddress(_ databaseInfo: DatabaseInfo, _ b: DatabaseInfo) -> Bool {
        // DBeaver keeps the user with the password, so an entry without a user matches any user
        databaseInfo.place == b.place
            && (databaseInfo.engine.isFile || databaseInfo.user == nil || b.user == nil || databaseInfo.user == b.user)
    }
}

extension DatabaseImportSources: AsyncHandled {
    func handle(_ dbs: Databases) async throws -> [ImportSource] { try await dbs.offloads.run { dbs.importSources() } }
}

extension DatabaseImportRead: AsyncHandled {
    func handle(_ dbs: Databases) async throws -> [ImportedDatabase] {
        try await dbs.offloads.run { try dbs.importRead(self) }
    }
}

extension DatabaseImport: AsyncHandled {
    func handle(_ dbs: Databases) async throws -> ImportOutcome {
        try await dbs.offloads.run { try dbs.importNow(self) }
    }
}

extension Methods {
    static let databaseImportMethods: [any Answered.Type] = [
        DatabaseImportSources.self, DatabaseImportRead.self, DatabaseImport.self
    ]
}
