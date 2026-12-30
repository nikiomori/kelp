import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// What an answer's words are marked with: the files they name, and what find looks for.
enum ChatWords {
    /// The most words of an answer looked up as files.
    static let most = 200
    private static let edges = CharacterSet(charactersIn: "()[]{}<>,;\"'“”‘’«»`*|=")

    /// The words of `text` that may be a file's path, each with where it stands. A piece of inline code is one word.
    static func paths(_ text: AttributedString) -> [(range: Range<AttributedString.Index>, word: String)] {
        text.runs.filter { $0.link == nil }.flatMap { run -> [(range: Range<AttributedString.Index>, word: String)] in
            let words = String(text[run.range].characters)
            let code = run.inlinePresentationIntent?.contains(.code) == true
            let parts =
                code
                ? [words[...]]
                : words.split { $0.isWhitespace || $0.unicodeScalars.allSatisfy(edges.contains) }
            return parts.compactMap { part -> (range: Range<AttributedString.Index>, word: String)? in
                var part = part
                while let last = part.last, ".:!?".contains(last) { part.removeLast() }
                guard (3...300).contains(part.count), part.contains("/") || part.contains("."), !part.contains("://"),
                    !part.contains(where: \.isNewline)
                else { return nil }
                let start = text.characters.index(
                    run.range.lowerBound, offsetBy: words.distance(from: words.startIndex, to: part.startIndex))
                return (start..<text.characters.index(start, offsetBy: part.count), String(part))
            }
        }
    }

    /// The files `words` name, as links that open them at their line. It stats files, so it runs off the main thread.
    nonisolated static func files(_ words: Set<String>, cwd: String, elsewhere: [String]) -> [String: URL] {
        Dictionary(
            uniqueKeysWithValues: words.compactMap { word in
                guard let found = TerminalPaths.resolve(word, cwd: cwd, elsewhere: elsewhere),
                    var link = URLComponents(url: URL(fileURLWithPath: found.path), resolvingAgainstBaseURL: false)
                else { return nil }
                link.fragment = "L" + (found.line.map(String.init) ?? "")
                return link.url.map { (word, $0) }
            })
    }

    /// `word` with the path of the one file that has its name: "Queue.swift:3" as "Sources/Queue.swift:3".
    nonisolated static func path(_ word: String, in byName: [String: String]) -> String? {
        let (name, line) = TerminalPaths.split(word)
        return byName[name].map { $0 + (line.map { ":\($0)" } ?? "") }
    }

    static func linked(_ text: AttributedString, _ files: [String: URL]) -> AttributedString {
        guard !files.isEmpty else { return text }
        var text = text
        for (range, word) in paths(text) { if let file = files[word] { text[range].link = file } }
        return text
    }

    /// The user's words, with each link to a chat (`ChatLink`) as the chat's name.
    static func typed(_ text: String) -> AttributedString {
        var out = AttributedString(), from = text.startIndex
        for match in text.matches(of: /\[([^\[\]\n]+)\]\((kelp:\/\/session\/[A-Za-z0-9-]+)\)/) {
            var name = AttributedString(match.1)
            name.link = URL(string: String(match.2))
            out += AttributedString(text[from..<match.range.lowerBound]) + name
            from = match.range.upperBound
        }
        return out + AttributedString(text[from...])
    }

    /// Whether `text` starts in Hebrew, Arabic or another script read from the right.
    static func isRightToLeft(_ text: String) -> Bool {
        guard let first = text.unicodeScalars.first(where: \.properties.isAlphabetic) else { return false }
        return switch first.value {
        case 0x590...0x8FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF: true
        default: false
        }
    }

    /// Marks every match of `needle`, as a diff's find does.
    static func marked(_ text: AttributedString, _ needle: String) -> AttributedString {
        guard !needle.isEmpty else { return text }
        var text = text, from = text.startIndex
        while let match = text[from...].range(of: needle, options: .caseInsensitive) {
            text[match].backgroundColor = Color(nsColor: .findHighlightColor)
            text[match].foregroundColor = .black
            from = match.upperBound
        }
        return text
    }
}

extension ChatModel {
    /// The files the words of an answer name. Its name alone is enough for one whose name no other in the project has.
    /// Limit: none on a host, where each would be a question over the network.
    func files(_ blocks: [ChatMarkdown.Block]) async -> [String: URL] {
        guard let cwd = session?.currentDir, TerminalPaths.host(cwd) == nil else { return [:] }
        let elsewhere = app.repos.map(\.path)
        let (found, names) = await Task.detached {
            let words = blocks.flatMap(\.pictures) + blocks.flatMap(\.texts).flatMap(ChatWords.paths).map(\.word)
            let all = Set(words.prefix(ChatWords.most))
            let found = ChatWords.files(all, cwd: cwd, elsewhere: elsewhere)
            return (found, all.filter { found[$0] == nil && !$0.contains("/") })
        }.value
        guard !names.isEmpty, let project = app.worktree(workspace) else { return found }
        let byName = await self.byName.value(from: conversation?.turns.last?.id) { [app] in
            Task { await Self.byName(project, app) }
        }.value
        return await Task.detached {
            let paths = names.compactMap { word in ChatWords.path(word, in: byName).map { (word, $0) } }
            // From the agent's own folder first: it may work in a copy of the project.
            let links = ChatWords.files(Set(paths.map(\.1)), cwd: cwd, elsewhere: [project.path])
            return paths.reduce(into: found) { $0[$1.0] = links[$1.1] }
        }.value
    }

    /// The path of each file whose name no other in `project` has, by that name.
    private static func byName(_ project: Worktree, _ app: AppModel) async -> [String: String] {
        // Without git every folder in it would be walked, and that may be the user's home.
        let hasGit = await Task.detached {
            sequence(first: project.path) { $0.count > 1 ? ($0 as NSString).deletingLastPathComponent : nil }
                .contains { FileManager.default.fileExists(atPath: $0 + "/.git") }
        }.value
        guard hasGit, let paths = await app.quiet(FilesList(id: project.id)) else { return [:] }
        return await Task.detached {
            Dictionary(grouping: paths) { ($0 as NSString).lastPathComponent }.compactMapValues {
                $0.count == 1 ? $0[0] : nil
            }
        }.value
    }
}
