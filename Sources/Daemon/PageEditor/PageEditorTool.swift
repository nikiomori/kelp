import Core
import CryptoKit
import Foundation

/// The editor's files in Kelp's home: its package, and Node when this Mac has none that runs it. Each comes from its
/// maker, in the one version named here, and is unpacked only when its sum is the one named here.
struct PageEditorTool: Sendable {
    struct Piece: Sendable {
        /// The folder it is kept in, named by its version, and the file that has to be there.
        var name: String, file: String
        var address: String, sha512: String, bytes: Int
        /// What to unpack of the archive, all of it when empty.
        var members: [String] = []
        var version: String { name.split(separator: "-").last.map(String.init) ?? name }
    }
    static let package: Piece = .init(
        name: "open-artifacts-0.40.4", file: "scripts/open-artifacts.mjs",
        address: "https://registry.npmjs.org/@openartifactsai/cli/-/cli-0.40.4.tgz",
        sha512: "byuCzRk4lwD8xrCvdOP2bwZfrnio96+4bcE92wxcCyL4ZmN9OdemQmxxQqCFOtZQXD2KU+MDpWPlrlDiYTOcZw==",
        bytes: 38_715_408)
    #if arch(arm64)
        static let node = node(
            "arm64", "juJlRDU+WCSfNyoBbkuOW3pTT86tg9x9LNaPkHtvPdCjT6oPo1CnrLkfaseDg+n42zQYZ0JV6fpcLfH5kjCTuQ==",
            bytes: 27_558_640)
    #else
        static let node = node(
            "x64", "kdvDZ557arYjpLawXnOGpwjByJ1QVACXXS5gDXKryTjkBm+R7Ft1obZh0+tQemc2h1tWJStWZfgcjz8i4pnwbg==",
            bytes: 29_432_404)
    #endif
    /// Node for this Mac's processor: its program and licence, without npm.
    private static func node(_ arch: String, _ sha512: String, bytes: Int) -> Piece {
        let folder = "node-v24.24.0-darwin-\(arch)"
        return Piece(
            name: folder, file: "bin/node", address: "https://nodejs.org/dist/v24.24.0/\(folder).tar.xz",
            sha512: sha512,
            bytes: bytes, members: ["\(folder)/bin/node", "\(folder)/LICENSE"])
    }
    /// The oldest Node the package runs on.
    static let oldestNode = [22, 18]

    let home: URL
    var package = Self.package, node = Self.node
    /// The Node on the login PATH; tests say which.
    var systemNode: @Sendable () -> String? = { LoginPath.find("node").flatMap { runs($0) ? $0 : nil } }

    func file(of piece: Piece) -> URL {
        home.appendingPathComponent(piece.name).appendingPathComponent(piece.file)
    }
    private func has(_ piece: Piece) -> Bool { FileManager.default.fileExists(atPath: file(of: piece).path) }

    /// The Node that runs the package: Kelp's own once it is here, else this Mac's.
    func program() -> String? { has(node) ? file(of: node).path : systemNode() }
    var isHere: Bool { has(package) && program() != nil }
    /// What is still to download.
    func missing() -> [Piece] { (has(package) ? [] : [package]) + (program() == nil ? [node] : []) }

    /// Downloads what is missing. `heard` gets how many bytes have come of how many.
    func get(_ offloads: Slots, _ heard: @escaping @Sendable (Int, Int) -> Void) async throws {
        let pieces = try await offloads.run { missing() }, total = pieces.map(\.bytes).reduce(0, +)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        var before = 0
        for piece in pieces {
            let start = before
            try await get(piece, offloads) { heard(start + $0, total) }
            before += piece.bytes
        }
        dropOlder()
    }

    private func get(_ piece: Piece, _ offloads: Slots, _ heard: @escaping @Sendable (Int) -> Void) async throws {
        guard let address = URL(string: piece.address) else { throw URLError(.badURL) }
        let watch = DownloadWatch(heard)
        defer { watch.stop() }
        let (file, answer) = try await URLSession(configuration: .ephemeral).download(from: address, delegate: watch)
        defer { FileManager.default.removeIfAny(file) }
        if let http = answer as? HTTPURLResponse, http.statusCode != 200 { throw URLError(.badServerResponse) }
        let sum = Data(SHA512.hash(data: try Data(contentsOf: file, options: .alwaysMapped)))
        guard sum.base64EncodedString() == piece.sha512 else {
            throw RPCError.internalError(
                String(localized: "The download isn’t the file Kelp expects, so it was removed."))
        }
        // Unpacked beside its place and moved there whole, so a half-unpacked one never counts as here.
        let work = home.appendingPathComponent("new-\(UUID().uuidString)")
        defer { FileManager.default.removeIfAny(work) }
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let tar = ["/usr/bin/tar", "-xf", file.path, "-C", work.path, "--strip-components", "1"] + piece.members
        let out = try await offloads.run { try Subprocess.run(tar, cwd: "/", env: [:], timeLimit: 300) }
        guard out.status == 0 else { throw RPCError.internalError(String(decoding: out.stderr, as: UTF8.self)) }
        let place = home.appendingPathComponent(piece.name)
        FileManager.default.removeIfAny(place)
        try FileManager.default.moveItem(at: work, to: place)
    }

    /// Removes what an earlier Kelp put here: other versions, and a download it was stopped in.
    private func dropOlder() {
        Log.start.attempt("removing older versions of the page editor") {
            try removeAll(but: [package.name, node.name, Self.data])
        }
    }
    /// Removes the editor, and the Node Kelp downloaded for it. What the user did in it stays.
    func remove() throws { try removeAll(but: [Self.data]) }
    private func removeAll(but kept: [String]) throws {
        for name in try FileManager.default.contentsOfDirectory(atPath: home.path) where !kept.contains(name) {
            try FileManager.default.removeItem(at: home.appendingPathComponent(name))
        }
    }
    /// The folder of the editor's own files and the pages' copies, which every version uses.
    static let data = "data"

    /// Puts a link to the package into `folder`, the editor's own. Its server copies the package there (135 MB), to
    /// outlive an app that brought it, unless it finds this version there already.
    func link(into folder: URL) throws {
        let link = folder.appendingPathComponent("runtime/" + package.version)
        guard !FileManager.default.fileExists(atPath: link.path) else { return }
        FileManager.default.removeIfAny(link)   // one that leads nowhere
        try FileManager.default.createDirectory(
            at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: link, withDestinationURL: home.appendingPathComponent(package.name))
    }

    /// Whether the Node at `path` is new enough for the package.
    private static func runs(_ path: String) -> Bool {
        let out = Log.start.attempt("asking Node its version") {
            try Subprocess.run([path, "--version"], cwd: "/", env: [:], timeLimit: 10)
        }
        guard let out, out.status == 0 else { return false }   // Kelp fetches its own
        return isNewEnough(String(decoding: out.stdout, as: UTF8.self))
    }
    /// Whether `version`, as `node --version` prints it ("v24.24.0"), is `oldestNode` or later.
    static func isNewEnough(_ version: String) -> Bool {
        let parts = version.trimmingCharacters(in: .whitespacesAndNewlines).drop { $0 == "v" }.split(separator: ".")
        let numbers = parts.prefix(2).compactMap { Int($0) }
        return numbers.count == 2 && !numbers.lexicographicallyPrecedes(oldestNode)
    }
}
