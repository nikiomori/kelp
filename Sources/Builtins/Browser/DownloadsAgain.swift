// A download that failed goes on from where it stopped, or from the start, and the list of downloads is there after
// Kelp starts again.
import AppKit
import Core
import DesignKit
import KelpKit
import WebKit
import os

/// How fast a download comes, evened out, for the time that is left.
struct Pace: Equatable {
    private var at: Date?, size: Int64 = 0, speed: Double?

    mutating func came(_ now: Int64, at time: Date = .now) {
        guard let last = at else { return (at, size) = (time, now) }
        let passed = time.timeIntervalSince(last)
        guard passed >= 1 else { return }
        let fresh = Double(now - size) / passed
        speed = speed.map { $0 * 0.8 + fresh * 0.2 } ?? fresh
        (at, size) = (time, now)
    }
    func left(_ bytes: Int64) -> TimeInterval? {
        speed.flatMap { $0 > 0 && bytes > 0 ? (Double(bytes) / $0).rounded(.up) : nil }
    }
}

extension Downloads.Item {
    /// "156 of 340 MB, 2 min left".
    var line: String? {
        guard let came else { return nil }
        guard let left = pace.left(total - size) else { return came }
        let time = Duration.seconds(left).formatted(
            .units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 1))
        return String(localized: "\(came), \(time) left")
    }
    /// "156 of 340 MB", or what came alone when its site doesn't say how much there is.
    var came: String? {
        guard total > 0 else { return size > 0 ? bytes(Int(size), file: true) : nil }
        let part = ByteCountFormatter()   // in the whole's unit, which says it for both
        part.allowedUnits = total < 1_000_000 ? .useKB : total < 1_000_000_000 ? .useMB : .useGB
        (part.countStyle, part.includesUnit, part.allowsNonnumericFormatting) = (.file, false, false)
        return String(localized: "\(part.string(fromByteCount: size)) of \(bytes(Int(total), file: true))")
    }
    var canGoOn: Bool { if case .failed = state { source != nil } else { false } }
    /// A site that no longer has a file answers with a page about that, and WebKit takes it for the rest of the file.
    var isWhole: Bool { resume == nil || Downloads.onDisk(file) == total }
}

extension Downloads {
    /// Where a file can be asked for once more: not what a page made itself, or sent for a form.
    static func source(_ request: URLRequest?) -> URL? {
        guard let request, request.httpMethod ?? "GET" == "GET", let url = request.url,
            ["http", "https"].contains(url.scheme?.lowercased())
        else { return nil }
        return url
    }
    static func onDisk(_ file: URL) -> Int64 {
        var info = stat()
        return stat(file.path, &info) == 0 ? Int64(info.st_size) : 0
    }
    /// The part that came of a file looks like a whole one.
    func removePart(of item: Item) {
        guard FileManager.default.fileExists(atPath: item.file.path) else { return }
        Logger.kelp("browser").attempt("removing what came of a download") {
            try FileManager.default.removeItem(at: item.file)
        }
    }

    /// Gives why it failed, in the list's words. What came stays only when WebKit can go on from it.
    func failed(_ download: WKDownload, _ error: Error, resume: Data?) -> String? {
        guard let item = coming(ObjectIdentifier(download)) else { return nil }
        let size = Self.onDisk(item.file), lost = (error as NSError).domain == NSURLErrorDomain
        if item.resume == nil { item.total = max(download.progress.totalUnitCount, 0) }   // not heard of yet, maybe
        item.resume = size > 0 && item.total > 0 ? resume : nil
        item.size = size
        let why: String? =
            switch (error as NSError).code {
            case NSURLErrorNetworkConnectionLost, NSURLErrorTimedOut, NSURLErrorNotConnectedToInternet:
                lost && size > 0 ? item.came.map { String(localized: "Connection lost at \($0)") } : nil
            case NSURLErrorCancelled where lost:   // by Kelp (`goOn`): what the user stops isn't heard of here
                String(localized: "The site doesn’t have this file any more")
            default: nil
            }
        if item.resume == nil { removePart(of: item) }
        end(item, size: size, why ?? error.localizedDescription)
        return why
    }

