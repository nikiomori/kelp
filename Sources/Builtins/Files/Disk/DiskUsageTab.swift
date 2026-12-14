import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import WorkbenchKit

/// Makes the "disk:<project>" tab, which shows how much disk the project takes, on this Mac or on a remote project's
/// host. It lists the project's parts, sorted by what removing them costs, beside a map of them. One click cleans the
/// chosen parts when all of them are trash (`repo.diskClean`: builds are deleted for good), and moves them to the Trash
/// otherwise, where the Finder can put them back. For a remote project they are moved aside on its
/// host instead, into its `.git/kelp-trash`, which keeps them a week.
@MainActor
func diskUsageTab(uri: String, app: AppModel, sizes: DiskSizes) -> KelpKit.TabContent {   // not SwiftUI's
    HostedTabContent(
        uri: uri, title: String(localized: "Disk Usage"), icon: "internaldrive", app: app,
        DiskUsageView(app: app, repoId: TabURI.body(uri), sizes: sizes))
}

struct DiskUsageView: View {
    private static let listWidth: CGFloat = 390   // the list beside the map, with room for whose a build in /tmp is
    let app: AppModel, repoId: String, sizes: DiskSizes
    @State private var chosen: Set<String> = []
    @State private var removing = false

    private var repo: Repo? { app.repo(repoId) }
    /// The project's folder as the daemon names it, read from the project-files part. For a remote project it is the
    /// stand-in folder, with links resolved here.
    private var root: String { sizes.byRepo[repoId]?.items.first { $0.what == .files }?.path ?? repo?.path ?? "" }
    /// A remote project's host. The project's parts are there, out of the Finder's reach.
    private var host: String? { repo.flatMap { RemoteHost.of($0.path)?.host } }

    var body: some View {
        let measured = sizes.byRepo[repoId]
        VStack(spacing: 0) {
            header(measured)
            Divider()
            let failed = sizes.measuring.contains(repoId) ? nil : sizes.failed[repoId]
            LoadingPage(String(localized: "Measuring \(repo?.name ?? "")…"), until: measured != nil || failed != nil) {
                if let measured, !measured.items.isEmpty {
                    HStack(spacing: 0) {
                        DiskList(
                            app: app, items: measured.items, root: root, host: host, chosen: $chosen, remove: remove,
                            removing: removing
                        )
                        .frame(width: Self.listWidth)
                        Divider()
                        DiskMap(items: measured.items, root: root, chosen: $chosen).padding(Metrics.gap)
                    }
                } else if measured != nil {
                    EmptyState(String(localized: "Nothing to Measure"), symbol: "internaldrive") {
                        Text("The project’s folder isn’t there any more.")
                    } actions: {
                    }
                } else if let failed {
                    EmptyState(String(localized: "Couldn’t Measure"), symbol: "exclamationmark.triangle") {
                        Text(failed)
                    } actions: {
                        Button(String(localized: "Try Again")) { sizes.measure(repoId, app: app, again: true) }
                    }
                }
            }
        }
        .task(id: repoId) { sizes.measure(repoId, app: app) }
        .onChange(of: measured?.at, initial: true) {
            // At first, what Clean would take is chosen. After a new measure, parts that are gone are no longer chosen.
            let items = measured?.items ?? []
            chosen = chosen.isEmpty ? Set(items.toClean.map(\.path)) : chosen.intersection(items.map(\.path))
        }
    }

    private func header(_ measured: DiskSizes.Measured?) -> some View {
        ContentBar {
            Text(repo?.name ?? "").font(.ui(TextSize.body, weight: .semibold)).layoutPriority(1)
            if let measured {
                Text("measured \(measured.at.formatted(.relative(presentation: .named)))")
                    .font(.ui(TextSize.caption)).monospacedDigit().foregroundStyle(.secondary)
            }
            Spacer()
            // While it measures, the spinner stands in the button's room, so the bar doesn't move.
            let measuring = sizes.measuring.contains(repoId)
            Button(String(localized: "Measure Again")) { sizes.measure(repoId, app: app, again: true) }
                .opacity(measuring ? 0 : 1).disabled(measuring)
                .overlay { if measuring { SpinnerView() } }
        }
    }

