// What can be done with an archive on its tab: open a file of it, look at one with Space, and unpack all of it.
import AppKit
import Core
import DesignKit
import KelpKit
import WorkbenchKit

extension ArchiveView {
    /// What the daemon is asked to do, with the password known so far and an id to cancel it by. nil is its answer
    /// when the archive is locked.
    private typealias Job = @MainActor (_ password: String?, _ id: String) async throws -> String?
    private enum Answer { case made(String), locked, stopped }

    // MARK: one file

    /// Opens a file of the archive in a tab, to read.
    func open(_ node: FileNode) {
        opening?.cancel()
        opening = Task { [weak self] in
            guard let copy = await self?.copy(of: node), !Task.isCancelled else { return nil }
            self?.app.workbench.open(TabURI.file(copy))
            return copy
        }
    }

    /// Space: Quick Look of the chosen file, once it is out of the archive, or closes the panel.
    func look() {
        if isLooking { return quickLook.toggle() }
        guard let node = chosen, node.children == nil else { return NSSound.beep() }
        opening?.cancel()
        opening = Task { [weak self] in
            guard let copy = await self?.copy(of: node), !Task.isCancelled else { return nil }
            self?.quickLook.toggle()
            return copy
        }
    }

    /// Takes a file out of the archive and returns where its copy is. nil when it can't be, which a banner explains,
    /// and when the user cancelled.
    private func copy(of node: FileNode) async -> String? {
        guard let (member, bytes) = tree.source(of: node.path) else {
            Banner.show(
                String(localized: "\(node.name) is a link to something that isn’t in this archive."), style: .error)
            return nil
        }
        guard bytes <= Unopenable.openLimit else {
            Banner.show(FileTab.reason(.tooBig(bytes)), style: .error)
            return nil
        }
        return await unlocked(String(localized: "Opening \(node.name)…")) { [app, path] password, id in
            try await app.get(FilesArchiveOpen(path: path, member: member, password: password, id: id))
        }
    }

    /// The chosen file for Quick Look; nil in it stands for one still on its way out of the archive.
    var looked: [URL?] {
        guard let node = chosen, node.children == nil else { return [] }
        return [looks.copy(of: node.path)]
    }

    /// The copy of a file passed by with ↓ in Quick Look. It asks for no password and says nothing when it fails, as
    /// the panel is in front then.
    func copyToLook(at rel: String) async -> String? {
        guard let (member, bytes) = tree.source(of: rel), bytes <= Unopenable.openLimit else { return nil }
        let call = FilesArchiveOpen(path: path, member: member, password: password, id: UUID().uuidString)
        return await app.quiet(call) ?? nil
    }

    // MARK: all of it

    /// Unpacks the archive into a folder beside it and shows the folder. It goes on when the tab is closed meanwhile.
    func unpack() {
        guard unpacking == nil else { return }
        unpacking = Task {
            let made = await unlocked(String(localized: "Unpacking \(name)…")) { [app, path, tree] password, id in
                try await app.get(FilesArchiveUnpack(path: path, bytes: tree.bytes, password: password, id: id))
            }
            unpacking = nil
            if let made { reveal(made) }
            return made
        }
    }

    /// Shows the new folder in the Files panel, or in the Finder when it isn't in the project on screen.
    private func reveal(_ folder: String) {
        let here = app.workbench.workspaceId
        let found = FileHome.project(of: folder, in: app.worktrees, preferring: [here].compactMap(\.self))
        guard let found, found.worktree.id == here else {
            return NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder)])
        }
        // The panel lists the folder a moment after it is there, so it reads the files first.
        FilesPanel.shown(app) { panel in panel.reloadTree { panel.reveal(folder) } }
    }

    // MARK: the password

    /// Does `job`, and asks for the password when the archive turns out to be locked, again after a wrong one.
    private func unlocked(_ doing: String, _ job: @escaping Job) async -> String? {
        while true {
            let tried = password
            switch await run(doing, job) {
            case .made(let path): return path
            case .stopped: return nil
            case .locked:
                guard !Task.isCancelled else { return nil }
                // Another click may have been given the password meanwhile.
                guard password == tried else { continue }
                password = nil
                guard let typed = await askPassword(tried != nil) else { return nil }
                password = typed.isEmpty ? nil : typed
            }
        }
    }

    /// Runs `job` once. One that takes more than a second shows a banner with Cancel while it goes; a failure says why.
    private func run(_ doing: String, _ job: @escaping Job) async -> Answer {
        let id = UUID().uuidString, password = password, app = app
        var cancelled = false
        let work = Task { try await job(password, id) }
        let notice = whileSlow {
            Banner.show(
                doing,
                action: (
                    String(localized: "Cancel"),
                    {
                        cancelled = true
                        Task { await app.quiet(FilesArchiveCancel(id: id)) }
                    }
                ), stays: true, until: { _ = await work.result })
        }
        let result = await work.result
        notice.cancel()
        switch result {
        case .success(let made?): return .made(made)   // Cancel may come too late to stop it
        case .success(nil): return cancelled ? .stopped : .locked
        case .failure(let error):
            guard !cancelled else { return .stopped }
            Banner.show(Unopenable(error).map { FileTab.reason($0) } ?? AppModel.message(error), style: .error)
            return .stopped
        }
    }

    /// Asks in a sheet. What is typed goes to the archive alone.
    static func ask(for name: String, again: Bool) async -> String? {
        await askSecret(
            String(localized: "“\(name)” needs a password"),
            detail: again
                ? String(localized: "That password didn’t open it. Try another one.")
                : String(localized: "Kelp forgets it when you close the tab."),
            action: String(localized: "Unlock"), placeholder: String(localized: "Password"))
    }
}
