// The files the user's pages download: how far each is, and a list to find, stop or go on with them.
import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import WebKit
import os

@MainActor @Observable
final class Downloads {
    static func of(_ app: AppModel) -> Downloads {
        app.part { Downloads(list: Paths.root.appendingPathComponent("browser-downloads.plist")) }
    }
    enum Glance { case none, coming, done }

    @MainActor @Observable
    final class Item: Identifiable {
        enum State: Equatable { case coming, done, failed(String) }
        nonisolated let id = UUID()
        var file: URL
        /// From a private tab: the list forgets it when the private space closes.
        var isPrivate = false
        /// The space of its tab: while that is shut, the list leaves it out.
        var space: String?
        var state = State.coming
        /// What came of it, and how big it is whole, or 0 when its site doesn't say.
        var size: Int64 = 0
        var total: Int64 = 0
        var part: Double { total > 0 ? Double(size) / Double(total) : 0 }
        var pace = Pace()
        /// Where it came from, or nil for what can't be asked for once more, and the page that led there.
        @ObservationIgnored var source: URL?
        @ObservationIgnored var page: URL?
        /// What WebKit goes on from.
        @ObservationIgnored var resume: Data?
        /// WebKit's download while it comes.
        @ObservationIgnored var download: ObjectIdentifier?
        @ObservationIgnored var halt: () -> Void = {}
        @ObservationIgnored var watch: NSKeyValueObservation?
        init(_ file: URL) { self.file = file }
    }
    /// Newest first.
    var items: [Item] = []
    /// Where the list is kept (DownloadsAgain.swift).
    @ObservationIgnored let list: URL?
    var areComing: Bool { items.contains { $0.state == .coming } }

    init(list: URL? = nil) {
        self.list = list
        items = read()
        // The part of a file that came looks like a whole one.
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.quit() }   // delivered on the main queue
        }
    }
    func quit() {
        for item in items where item.state == .coming {
            stop(item)
            removePart(of: item)
        }
    }
    func shown(_ shut: Set<String>) -> [Item] { items.filter { $0.space.map(shut.contains) != true } }
    func glance(_ shut: Set<String> = []) -> Glance {
        let items = shown(shut)
        return items.isEmpty ? .none : items.contains { $0.state == .coming } ? .coming : .done
    }

    /// The tab hears how it ends, so it stays until then, closed or not. One the user stops is over at once,
    /// and the part of the file that came goes, as it looks like a whole one.
    func began(_ download: WKDownload, to file: URL, in tab: BrowserTab) {
        follow(add(file, from: Self.source(download.originalRequest), in: tab), download, in: tab)
    }
    /// One that was whole at once.
    func saved(_ file: URL, size: Int, from source: URL?, in tab: BrowserTab) {
        end(add(file, from: Self.source(source.map { URLRequest(url: $0) }), in: tab), size: Int64(size), nil)
    }
    private func add(_ file: URL, from source: URL?, in tab: BrowserTab) -> Item {
        let item = Item(file)
        item.isPrivate = tab.isPrivate
        item.space = tab.home.flatMap { home in home.space(of: tab).map { home.all.spaces[$0].id } ?? home.all.current }
        (item.source, item.page) = (source, tab.web.url)
        items.insert(item, at: 0)
        return item
    }
    func began(_ id: ObjectIdentifier, _ progress: Progress, to file: URL, stop: @escaping () -> Void) {
        let item = Item(file)
        items.insert(item, at: 0)
        follow(item, id, progress, stop: stop)
    }
    func follow(_ item: Item, _ download: WKDownload, in tab: BrowserTab) {
        follow(item, ObjectIdentifier(download), download.progress) { [weak self, weak item] in
            tab.downloading[ObjectIdentifier(download)] = nil
            download.delegate = nil
            download.cancel { _ in item.map { self?.removePart(of: $0) } }   // WebKit calls back on the main thread
        }
    }
    private func follow(_ item: Item, _ id: ObjectIdentifier, _ progress: Progress, stop: @escaping () -> Void) {
        (item.download, item.halt) = (id, stop)
        item.watch = progress.observe(\.completedUnitCount) { [weak item] progress, _ in
            let size = progress.completedUnitCount, total = progress.totalUnitCount
            Task { @MainActor in
                guard let item, item.download == id else { return }
                item.size = size
                item.pace.came(size)
                if item.resume == nil { item.total = max(total, 0) }   // or what comes may not be the rest of it
            }
        }
    }

    func place(_ item: Item, in space: String?) { item.space = space }

    func ended(_ download: WKDownload) {
        ended(ObjectIdentifier(download), size: download.progress.completedUnitCount)
    }
    func ended(_ id: ObjectIdentifier, size: Int64, _ error: String? = nil) {
        guard let item = coming(id) else { return }
        end(item, size: max(item.size, size), error)
    }
    func coming(_ id: ObjectIdentifier) -> Item? { items.first { $0.download == id && $0.state == .coming } }
    func end(_ item: Item, size: Int64, _ error: String?) {
        item.size = size
        item.state = error.map { .failed($0) } ?? .done
        if error == nil { item.resume = nil }
        (item.halt, item.watch, item.download) = ({}, nil, nil)   // lets go of the download
        keep()
    }

    func stop(_ item: Item) {
        let halt = item.halt
        item.resume = nil
        end(item, size: item.size, String(localized: "Stopped"))
        halt()
    }

    func clear() { forget { $0.state != .coming } }
    /// One still coming stays, so it can be stopped, and goes with the next Clear.
    func forgetPrivate() { forget { $0.isPrivate && $0.state != .coming } }
}

