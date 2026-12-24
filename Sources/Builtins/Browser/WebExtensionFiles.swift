// Where extensions come from: the Safari extensions of the Mac's apps, and files the user picks, which Kelp copies.
import AppKit
import Core
import KelpKit
import os

enum WebExtensionFiles {
    static var folder: URL { Paths.root.appendingPathComponent("browser-extensions", isDirectory: true) }

    /// The Safari extensions the apps in the Applications folders come with, by name.
    static func installed() async -> [(name: String, url: URL)] {
        await Task.detached {
            let home = FileManager.default.homeDirectoryForCurrentUser
            return installed(in: [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")])
        }.value
    }
    static func installed(in folders: [URL]) -> [(name: String, url: URL)] {
        return folders.flatMap(list).filter { $0.pathExtension == "app" }.flatMap { app in
            list(app.appendingPathComponent("Contents/PlugIns")).filter { isSafariExtension($0) }
                .map { (app.deletingPathExtension().lastPathComponent, $0) }
        }.sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
    }
    /// What is in a folder; one that isn't there has nothing.
    private static func list(_ folder: URL) -> [URL] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return Logger.kelp("browser").attempt("looking for extensions") {
            try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        } ?? []
    }
    private static func isSafariExtension(_ url: URL) -> Bool {
        guard url.pathExtension == "appex",
            let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
            let point = info["NSExtension"] as? [String: Any]
        else { return false }
        return point["NSExtensionPointIdentifier"] as? String == "com.apple.Safari.web-extension"
    }

    /// Copies an extension's folder or package (.zip, Firefox's .xpi, Chrome's .crx) into Kelp's, and gives the folder
    /// with its manifest.
    static func keep(_ url: URL, as id: String, _ app: AppModel) async throws -> URL {
        let to = folder.appendingPathComponent(id, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
                try FileManager.default.copyItem(at: url, to: to)
            } else {
                let zip = folder.appendingPathComponent(id + ".zip")
                defer { remove(id + ".zip") }
                try unwrapped(Data(contentsOf: url)).write(to: zip)
                let out = await Shell.exec(app, ["/usr/bin/ditto", "-x", "-k", zip.path, to.path])
                guard out.code == 0 else { throw CocoaError(.fileReadCorruptFile) }
            }
            try refuseLinks(in: to)
            guard let root = root(to) else {
                throw CocoaError(
                    .fileReadCorruptFile,
                    userInfo: [
                        NSLocalizedDescriptionKey: String(
                            localized: "It has no manifest.json, so it isn’t a browser extension.")
                    ])
            }
            try ExtensionShim.add(to: root)
            return root
        } catch {
            remove(id)
            throw error
        }
    }

    /// A link in a package could name any file of the user's, which the extension would then read, or Kelp write.
    static func refuseLinks(in folder: URL) throws {
        let inside = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey])
        for case let file as URL in sequence(first: folder, next: { _ in inside?.nextObject() as? URL }) {
            guard try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
                throw CocoaError(
                    .fileReadCorruptFile,
                    userInfo: [
                        NSLocalizedDescriptionKey: String(
                            localized: "It has links to files outside it, which an extension has no use for.")
                    ])
            }
        }
    }

    /// The zip in a package: a .crx has a signature before it.
    static func unwrapped(_ data: Data) throws -> Data {
        guard data.prefix(4) == Data("Cr24".utf8) else { return data }
        guard let start = data.range(of: Data([0x50, 0x4B, 0x03, 0x04]))?.lowerBound else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return data.subdata(in: start..<data.endIndex)
    }

    /// The folder with the manifest: the one given, or the only one in it that has it.
    static func root(_ folder: URL) -> URL? {
        func has(_ url: URL) -> Bool {
            FileManager.default.fileExists(atPath: url.appendingPathComponent("manifest.json").path)
        }
        if has(folder) { return folder }
        return list(folder).first(where: has)
    }

    /// Puts the copy `new`, whose manifest is in `root`, in the place of `id`. Gives the manifest's folder there.
    static func replace(_ id: String, with new: String, _ root: URL) throws -> URL {
        let to = folder.appendingPathComponent(id), from = folder.appendingPathComponent(new)
        _ = try FileManager.default.replaceItemAt(to, withItemAt: from)
        return URL(fileURLWithPath: to.path + root.path.dropFirst(from.path.count))
    }

    static func remove(_ id: String) {
        let here = folder.appendingPathComponent(id)
        guard !id.isEmpty, FileManager.default.fileExists(atPath: here.path) else { return }
        Logger.kelp("browser").attempt("removing an extension") { try FileManager.default.removeItem(at: here) }
    }
}