    /// Goes on with one that failed. Not in the tab it began in, which may be gone, but in one out of sight with the
    /// logins of its space.
    func again(_ item: Item, in place: BrowserPlace) {
        guard item.canGoOn else { return }
        let tab = BrowserTab(uri: PlaceTabs.blank, app: place.app, workspace: item.space, home: place)
        tab.asked.again = item
        start(item, in: tab)
    }
    func startOver(_ item: Item, in tab: BrowserTab) {
        removePart(of: item)
        item.resume = nil
        start(item, in: tab)
    }
    private func start(_ item: Item, in tab: BrowserTab) {
        guard let source = item.source else { return }
        (item.state, item.pace, item.download) = (.coming, Pace(), nil)
        item.halt = { tab.asked.again = nil }   // stopped before WebKit has begun
        let begins: @MainActor (WKDownload) -> Void = { [weak self] download in
            guard tab.asked.again === item else { return download.cancel { _ in } }
            tab.downloading[ObjectIdentifier(download)] = (item.file, source, item.page)
            download.delegate = tab
            self?.follow(item, download, in: tab)
        }
        // Another file may stand there by now.
        if let resume = item.resume, Self.onDisk(item.file) == item.size {
            tab.web.resumeDownload(fromResumeData: resume, completionHandler: begins)
        } else {
            (item.resume, item.size) = (nil, 0)
            tab.web.startDownload(using: URLRequest(url: source), completionHandler: begins)
        }
    }
}

extension BrowserTab {
    /// Where a file that is asked for once more goes, or nil when its site answers with something else.
    func goOn(_ item: Downloads.Item, _ download: WKDownload, _ response: URLResponse) -> URL? {
        let isPage = response.mimeType == "text/html" && !["html", "htm"].contains(item.file.pathExtension.lowercased())
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard (200..<300).contains(status), !isPage else { return nil }
        item.file = Self.free(item.file.lastPathComponent, in: item.file.deletingLastPathComponent()) {
            FileManager.default.fileExists(atPath: $0.path)
        }
        downloading[ObjectIdentifier(download)] = (item.file, item.source, item.page)
        return item.file
    }
}

// MARK: the list, kept

extension Downloads {
    /// Limit: the last 100. Private ones never, and one still coming once it ends.
    static let most = 100
    struct Kept: Codable {
        var file: URL, why: String?, size: Int64, total: Int64
        var space: String?, source: URL?, page: URL?, resume: Data?
    }

    func read() -> [Item] {
        guard let list, let data = FileManager.default.contents(atPath: list.path) else { return [] }
        let kept = Logger.kelp("browser").attempt("reading the list of downloads") {
            try PropertyListDecoder().decode([Kept].self, from: data)
        }
        return (kept ?? []).map {
            let item = Item($0.file)
            (item.state, item.size, item.total) = ($0.why.map { .failed($0) } ?? .done, $0.size, $0.total)
            (item.space, item.source, item.page, item.resume) = ($0.space, $0.source, $0.page, $0.resume)
            return item
        }
    }
    func keep() {
        for item in items.filter({ $0.state != .coming }).dropFirst(Self.most) { drop(item) }
        guard let list else { return }
        let kept = items.filter { !$0.isPrivate && $0.state != .coming }.map { item in
            var why: String?
            if case .failed(let said) = item.state { why = said }
            return Kept(
                file: item.file, why: why, size: item.size, total: item.total, space: item.space, source: item.source,
                page: item.page, resume: item.resume)
        }
        Logger.kelp("browser").attempt("keeping the list of downloads") {
            try PropertyListEncoder().encode(kept).write(to: list, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: list.path)
        }
    }
    func forget(_ goes: (Item) -> Bool) {
        items.filter(goes).forEach(drop)
        keep()
    }
    /// With the part that came, which nothing can go on from any more.
    private func drop(_ item: Item) {
        if item.resume != nil, Self.onDisk(item.file) == item.size { removePart(of: item) }
        items.removeAll { $0 === item }
    }
}
