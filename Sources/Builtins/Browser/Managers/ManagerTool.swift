import Core
import Foundation
import KelpKit
import Security
import os

/// A password manager's own command-line tool, in a folder of Kelp's. It is fetched from its maker when the user
/// connects, and runs only as that maker signed it. Kelp starts it itself, not through kelpd as other programs: what it
/// says and is told are passwords, and any program of the user's may talk to kelpd.
protocol ManagerTool: Sendable {
    /// Who makes it, and the team they sign it as.
    static var maker: String { get }
    static var team: String { get }
    /// The zip it comes in, and its name in there.
    static var download: URL? { get }
    static var packed: String { get }
    /// Where the tool and what it keeps are.
    var folder: URL { get }
    var program: URL { get }
    /// Whether a program may run. Tests put a stand-in there.
    var trusts: @Sendable (URL) -> Bool { get }
}

struct UntrustedTool: LocalizedError {
    let maker: String
    var errorDescription: String? {
        String(localized: "The tool isn’t as \(maker) signed it, so Kelp won’t run it.")
    }
}

extension ManagerTool {
    /// Fetches the tool unless it is there. `unzip` unpacks a file into a folder.
    @concurrent func fetch(_ unzip: @Sendable (_ file: URL, _ into: URL) async -> Shell.Result) async throws {
        let files = FileManager.default
        try files.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if trusts(program) { return }
        guard let address = Self.download else { throw CocoaError(.fileNoSuchFile) }
        let (file, answer) = try await URLSession.cookieless.download(from: address)
        let work = folder.appendingPathComponent("new-\(UUID().uuidString)")
        defer {
            for left in [file, work] {
                Logger.kelp("browser").attempt("removing \(Self.maker)'s download") { try files.removeItem(at: left) }
            }
        }
        guard (answer as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let out = await unzip(file, work), new = work.appendingPathComponent(Self.packed)
        guard out.code == 0 else { throw RPCError.internalError(out.stderr) }
        guard trusts(new) else { throw UntrustedTool(maker: Self.maker) }
        if files.fileExists(atPath: program.path) { try files.removeItem(at: program) }
        try files.moveItem(at: new, to: program)
    }

    /// Whether the program is whole and signed by its maker.
    static func isSigned(_ program: URL) -> Bool {
        var code: SecStaticCode?, rule: SecRequirement?
        let words = "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
        guard SecStaticCodeCreateWithPath(program as CFURL, [], &code) == errSecSuccess, let code,
            SecRequirementCreateWithString(words as CFString, [], &rule) == errSecSuccess, let rule
        else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), rule) == errSecSuccess
    }
}
