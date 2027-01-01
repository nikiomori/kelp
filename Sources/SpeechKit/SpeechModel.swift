import CryptoKit
import Foundation

/// What Kelp hears or speaks with: files that are downloaded once, when they are first needed, and used on this Mac.
public struct SpeechModel: Sendable, Equatable {
    public struct File: Sendable, Equatable {
        let name: String, from: String, bytes: Int, sha256: String
        /// It is unpacked once it is here.
        var isPacked: Bool { name.hasSuffix(".gz") && unpacks }
        var unpacks: Bool
        var kept: String { isPacked ? String(name.dropLast(3)) : name }
    }
    public let files: [File]
    let folder: String

    /// TinyASR, Telegram's recognizer, for a language, and how that is called there. nil for one it doesn't know.
    public static func ears(_ language: String) -> (model: SpeechModel, language: String)? {
        guard let name = earLanguages.first(where: { $0.value.contains(language) })?.key else { return nil }
        let own = ["zh": "zh-Hans", "nb": "no-Bokmål", "nn": "no-Nynorsk", "uz": "uz-Latn"]
        let files = read(earFiles, from: earsAt, unpacks: true)
            .filter { $0.kept == name + ".tzf" || $0.kept == "silero_vad.onnx" }
        return (SpeechModel(files: files, folder: "ears-10"), own[language] ?? language)
    }
    /// Pokka, the voice. One model speaks all its languages.
    public static let mouth = SpeechModel(
        files: read(mouthFiles, from: mouthAt, unpacks: false), folder: "mouth-1.1")
    /// The voice that speaks a language. nil for one it doesn't speak.
    public static func voice(_ language: String) -> String? {
        let own = ["ar", "cs", "de", "es", "fa", "fr", "hi", "it", "ja", "ko", "pt", "ru", "uk", "zh"]
        return language == "en" ? "en-us-f" : own.contains(language) ? language : nil
    }

    private static func read(_ table: String, from: String, unpacks: Bool) -> [File] {
        table.split(separator: "\n").map { line in
            let parts = line.split(separator: " ").map(String.init)
            return File(
                name: parts[0], from: from + parts[0], bytes: Int(parts[1]) ?? 0, sha256: parts[2], unpacks: unpacks)
        }
    }

    func place(in root: URL) -> URL { root.appendingPathComponent("voice").appendingPathComponent(folder) }
    func file(_ name: String, in root: URL) -> URL { place(in: root).appendingPathComponent(name) }
    func missing(in root: URL) -> [File] {
        files.filter { !FileManager.default.fileExists(atPath: file($0.kept, in: root).path) }
    }
    public func isHere(in root: URL) -> Bool { missing(in: root).isEmpty }

    /// Downloads what isn't there yet. `told` gets how many bytes came and how many there are, of these models
    /// together.
    public static func fetch(
        _ models: [SpeechModel], in root: URL, by session: URLSession = quiet,
        told: @escaping @Sendable (_ came: Int64, _ all: Int64) -> Void
    ) async throws {
        let missing = models.flatMap { model in model.missing(in: root).map { (model, $0) } }
        guard !missing.isEmpty else { return }
        let count = Came(all: missing.reduce(0) { $0 + Int64($1.1.bytes) }, told: told)
        // The big ones first. A few at a time: most of the voice's are tiny.
        var left = missing.sorted { $0.1.bytes < $1.1.bytes }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<4 {
                guard let (model, file) = left.popLast() else { break }
                group.addTask { try await model.fetch(file, in: root, by: session, count) }
            }
            while try await group.next() != nil {
                guard let (model, file) = left.popLast() else { continue }
                group.addTask { try await model.fetch(file, in: root, by: session, count) }
            }
        }
    }

    /// No cookies, and nothing that says who asks.
    public static let quiet: URLSession = {
        let setup = URLSessionConfiguration.ephemeral
        setup.httpCookieStorage = nil
        setup.httpAdditionalHeaders = ["User-Agent": "Kelp"]
        return URLSession(configuration: setup)
    }()

    private func fetch(_ file: File, in root: URL, by session: URLSession, _ count: Came) async throws {
        guard let url = URL(string: file.from) else { throw URLError(.badURL) }
        var resume: Data?, tries = 0
        while true {
            do {
                let watch = Watch { count.came(file.name, $0) }
                let (made, answer) =
                    if let resume { try await session.download(resumeFrom: resume, delegate: watch) } else {
                        try await session.download(from: url, delegate: watch)
                    }
                defer { try? FileManager.default.removeItem(at: made) }   // gone already once it was unpacked or moved
                // A part of a file, asked for to go on with it, comes as 206.
                guard let code = (answer as? HTTPURLResponse)?.statusCode, [200, 206].contains(code) else {
                    throw URLError(.badServerResponse)
                }
                try keep(made, file, in: root)
                return count.came(file.name, Int64(file.bytes))
            } catch let error as URLError where error.code != .cancelled && tries < 4 {
                // The line dropped: it goes on from there.
                (resume, tries) = (error.downloadTaskResumeData, tries + 1)
                try await Task.sleep(for: .seconds(tries))
            }
        }
    }

    /// Puts a file in its place once it is whole, so one that is there can be used.
    func keep(_ made: URL, _ file: File, in root: URL) throws {
        var data = try Data(contentsOf: made, options: .mappedIfSafe)
        guard SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == file.sha256 else {
            throw URLError(.cannotDecodeContentData)
        }
        if file.isPacked { data = try Self.unpacked(data) }
        let place = self.file(file.kept, in: root)
        try FileManager.default.createDirectory(
            at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: place, options: .atomic)
    }

    /// What a .gz holds: after its header, which may name the file, is what Foundation calls zlib.
    static func unpacked(_ data: Data) throws -> Data {
        let bytes = [UInt8](data.prefix(1024))
        guard bytes.count > 18, bytes[0] == 0x1F, bytes[1] == 0x8B, bytes[3] & ~0x08 == 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var start = 10
        if bytes[3] & 0x08 != 0 {
            guard let end = bytes[start...].firstIndex(of: 0) else { throw CocoaError(.fileReadCorruptFile) }
            start = end + 1
        }
        return try (data.dropFirst(start).dropLast(8) as NSData).decompressed(using: .zlib) as Data
    }

    /// How much came of all the files.
    private actor Came {
        private var each: [String: Int64] = [:]
        private let all: Int64, told: @Sendable (Int64, Int64) -> Void
        init(all: Int64, told: @escaping @Sendable (Int64, Int64) -> Void) { (self.all, self.told) = (all, told) }
        nonisolated func came(_ file: String, _ bytes: Int64) { Task { await add(file, bytes) } }
        private func add(_ file: String, _ bytes: Int64) {
            guard bytes > each[file] ?? 0 else { return }
            each[file] = bytes
            told(each.values.reduce(0, +), all)
        }
    }
    private final class Watch: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let told: @Sendable (Int64) -> Void
        private var seen: NSKeyValueObservation?   // set once, before the task runs
        init(told: @escaping @Sendable (Int64) -> Void) { self.told = told }
        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            seen = task.observe(\.countOfBytesReceived) { [told] task, _ in told(task.countOfBytesReceived) }
        }
    }
}
