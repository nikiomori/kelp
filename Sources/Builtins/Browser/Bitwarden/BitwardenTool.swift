import Core
import Foundation
import KelpKit

/// Bitwarden's own command-line tool, `bw`.
struct BitwardenTool: ManagerTool {
    static let version = "2026.11.2", maker = "Bitwarden", team = "LTZ2PFU5D6", packed = "bw"
    /// Where the tool and what it keeps are: the account's vault, encrypted with the master password.
    let folder: URL
    var program: URL { folder.appendingPathComponent("bw-\(Self.version)") }
    var trusts: @Sendable (URL) -> Bool = BitwardenTool.isSigned

    /// What the tool asks while it signs in.
    enum Question: String, CaseIterable, Sendable {
        case password = "Master password:"
        case method = "Two-step login method:"
        case code = "Two-step login code:"
        case device = "New device verification required"
    }

    static var download: URL? {
        #if arch(arm64)
            let chip = "-arm64"
        #else
            let chip = ""
        #endif
        let release = "https://github.com/bitwarden/clients/releases/download/cli-v\(version)"
        return URL(string: "\(release)/bw-oss-macos\(chip)-\(version).zip")
    }

    private func process(_ words: [String], through proxy: BitwardenProxy) throws -> Process {
        guard trusts(program) else { throw UntrustedTool(maker: Self.maker) }
        let process = Process(), own = ProcessInfo.processInfo.environment
        process.executableURL = program
        process.arguments = words
        process.currentDirectoryURL = folder
        process.environment = [
            "HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin", "BITWARDENCLI_APPDATA_DIR": folder.path,
            "https_proxy": own["https_proxy"] ?? own["HTTPS_PROXY"] ?? proxy.address   // it reads small letters only
        ].merging(own.filter { $0.key == "NODE_EXTRA_CA_CERTS" }) { $1 }
        return process
    }

    /// Runs one command to its end. `answer` gives what the tool asks for, which goes to it through a pipe: words on a
    /// command line show in the list of running programs. nil stops the tool.
    /// Off the main thread, as `fetch` and `serve`: checking the signature reads all 140 MB of the program.
    @concurrent func run(_ words: [String], answer: @Sendable (Question) async -> String? = { _ in nil }) async throws {
        let proxy = try await BitwardenProxy.start()
        defer { proxy.stop() }
        let process = try process(words, through: proxy), asks = Pipe(), told = Pipe()
        (process.standardInput, process.standardError) = (told, asks)
        process.standardOutput = FileHandle.nullDevice   // it prints the session key, which nobody needs
        let writer = told.fileHandleForWriting
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        let pieces = AsyncStream<Data> { stream in
            asks.fileHandleForReading.readabilityHandler = { handle in
                let piece = handle.availableData
                guard piece.isEmpty else { return _ = stream.yield(piece) }
                handle.readabilityHandler = nil
                stream.finish()
            }
        }
        let ended = AsyncStream<Int32> { stream in
            process.terminationHandler = {
                stream.yield($0.terminationStatus)
                stream.finish()
            }
        }
        try process.run()
        var heard = Data(), asked: Set<Question> = []
        for await piece in pieces {
            heard += piece
            let text = String(decoding: heard, as: UTF8.self)
            for question in Question.allCases where !asked.contains(question) && text.contains(question.rawValue) {
                asked.insert(question)
                guard let words = await answer(question) else {
                    process.terminate()
                    throw CancellationError()
                }
                try writer.write(contentsOf: Data((words + "\n").utf8))
            }
        }
        if Task.isCancelled {
            process.terminate()
            throw CancellationError()
        }
        guard await ended.first(where: { _ in true }) == 0 else {
            throw BitwardenLine.Said(errorDescription: Self.reason(String(decoding: heard, as: UTF8.self)))
        }
    }

    /// The last thing the tool said that isn't one of its questions, without the terminal's marks. A server it didn't
    /// reach is named in Kelp's words: the tool gives no reason then, or speaks of the proxy.
    static func reason(_ text: String) -> String? {
        let said = text.replacing(/\u{1B}\[[0-9;?]*[A-Za-z]/, with: "\n").split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.last { !$0.isEmpty && !$0.hasPrefix("?") }
        let lost = said?.firstMatch(of: /request to (\S+) failed, reason:\s*(Proxy connection ended.*)?$/)
        guard let host = lost.flatMap({ URL(string: String($0.1))?.host }) else { return said }
        return String(localized: "Can’t reach \(host)")
    }

    /// Starts the tool to answer Kelp alone, over a socket of its own.
    @concurrent func serve() async throws -> BitwardenLine {
        var ends: [Int32] = [0, 0]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0 else { throw BitwardenLine.Gone() }
        // Another program Kelp starts mustn't hold this end: the tool lives as long as it is open.
        _ = fcntl(ends[0], F_SETFD, FD_CLOEXEC)
        let line = BitwardenLine(ends[0]), theirs = FileHandle(fileDescriptor: ends[1], closeOnDealloc: true)
        let proxy = try await BitwardenProxy.start()
        let process = try process(["serve", "--hostname", "fd+connected://0"], through: proxy)
        process.terminationHandler = { _ in proxy.stop() }
        process.standardInput = theirs
        (process.standardOutput, process.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
        try process.run()
        try theirs.close()
        return line
    }
}
