// The notes written beside pages: Markdown files in Kelp's home, edited in Kelp's own editor and read by agents.
import Core
import Foundation
import os

enum PlaceNotes {
    struct Note: Hashable { let name: String, path: String }

    /// Makes a note about a page, with its name and address at the top. A taken name gets a number.
    static func make(about title: String, _ address: String, in folder: URL = Paths.notes) throws -> String {
        try Paths.ensure(folder)
        let words = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let plain = String(words.map { "/:\\".contains($0) ? "-" : $0 }.prefix(60)).trimmingCharacters(in: [" ", "."])
        let name = plain.isEmpty ? String(localized: "Note (page)", defaultValue: "Note") : plain
        let text = "# " + (words.isEmpty ? name : words) + "\n\n" + (address.isEmpty ? "" : "<\(address)>\n\n")
        for number in 1... {
            let file = folder.appendingPathComponent(number == 1 ? name + ".md" : "\(name) \(number).md")
            do {
                try Data(text.utf8).write(to: file, options: .withoutOverwriting)
                return file.path
            } catch CocoaError.fileWriteFileExists { continue }
        }
        return ""   // never: some number is free
    }

    /// Those written in last, newest first.
    static func recent(_ most: Int = 3, in folder: URL = Paths.notes) -> [Note] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        let files =
            Logger.kelp("browser").attempt("listing the notes") {
                try FileManager.default.contentsOfDirectory(
                    at: folder, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles)
            } ?? []
        func date(_ file: URL) -> Date {
            Logger.kelp("browser").attempt("reading a note's date") {
                try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            }.flatMap { $0 } ?? .distantPast
        }
        return files.filter { $0.pathExtension == "md" }.map { ($0, date($0)) }.sorted { $0.1 > $1.1 }.prefix(most)
            .map { Note(name: $0.0.deletingPathExtension().lastPathComponent, path: $0.0.path) }
    }
}
