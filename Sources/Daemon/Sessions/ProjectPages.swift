import Core
import Foundation

/// The manager's pages about the projects, a file each in its folder, where it reads them too. The page of a project
/// that left Kelp stays, because the user's own words are on it.
struct ProjectPages {
    /// How long a page may get: it is read before every piece of work, so it says where to look and not all there is.
    static let most = (lines: 12, characters: 240)
    let folder: URL
    init(root: URL) { folder = Paths.overview(in: root).appendingPathComponent("projects") }

    private func file(_ repo: String) -> URL { folder.appendingPathComponent(repo + ".md") }

    private func notes(_ repo: Repo) throws -> ProjectNotes {
        let file = file(repo.id)
        guard FileManager.default.fileExists(atPath: file.path) else {
            var new = ProjectNotes("# \(ProjectNotes.line(repo.name))")
            for part in ProjectNotes.Part.allCases { new[part] = [] }
            return new
        }
        return ProjectNotes(try String(contentsOf: file, encoding: .utf8))
    }

    func page(_ repo: Repo) throws -> ProjectPage.Result {
        try Paths.ensure(folder)   // so its first change is seen by whoever watches the file
        let file = file(repo.id), notes = try notes(repo)
        let changed =
            notes.isEmpty
            ? nil : try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        return .init(path: file.path, text: notes.text, changed: changed)
    }

    /// One at a time (`SessionSetup.writingPages`), as each keeps what the one before wrote.
    func change(_ repo: Repo, _ edit: (inout ProjectNotes) throws -> Void) throws -> ProjectPage.Result {
        try Paths.ensure(folder)
        var notes = try notes(repo)
        try edit(&notes)
        try notes.text.write(to: file(repo.id), atomically: true, encoding: .utf8)
        return try page(repo)
    }

    /// What the user said about a project, for whoever works there.
    func told(_ repo: Repo) -> [String] {
        Log.session.attempt("reading what the user said about \(repo.name)") { try notes(repo)[.told] } ?? []
    }
}

extension ProjectPage: Handled {
    static let agents = AgentAccess.reads
    func handle(_ setup: SessionSetup) throws -> Result {
        guard let repo = try setup.store.repo(repoId) else { throw RPCError.noProject(repoId) }
        return try ProjectPages(root: setup.root).page(repo)
    }
}

/// The user's, and Agents Overview's agent's in a turn they began (`OverviewRules.begins`): what a report says can't
/// change how work is done from then on.
extension ProjectKnow: Handled {
    func handle(_ setup: SessionSetup) throws -> Result {
        guard let repo = try setup.store.repo(repoId) else { throw RPCError.noProject(repoId) }
        let most = ProjectPages.most
        for lines in [what.map { [$0] }, places, lands].compactMap(\.self) {
            guard lines.count <= most.lines, lines.allSatisfy({ $0.count <= most.characters }) else {
                throw RPCError.invalidParams(
                    "Keep the page short: a part has up to \(most.lines) lines of \(most.characters) characters.")
            }
        }
        return try setup.writingPages.withLockUnchecked {
            try ProjectPages(root: setup.root).change(repo) { notes in
                if let what { notes[.what] = [ProjectNotes.line(what)] }
                if let places { notes[.places] = places.map(ProjectNotes.place) }
                if let lands { notes[.lands] = lands.map(ProjectNotes.entry) }
                if let told, !told.allSatisfy(\.isWhitespace) { notes[.told] += [ProjectNotes.entry(told)] }
            }
        }
    }
}
