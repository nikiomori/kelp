import Core
import Foundation

/// Publish to GitHub through gh: who can own the new repository, and making it the origin of one that has none.
extension GitHub {
    /// Returns who can own a new repository: the account gh is signed in to, then its organisations.
    public static func owners(cwd: String) throws -> [String] {
        func lines(_ args: [String]) throws -> [String] {
            String(decoding: try gh(args, cwd: cwd), as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
        }
        return try lines(["api", "user", "--jq", ".login"]) + lines(["api", "user/orgs", "--jq", ".[].login"])
    }

    /// Creates the repository `owner/name` from the one at `cwd`, adds it as origin and pushes the branch. Returns its
    /// page.
    public static func createRepo(cwd: String, owner: String, name: String, isPrivate: Bool) throws -> String {
        let full = "\(owner)/\(name)"
        guard isName(owner), isName(name) else {
            throw ForgeError(
                tool: "gh", args: [], status: -1,
                stderr: "“\(full)” can’t name a repository: use letters, digits, “.”, “-” and “_”.")
        }
        let args = [
            "repo", "create", full, isPrivate ? "--private" : "--public", "--source", cwd, "--remote", "origin",
            "--push"
        ]
        do {
            let said = String(decoding: try gh(args, cwd: cwd), as: UTF8.self)
            return said.split(whereSeparator: \.isWhitespace).first { $0.hasPrefix("https://") }.map(String.init)
                ?? "https://github.com/\(full)"
        } catch let error as ForgeError where error.stderr.contains("already exists") {
            throw ForgeError(tool: "gh", args: args, status: error.status, stderr: "\(full) already exists on GitHub.")
        }
    }

    /// Whether `name` can name a GitHub account or repository: letters, digits, “.”, “-” and “_”, and no leading “-”,
    /// which gh would read as an option.
    static func isName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix("-")
            && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }
    }
}
