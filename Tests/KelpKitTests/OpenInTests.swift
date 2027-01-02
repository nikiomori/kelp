import AppKit
import Core
import Foundation
import TestSupport
import Testing

@testable import AppTestKit
@_spi(Window) @testable import KelpKit

/// An app's folder with a name and a bundle id, standing in for the one macOS would open a file with.
private func standIn(_ name: String, _ bundle: String, in folder: URL) throws -> URL {
    let app = folder.appendingPathComponent(name + ".app"), contents = app.appendingPathComponent("Contents")
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": bundle], format: .xml, options: 0)
        .write(to: contents.appendingPathComponent("Info.plist"))
    return app
}

/// The app a double-click opens a file with, whatever this Mac has: a document's, but none that would start what is in
/// the file. An editor shows a script, so it may be a script's own app.
@MainActor @Test func aFilesOwnAppShowsItAndNeverRunsIt() throws {
    let folder = tmp()
    let pages = try standIn("Pages", "com.apple.iWork.Pages", in: folder)
    let safari = try standIn("Safari", "com.apple.Safari", in: folder)
    let text = try standIn("TextEdit", "com.apple.TextEdit", in: folder)
    let terminal = try standIn("Terminal", "com.apple.Terminal", in: folder)
    let code = try standIn("Visual Studio Code", "com.microsoft.VSCode", in: folder)
    let other = try standIn("Opener", "test.opener", in: folder)
    let rows: [(file: String, executable: Bool, app: URL?, own: String?)] = [
        ("report.docx", false, pages, "Pages"),
        ("report.docx", true, pages, "Pages"),   // every file on an exFAT disk is marked executable
        ("page.html", false, safari, "Safari"),   // read in the browser, as from Finder
        ("saved.webarchive", false, safari, nil),   // its scripts run as the site's
        ("disk.dmg", false, other, "Opener"),
        ("notes", false, text, "TextEdit"),
        ("tool", true, text, nil),
        ("tool.v2", true, text, nil),   // an ending that says nothing
        ("build.sh", false, other, nil),
        ("build.sh", true, terminal, nil),
        ("build.sh", true, code, "VS Code"),
        ("notes", false, terminal, nil),
        ("job.py", false, other, nil),
        ("Setup.PKG", false, other, nil),
        ("game.jar", false, other, nil),
        ("setup.exe", false, other, nil),
        ("run.bat", false, other, nil),
        ("place.url", false, safari, nil),
        ("place.webloc", false, safari, nil),
        ("a.nobodyknows", false, nil, nil)
    ]
    for row in rows {
        let file = folder.appendingPathComponent(row.file).path
        try Data("x".utf8).write(to: URL(fileURLWithPath: file))
        #expect(chmod(file, row.executable ? 0o755 : 0o644) == 0)
        let own = WorkspaceActions.ownApp(of: file, opens: { _ in row.app })
        #expect(own?.name == row.own, "\(row.file)")
        #expect(own?.app == (row.own == nil ? nil : row.app), "\(row.file)")
    }
    #expect(WorkspaceActions.ownApp(of: folder.path, opens: { _ in other }) == nil)   // a folder is the Finder's
}

/// Open In starts with the file's own app, marked, then a line and the editors, each once. A folder and a file no app
/// claims have the editors alone.
@MainActor @Test func openInStartsWithTheFilesOwnApp() throws {
    let folder = tmp()
    let file = folder.appendingPathComponent("report.docx").path
    try Data("x".utf8).write(to: URL(fileURLWithPath: file))
    let pages = try standIn("Pages", "com.apple.iWork.Pages", in: folder)
    let code = try standIn("Visual Studio Code", "com.microsoft.VSCode", in: folder)
    let editors = WorkspaceActions.installedEditors.map(\.name)
    func titles(_ path: String, _ app: URL?) -> [String] {
        let menu = NSMenu()
        WorkspaceActions.addOpenIn(to: menu, path: { path }, prefix: "", opens: { _ in app })
        return menu.items.map { item in
            item.isSeparatorItem ? "-" : item.title + (item.badge?.stringValue.map { " (\($0))" } ?? "")
        }
    }
    #expect(titles(file, pages) == ["Pages (default)", "-"] + editors)
    #expect(titles(file, code) == ["VS Code (default)", "-"] + editors.filter { $0 != "VS Code" })
    #expect(titles(file, nil) == editors)
    #expect(titles(folder.path, pages) == editors)

    // The apps are asked for as the list opens, not as the menu around it does.
    let menu = NSMenu()
    WorkspaceActions.addLocate(to: menu, path: file)
    let apps = try #require(menu.item(withTitle: "Open In")?.submenu)
    #expect(apps.items.isEmpty)
    apps.delegate?.menuNeedsUpdate?(apps)
    #expect(!apps.items.isEmpty)
}
