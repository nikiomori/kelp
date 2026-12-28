import Core
import Foundation
import KelpKit

/// 1Password's own command-line tool, `op`. It asks the 1Password app, and the app asks the user, with Touch ID. An
/// approval is for whoever started the tool: Kelp starts it directly, so one lasts until 10 minutes without use.
struct OnePasswordTool: ManagerTool {
    static let version = "2.44.0", maker = "1Password", team = "2BUA8C4S2C", packed = "op"
    let folder: URL
    var program: URL { folder.appendingPathComponent("op-\(Self.version)") }
    var trusts: @Sendable (URL) -> Bool = OnePasswordTool.isSigned

    enum Failure: LocalizedError, Equatable {
        /// The app isn't there, isn't open, or doesn't let the tool in: that is off until the user turns it on.
        case unreachable
        /// The user said no, or nothing.
        case refused
        case said(String)

        var errorDescription: String? {
            switch self {
            case .unreachable:
                String(
                    localized:
                        "Kelp can’t reach 1Password. Open it, and turn on “Integrate with 1Password CLI” in its Settings › Developer."
                )
            case .refused: String(localized: "1Password didn’t let Kelp in.")
            case .said(let words): words
            }
        }

        /// What the tool's last words mean.
        init(_ words: String) {
            let of = { (known: [String]) in known.contains(where: words.contains) }
            if of(["connecting to desktop app", "connect to 1Password app", "No accounts configured"]) {
                self = .unreachable
            } else if of(["authorization prompt dismissed", "authorization timeout"]) {
                self = .refused
            } else {
                let line = words.split(separator: "\n").first.map(String.init) ?? ""
                self = .said(line.replacing(#/^\[ERROR\] \S+ \S+ /#, with: ""))
            }
        }
    }

    static var download: URL? {
        #if arch(arm64)
            let chip = "arm64"
        #else
            let chip = "amd64"
        #endif
        return URL(string: "https://cache.agilebits.com/dist/1P/op2/pkg/v\(version)/op_darwin_\(chip)_v\(version).zip")
    }

    /// Runs one command and returns what it printed; the user has `seconds` to answer 1Password. Its home is a folder
    /// of Kelp's: in the user's it would look into 1Password's own files for whether it may ask the app, and macOS asks
    /// the user about that. It is told so instead.
    @concurrent func run(_ words: [String], within seconds: TimeInterval) async throws -> JSONValue {
        guard trusts(program) else { throw UntrustedTool(maker: Self.maker) }
        let own = ProcessInfo.processInfo.environment.filter { ["HTTPS_PROXY", "NO_PROXY"].contains($0.key) }
        let out = try await Subprocess.run(
            [program.path] + words + ["--format", "json", "--cache=false"], cwd: folder.path,
            env: ["HOME": folder.path, "PATH": "/usr/bin:/bin", "OP_BIOMETRIC_UNLOCK_ENABLED": "true"].merging(own) {
                $1
            }, timeLimit: seconds)
        if out.timedOut { throw Failure.refused }
        guard out.status == 0 else { throw Failure(String(decoding: out.stderr, as: UTF8.self)) }
        return out.stdout.isEmpty ? .null : try JSONDecoder().decode(JSONValue.self, from: out.stdout)
    }
}