struct DownloadsView: View {
    let downloads: Downloads, place: BrowserPlace

    var body: some View {
        let items = downloads.shown(place.shut)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Downloads").font(.ui(TextSize.row, weight: .medium))
                Spacer()
                Button("Clear") { downloads.clear() }.buttonStyle(.link)
                    .disabled(!items.contains { $0.state != .coming })
            }
            .padding(Metrics.inset)
            Divider()
            ScrollView {
                VStack(spacing: 0) { ForEach(items) { DownloadRow(downloads: downloads, place: place, item: $0) } }
                    .padding(Metrics.rowPlateInset)
            }
            .frame(maxHeight: Metrics.popoverWidth)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: Metrics.popoverWidth)
    }
}

private struct DownloadRow: View {
    let downloads: Downloads, place: BrowserPlace, item: Downloads.Item
    @State private var hovered = false

    var body: some View {
        HStack(spacing: Metrics.gapWide) {
            Image(nsImage: NSWorkspace.shared.icon(for: .init(filenameExtension: item.file.pathExtension) ?? .data))
                .resizable().frame(width: Metrics.iconEmpty, height: Metrics.iconEmpty)
            VStack(alignment: .leading, spacing: Metrics.lineGap) {
                Text(verbatim: item.file.lastPathComponent).lineLimit(1).truncationMode(.middle)
                switch item.state {
                case .coming:
                    ProgressView(value: item.part).controlSize(.small)
                    if let line = item.line { Text(verbatim: line).foregroundStyle(.secondary).lineLimit(1) }
                case .done: Text(verbatim: bytes(Int(item.size), file: true)).foregroundStyle(.secondary)
                case .failed(let why): Text(verbatim: why).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .font(.ui(TextSize.row))
            Spacer(minLength: 0)
            if item.state == .coming {
                Button("Stop", systemImage: "xmark") { downloads.stop(item) }
            } else if item.state == .done {
                Button("Reveal in Finder", systemImage: "magnifyingglass", action: reveal)
            } else if item.canGoOn {
                Button("Try Again", systemImage: "arrow.clockwise") { downloads.again(item, in: place) }
            }
        }
        .labelStyle(.iconOnly).buttonStyle(.borderless)
        .padding(.horizontal, Metrics.gapWide).padding(.vertical, Metrics.gapTight)
        .frame(minHeight: TextSize.of(Metrics.rowTwoLine))
        .rowPlate(hovered: hovered)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onDrag { (item.state == .done ? NSItemProvider(contentsOf: item.file) : nil) ?? NSItemProvider() }
        .onTapGesture { if item.state == .done { reveal() } }   // not opened: what came may be a program
        .help(item.file.path)
    }

    /// Its folder, when the file isn't there any more.
    private func reveal() {
        NSWorkspace.shared.selectFile(
            item.file.path, inFileViewerRootedAtPath: item.file.deletingLastPathComponent().path)
    }
}

extension PlaceSidebar {
    func showDownloads(from button: NSView) {
        Popover.make(Popover.host(DownloadsView(downloads: .of(place.app), place: place)))
            .show(relativeTo: .zero, of: button, preferredEdge: .minY)
    }
}