    private func remove() {
        guard let items = sizes.byRepo[repoId]?.items else { return }
        let picked = items.filter { chosen.contains($0.path) }, paths = picked.map(\.path)
        let cleans = DiskList.cleans(picked, host: host)
        removing = true
        Task {
            defer { removing = false }
            let answer =
                cleans
                ? await app.call(RepoDiskClean(id: repoId, paths: paths))
                : await app.call(RepoDiskTrash(id: repoId, paths: paths))
            guard let result = answer else { return }
            let gone = items.filter { result.removed.contains($0.path) }, size = DiskNames.size(gone.bytes)
            let what = gone.count == 1 ? gone.first.map { DiskNames.name($0, root: root) } : nil
            if let why = result.kept.values.first {
                Banner.show(
                    cleans
                        ? String(localized: "Cleaned \(gone.count), kept \(result.kept.count): \(why)")
                        : String(localized: "Moved \(gone.count), kept \(result.kept.count): \(why)"), style: .error)
            } else if cleans {
                Banner.show(DiskNames.cleaned(gone, inUse: items.count { $0.isTrash() && $0.inUse == true }))
            } else {
                Banner.show(DiskNames.moved(what, count: gone.count, size: size, host: host))
            }
            chosen.subtract(result.removed)
            sizes.measure(repoId, app: app, again: true)
        }
    }
}

/// The list beside the map: the total, then the parts by group with a checkbox on each part that can go, and the
/// button that cleans or moves the chosen ones. Over the button is the choice of cleaning by itself, which holds for
/// every project on this Mac.
struct DiskList: View {
    private static let afterDays = [0, 3, 7, 30]
    let app: AppModel
    /// `host` is a remote project's host, where its parts are and where they are moved aside. It is nil on this Mac.
    let items: [RepoDiskUsage.Item], root: String, host: String?
    @Binding var chosen: Set<String>
    let remove: () -> Void, removing: Bool

    /// Whether the button cleans the `picked` parts rather than moving them to the Trash: when all of them are trash,
    /// on this Mac.
    static func cleans(_ picked: [RepoDiskUsage.Item], host: String?) -> Bool {
        host == nil && !picked.isEmpty && picked.allSatisfy { $0.cleans() }
    }

