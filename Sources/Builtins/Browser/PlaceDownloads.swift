// The files the user's pages download: how far each is, and a list to find or stop them.
import AppKit
import DesignKit
import KelpKit
import SwiftUI
import WebKit
import os

@MainActor @Observable
final class Downloads {
    static func of(_ app: AppModel) -> Downloads { app.part { Downloads() } }
    enum Glance { case none, coming, done }

    @MainActor @Observable
    final class Item: Identifiable {
        enum State: Equatable { case coming, done, failed(String) }
        nonisolated let id: ObjectIdentifier
        let file: URL
        /// From a private tab: the list forgets it when the private space closes.
        fileprivate(set) var isPrivate = false
        /// The space of its tab: while that is shut, the list leaves it out.
        fileprivate(set) var space: String?
        fileprivate(set) var state = State.coming
        fileprivate(set) var part = 0.0
        fileprivate(set) var size: Int64 = 0
        @ObservationIgnored fileprivate var halt: () -> Void
        @ObservationIgnored fileprivate var watch: NSKeyValueObservation?
        init(_ id: ObjectIdentifier, to file: URL, stop: @escaping () -> Void) {
            (self.id, self.file, halt) = (id, file, stop)
        }
    }
    /// Newest first, since Kelp started.
    private(set) var items: [Item] = []
    var areComing: Bool { items.contains { $0.state == .coming } }

    init() {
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
            Logger.kelp("browser").attempt("removing what came of a download") {
                try FileManager.default.removeItem(at: item.file)
            }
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
        began(ObjectIdentifier(download), download.progress, to: file) {
            tab.downloading[ObjectIdentifier(download)] = nil
            download.delegate = nil
            download.cancel { _ in   // WebKit calls back on the main thread
                Logger.kelp("browser").attempt("removing a stopped download") {
                    try FileManager.default.removeItem(at: file)
                }
            }
        }
        items.first?.isPrivate = tab.isPrivate
        let space = tab.home.flatMap { home in home.space(of: tab).map { home.all.spaces[$0].id } ?? home.all.current }
        items.first.map { place($0, in: space) }
    }
    func began(_ id: ObjectIdentifier, _ progress: Progress, to file: URL, stop: @escaping () -> Void) {
        let item = Item(id, to: file, stop: stop)
        item.watch = progress.observe(\.fractionCompleted) { [weak item] progress, _ in
            let part = progress.fractionCompleted, size = progress.completedUnitCount
            Task { @MainActor in
                if let item { (item.part, item.size) = (part, size) }
            }
        }
        items.insert(item, at: 0)
    }

    func place(_ item: Item, in space: String?) { item.space = space }

    func ended(_ download: WKDownload, _ error: String? = nil) {
        ended(ObjectIdentifier(download), size: download.progress.completedUnitCount, error)
    }
    func ended(_ id: ObjectIdentifier, size: Int64, _ error: String? = nil) {
        guard let item = items.first(where: { $0.id == id && $0.state == .coming }) else { return }
        item.size = max(item.size, size)
        item.state = error.map { .failed($0) } ?? .done
        (item.halt, item.watch) = ({}, nil)   // lets go of the download
    }

    func stop(_ item: Item) {
        let halt = item.halt
        ended(item.id, size: item.size, String(localized: "Stopped"))
        halt()
    }

    func clear() { items.removeAll { $0.state != .coming } }
    /// One still coming stays, so it can be stopped, and goes with the next Clear.
    func forgetPrivate() { items.removeAll { $0.isPrivate && $0.state != .coming } }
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
                VStack(spacing: 0) { ForEach(items) { DownloadRow(downloads: downloads, item: $0) } }
                    .padding(Metrics.rowPlateInset)
            }
            .frame(maxHeight: Metrics.popoverWidth)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: Metrics.popoverWidth)
    }
}

private struct DownloadRow: View {
    let downloads: Downloads, item: Downloads.Item
    @State private var hovered = false

    var body: some View {
        HStack(spacing: Metrics.gapWide) {
            Image(nsImage: NSWorkspace.shared.icon(for: .init(filenameExtension: item.file.pathExtension) ?? .data))
                .resizable().frame(width: Metrics.iconEmpty, height: Metrics.iconEmpty)
            VStack(alignment: .leading, spacing: Metrics.lineGap) {
                Text(verbatim: item.file.lastPathComponent).lineLimit(1).truncationMode(.middle)
                switch item.state {
                case .coming: ProgressView(value: item.part).controlSize(.small)
                case .done: Text(item.size, format: .byteCount(style: .file)).foregroundStyle(.secondary)
                case .failed(let why): Text(verbatim: why).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .font(.ui(TextSize.row))
            Spacer(minLength: 0)
            if item.state == .coming {
                Button("Stop", systemImage: "xmark") { downloads.stop(item) }
            } else if item.state == .done {
                Button("Reveal in Finder", systemImage: "magnifyingglass", action: reveal)
            }
        }
        .labelStyle(.iconOnly).buttonStyle(.borderless)
        .padding(.horizontal, Metrics.gapWide)
        .frame(minHeight: TextSize.of(Metrics.rowTwoLine))
        .rowPlate(hovered: hovered)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onDrag { (item.state == .done ? NSItemProvider(contentsOf: item.file) : nil) ?? NSItemProvider() }
        .onTapGesture { if item.state == .done { reveal() } }   // not opened: what came may be a program
        .help(item.file.path)
    }

    private func reveal() { NSWorkspace.shared.activateFileViewerSelecting([item.file]) }
}

extension PlaceSidebar {
    func showDownloads(from button: NSView) {
        Popover.make(Popover.host(DownloadsView(downloads: .of(place.app), place: place)))
            .show(relativeTo: .zero, of: button, preferredEdge: .minY)
    }
}
