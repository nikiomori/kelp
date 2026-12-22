import Core
import DesignKit
import KelpKit
import SwiftUI

/// The footer of the Files panel. It shows how much disk the workspace's project takes, and a click opens the Disk
/// Usage tab. Its word at the right cleans what is trash, and the footer shows how that goes and what it freed. It
/// measures when it shows and the last measure is old. A remote project is measured on its host, where the files above
/// it are read from. Without a project, the footer shows nothing.
struct DiskFoot: View {
    private static let barHeight: CGFloat = 6   // the disk's bar, under the words
    let app: AppModel, sizes: DiskSizes
    @State private var hovering = false
    @State private var onWord = false
    @State private var pressed = false
    /// Whether a measure of this Mac's disk has taken a second, after which its wait shows (the latency rule).
    @State private var slow = false
    /// When the footer last looked whether what cleaning by itself did is still news.
    @State private var looked = Date()

    var body: some View {
        let repoId = app.worktree(app.workbench.workspaceId)?.repoId
        let host = repoId.flatMap { app.repo($0) }.flatMap { RemoteHost.of($0.path)?.host }
        let measured = repoId.flatMap { sizes.byRepo[$0] }
        let measuring = repoId.map { sizes.measuring.contains($0) } ?? false
        // The footer shows once there's something to say: when a measure found something, or while measuring, which on
        // this Mac's own disk says so only after a second and on a host's at once.
        let shows = repoId != nil && (measured.map { !$0.items.isEmpty } ?? (measuring && (host != nil || slow)))
        VStack(spacing: 0) {
            if let repoId, shows {
                VStack(spacing: 0) {
                    Divider()
                    let cleaning = sizes.cleaning[repoId], items = cleaning?.items ?? measured?.items
                    let word = word(repoId, host: host)
                    let bar = items.map(DiskBar.shows) ?? false || word.state == .done
                    Button {
                        app.workbench.open("disk:\(repoId)")
                    } label: {
                        label(items, cleaning, bar: bar, host: host, word: word)
                    }
                    .buttonStyle(FootPress(pressed: $pressed))
                    .help(String(localized: "Show Disk Usage"))
                    .overlay {   // over the footer's own button, not in it: a button in a button gets no clicks
                        line {
                            Spacer(minLength: 0)
                            CleanWordView(
                                word: word, help: DiskNames.cleaning(items?.toClean ?? []),
                                clean: { sizes.cleanAll(repoId, app: app) }, hovering: $onWord)
                        } bar: {
                            if bar { Color.clear }
                        }
                    }
                    .pressDip(pressed)
                    .animation(Motion.reduced ? nil : .easeOut(duration: Motion.appear), value: bar)
                    .id(repoId)   // another project's word isn't this one's news
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: Motion.duration(Motion.appear)), value: shows)   // the footer fades in and out
        .task(id: repoId) { if let repoId { sizes.measure(repoId, app: app) } }
        .task(id: repoId.flatMap { sizes.byItself[$0]?.cleaned?.at }) {
            looked = Date()
            guard let at = repoId.flatMap({ sizes.byItself[$0]?.cleaned?.at }) else { return }
            let left = at.addingTimeInterval(AutoCleanNews.lasts).timeIntervalSinceNow
            guard left > 0, await patienceRanOut(after: left + 1) else { return }
            looked = Date()   // the news is over
        }
        .task(id: measuring) {
            slow = false
            guard measuring else { return }
            guard await patienceRanOut() else { return }
            slow = true
        }
    }

    /// What the word at the right says: how much can be cleaned, that it is being cleaned, what that freed, or what
    /// Kelp cleaned by itself since the user last looked.
    private func word(_ repoId: String, host: String?) -> CleanWord {
        if sizes.cleaning[repoId] != nil { return CleanWord(state: .working, words: String(localized: "Cleaning…")) }
        if let freed = sizes.freed[repoId] { return CleanWord(state: .done, words: freed.words) }
        let trash = host == nil ? sizes.byRepo[repoId]?.items.toClean.bytes ?? 0 : 0
        if trash > 0 {
            return CleanWord(state: .ready, words: String(localized: "Clean \(DiskNames.size(trash))"))
        }
        guard host == nil, let news = AutoCleanNews.of(repoId, sizes, app: app, now: max(looked, Date())) else {
            return CleanWord()
        }
        return CleanWord(state: .news, words: DiskNames.cleanedByItself(news))
    }

    /// The footer's line of words, and the bar under it. With no bar (one kind of space, or the first measure) the
    /// line sits in the middle of the same height, so the list above stays put.
    private func line(@ViewBuilder words: () -> some View, @ViewBuilder bar: () -> some View) -> some View {
        VStack(spacing: Metrics.gap) {
            HStack(spacing: Metrics.gapWide, content: words)
            bar().frame(height: Self.barHeight)
        }
        .font(.ui(TextSize.caption))
        .padding(.horizontal, Metrics.inset)
        .frame(height: TextSize.of(Metrics.rowTwoLine))
    }

    /// The size on one line, and the bar under it across the footer's width.
    private func label(
        _ items: [RepoDiskUsage.Item]?, _ cleaning: DiskCleaning?, bar: Bool, host: String?,
        word: CleanWord
    ) -> some View {
        let plate = hovering && !onWord
        return line {
            HStack(spacing: Metrics.gapWide) {
                if let items {
                    // The size stays whole in a narrow panel; what follows gives way and is cut at its end.
                    DiskTotal(items: items, cleaning: cleaning, drawn: cleaning?.emptied ?? 0)
                        .animation(EmptyingStripes.pen(cleaning?.unseen ?? 0), value: cleaning?.emptied)
                        .layoutPriority(1)
                    if let words = DiskNames.foot(items, host: host) {
                        Text(words).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                    }
                } else {
                    LoadingLine(String(localized: "Measuring disk use…"), size: TextSize.caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right").font(.symbol(Metrics.iconTiny)).foregroundStyle(.secondary)
                .opacity(plate && word.state == .none ? 1 : 0)
        } bar: {
            if bar, let items {
                DiskBar(items: items, emptied: cleaning?.emptied, step: cleaning?.unseen ?? 0)
            }
        }
        .background(Color(nsColor: plate ? .fillHover : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(Motion.reduced ? nil : .easeOut(duration: Motion.fast), value: plate)
    }
}

/// The size of the project. During a clean it drops as the pen passes each part that went, and only the digits that
/// change roll.
private struct DiskTotal: View, Animatable {
    let items: [RepoDiskUsage.Item], cleaning: DiskCleaning?
    var drawn: Double
    nonisolated var animatableData: Double {
        get { drawn }
        set { drawn = newValue }
    }

    var body: some View {
        let bytes = cleaning?.left(at: drawn) ?? items.bytes
        Text(DiskNames.size(bytes)).font(.ui(TextSize.caption, weight: .medium)).monospacedDigit()
            .contentTransition(.numericText(countsDown: true))
            .animation(Motion.reduced ? nil : .easeOut(duration: Motion.appear), value: bytes)
            .lineLimit(1).fixedSize()
    }
}

/// The footer's press: while held, the row darkens to `fillSelected` at once, as a held row does, under the hover
/// grey that fades in under the pointer, and it dips and springs back as a row does.
private struct FootPress: ButtonStyle {
    @Binding var pressed: Bool   // the word over the footer dips with it
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(Color(nsColor: configuration.isPressed ? .fillSelected : .clear))
            .onChange(of: configuration.isPressed) { pressed = configuration.isPressed }
    }
}