    var body: some View {
        let picked = items.filter { chosen.contains($0.path) }
        VStack(alignment: .leading, spacing: 0) {
            summary.padding(Metrics.inset)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(DiskGroup.allCases, id: \.self) { group in
                        let these = items.of(group)
                        if !these.isEmpty {
                            HStack(spacing: Metrics.gap) {
                                // The group's fill from the map, shaped like the footer's bar, because a square would
                                // read as a checkbox.
                                DiskFill(group: group).frame(
                                    width: Metrics.iconSmall + Metrics.gap, height: Metrics.gap
                                )
                                .clipShape(Capsule())
                                Text(group.title)
                                Spacer()
                                Text(DiskNames.size(these.bytes)).monospacedDigit()
                            }
                            .sectionTitle()
                            // As `SectionHeading`: on the row's bottom, 4 pt over it, its words at the rows' 12.
                            .padding(.horizontal, Metrics.gap).padding(.bottom, 4)
                            .frame(height: TextSize.of(Metrics.rowSection), alignment: .bottom)
                            ForEach(these, id: \.path) {
                                DiskRow(item: $0, root: root, local: host == nil, chosen: $chosen)
                            }
                        }
                    }
                }
                .padding(.horizontal, Metrics.gap)
            }
            if host == nil {
                Divider()
                byItself
            }
            Divider()
            HStack(spacing: Metrics.gapWide) {
                Text(
                    picked.isEmpty
                        ? String(localized: "Nothing chosen")
                        : String(localized: "\(DiskNames.size(picked.bytes)) chosen")
                )
                .font(.ui(TextSize.caption)).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button(
                    Self.cleans(picked, host: host)
                        ? DiskNames.clean(count: picked.count) : DiskNames.move(count: picked.count, host: host),
                    action: remove
                )
                .buttonStyle(.borderedProminent).disabled(picked.isEmpty || removing)
                .help(host.map(DiskNames.aside) ?? "")
            }
            .padding(.horizontal, Metrics.inset).frame(height: TextSize.of(Metrics.contentBar))   // a foot's height
        }
    }

    private var byItself: some View {
        HStack(spacing: Metrics.gap) {
            Text("Clean by itself what’s unused for").foregroundStyle(.secondary)
            Spacer(minLength: Metrics.gap)
            Picker(
                String(localized: "Clean by itself what’s unused for"),
                selection: Binding(
                    get: { Int(app.settings[SettingKeys.cleanAfterDays]) },
                    set: { app.settings.set(SettingKeys.cleanAfterDays, Double($0)) })
            ) {
                ForEach(Self.afterDays, id: \.self) { Text(DiskNames.cleanAfter($0)).tag($0) }
            }
            .labelsHidden().pickerStyle(.menu).buttonStyle(.borderless).controlSize(.small).fixedSize()
            .help(String(localized: "Once a day, in every project on this Mac. Builds are deleted for good."))
        }
        .font(.ui(TextSize.caption))
        .padding(.horizontal, Metrics.inset).frame(height: TextSize.of(Metrics.contentBar))
    }

    private var summary: some View {
        let rebuilds = items.of(.rebuilds).bytes, check = items.of(.check).bytes
        return VStack(alignment: .leading, spacing: Metrics.gap) {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
                Text(DiskNames.size(items.bytes)).font(.ui(TextSize.title, weight: .semibold)).monospacedDigit()
                Text(DiskNames.place(host: host)).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
            }
            Text(DiskNames.summary(rebuilds: rebuilds, check: check))
                .font(.ui(TextSize.body)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A part's row: a checkbox when it can go, its name and what it is, and its size. Reveal in Finder appears under the
/// pointer.
struct DiskRow: View {
    /// `local` means the part is on this Mac, where the Finder can show it.
    let item: RepoDiskUsage.Item, root: String, local: Bool
    @Binding var chosen: Set<String>
    @State private var hovering = false

    var body: some View {
        let canGo = item.removable && !item.what.leftAlone
        let name = DiskNames.name(item, root: root), size = DiskNames.size(item.bytes)
        HStack(spacing: Metrics.gapWide) {
            // A part that can't go keeps the checkbox's room, hidden, so the names line up in one column. The label
            // isn't drawn (`labelsHidden`), but it is what VoiceOver calls the checkbox: the part's name and size.
            Toggle(
                [name, size].joined(separator: ", "),
                isOn: Binding(
                    get: { chosen.contains(item.path) },
                    set: { on in if on { chosen.insert(item.path) } else { chosen.remove(item.path) } })
            )
            .toggleStyle(.checkbox).labelsHidden().opacity(canGo ? 1 : 0).disabled(!canGo)
            VStack(alignment: .leading, spacing: Metrics.lineGap) {
                Text(name).font(.ui(TextSize.row)).lineLimit(1).truncationMode(.middle)
                Text(DiskNames.detail(item)).font(.ui(TextSize.caption)).foregroundStyle(.secondary).lineLimit(1)
            }
            .help([name, DiskNames.detail(item)].joined(separator: "\n"))   // a long name or chat title is cut
            Spacer(minLength: Metrics.gap)
            Text(size).font(.ui(TextSize.row)).monospacedDigit()
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
            } label: {
                Image(systemName: "folder")   // magnifyingglass is Find in Kelp
            }
            .buttonStyle(IconButtonStyle(String(localized: "Reveal in Finder")))
            .opacity(hovering && local ? 1 : 0).disabled(!local)
        }
        .padding(.horizontal, Metrics.gap).frame(minHeight: TextSize.of(Metrics.rowTwoLine))
        .rowPlate(hovered: hovering)
        .contentShape(Rectangle())
        .animation(.hover(hovering), value: hovering)   // the Reveal button comes and goes as the plate does
        .onHover { hovering = $0 }
    }
}
