import AVFoundation
import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import WorkbenchKit

/// A message on the page: the user's in a bubble at the right, and anybody else's under their logo and name.
struct TalkMessage: View {
    let line: TalkLine, stage: Stage
    /// The goal whose tasks it names.
    var tree: TaskTree?

    var body: some View {
        if line.who == .user {
            TalkBubble(
                words: line.words, files: line.files, pictures: line.pictures,
                model: stage.place.reader.model(line.chat ?? "", stage.app))
        } else {
            TalkFrame(stage: stage, who: line.who, beside: beside, chat: line.chat, time: line.at) {
                if !line.words.isEmpty {
                    TalkWords(text: line.words, model: stage.place.reader.model(line.chat ?? "", stage.app))
                }
                SaidPictures(files: line.files)
                if let proof = line.proof { TalkProof(proof: proof, app: stage.app) }
                if !line.made.isEmpty { TalkMade(trees: line.made, stage: stage) }
            }
        }
    }

    private var beside: String? {
        if let to = line.to { return String(localized: "to \(stage.app.catalog.name(to))") }
        return line.task.flatMap { tree?[$0]?.title }
    }
}

/// The logo, the name, and what stands under it. A click on the name opens that agent's whole chat.
struct TalkFrame<Content: View>: View {
    let stage: Stage, who: TalkLine.Who
    var beside: String?, chat: String?, time: Date?
    /// Without its logo and name it goes on from the message over it.
    var hasHead = true
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(alignment: .top, spacing: Metrics.chatGap) {
            if hasHead {
                AgentLogo(app: stage.app, agent: agent, side: Metrics.talkLogo)
            } else {
                Color.clear.frame(width: TextSize.of(Metrics.talkLogo), height: 0)
            }
            VStack(alignment: .leading, spacing: Metrics.gapTight) {
                if hasHead { head }
                content()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var head: some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
            Button(action: open) {
                Text(verbatim: name).font(.ui(TextSize.heading, weight: .semibold)).foregroundStyle(ink)
            }
            .buttonStyle(PointerButtonStyle(flush: true)).disabled(session == nil)
            .help(session == nil ? "" : String(localized: "Open Chat"))
            if let beside {
                Text(verbatim: beside).font(.ui(TextSize.body)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: Metrics.gapWide)
            if let time {
                Text(verbatim: LimitStop.clock(time)).font(.ui(TextSize.body).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .frame(minHeight: TextSize.of(Metrics.talkLogo))   // the name stands in the logo's middle
    }

    private var agent: String {
        if case .agent(let id) = who { id } else { stage.managerAgent }
    }
    private var name: String { who == .manager ? String(localized: "Manager") : stage.app.catalog.name(agent) }
    private var ink: Color {
        who == .manager ? .primary : Color(nsColor: Self.ink(stage.app.catalog.color(agent)))
    }
    /// The agent's own colour as ink on a page, light or dark. One whose colour is a grey gets a blue of Kelp's.
    static func ink(_ hex: String?) -> NSColor {
        let own = hex.flatMap(NSColor.init(hex:))?.usingColorSpace(.sRGB)
        let color = own.flatMap { $0.saturationComponent > 0.3 ? $0 : nil } ?? .systemIndigo
        return .dynamic(
            light: color.blended(withFraction: 0.35, of: .black) ?? color,
            dark: color.blended(withFraction: own == color ? 0.2 : 0.45, of: .white) ?? color)
    }

    private var session: Session? { chat.flatMap(stage.app.session) }
    private func open() {
        guard let session else { return }
        Task { [app = stage.app] in await OverviewDesk.open(session, app) }
    }
}

/// What the user wrote. Of much of it only the start shows, until it is asked for.
struct TalkBubble: View {
    private static let most = 12   // lines
    private static let share: CGFloat = 0.78   // of the column, at the widest
    let words: String, files: [String], pictures: [ChatPicture], model: ChatModel
    @State private var isWhole = false

    var body: some View {
        let isLong = words.count(where: \.isNewline) >= Self.most || words.count > 900
        VStack(alignment: .trailing, spacing: Metrics.gapTight) {
            SaidPictures(files: files)
            if !pictures.isEmpty { ChatPictures(pictures: pictures, model: model) }
            if !words.isEmpty {
                VStack(alignment: .leading, spacing: Metrics.gap) {
                    Text(ChatWords.typed(words)).font(.chat(TextSize.talk)).lineSpacing(Metrics.readingGap)
                        .lineLimit(isLong && !isWhole ? Self.most : nil).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    if isLong {
                        Button(isWhole ? String(localized: "Show Less") : String(localized: "Show More")) {
                            isWhole.toggle()
                        }
                        .buttonStyle(PointerButtonStyle(flush: true)).font(.ui(TextSize.body))
                        .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, Metrics.pageTop).padding(.vertical, Metrics.radiusLG)
                .background(
                    Color(nsColor: .fillSelected),
                    in: RoundedRectangle(cornerRadius: Metrics.radiusTalk, style: .continuous))
            }
        }
        .containerRelative(Self.share).frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityElement(children: .contain).accessibilityLabel(String(localized: "You"))
    }
}

extension View {
    /// At most `share` of the width there is, at the right, and no wider than it needs.
    fileprivate func containerRelative(_ share: CGFloat) -> some View { ShareLayout(share: share) { self } }
}
private struct ShareLayout: Layout {
    let share: CGFloat
    private func size(_ width: CGFloat?, _ parts: Subviews) -> CGSize {
        let most = width.map { $0 * share }
        return parts.first?.sizeThatFits(.init(width: most, height: nil)) ?? .zero
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        size(proposal.width, subviews)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: .init(bounds.size))
    }
}

/// What an agent said, drawn as its chat draws it.
struct TalkWords: View {
    let text: String, model: ChatModel
    var body: some View {
        AnswerText(
            turn: "", blocks: ChatMarkdown.blocks(text), code: Color(nsColor: model.app.themes.codeInk), needle: "",
            model: model
        )
        .environment(\.answerScale, TextSize.talk / TextSize.reading)
    }
}

/// What somebody does now, or what stands still: its words in their colour, and for how long.
struct TalkNow: View {
    let words: String, color: Color
    var since: Date?
    var go: (() -> Void)?

    var body: some View {
        if let go { Button(action: go) { line }.buttonStyle(PointerButtonStyle(flush: true)) } else { line }
    }
    private var line: some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
            Text(verbatim: words).foregroundStyle(color)
            if let since {
                Text(verbatim: OverviewRow.span(since)).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .font(.chat(TextSize.talk)).multilineTextAlignment(.leading).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// The tasks the manager made of what was said, each with where it stands now. A goal is one row. A click opens its
/// conversation.
private struct TalkMade: View {
    let trees: [String], stage: Stage

    var body: some View {
        VStack(spacing: 0) {
            ForEach(stage.app.trees.filter { trees.contains($0.id) }.reversed()) { tree in
                let tasks = tree.tasks.filter { $0.state != .dropped }
                if tree.isList {
                    ForEach(tasks) { task in
                        let look = TaskLook(task, in: tree, stage)
                        row(task.agent(in: stage.app), task.title, tree.project(of: task), (look.words, look.color)) {
                            stage.place.show(.task(tree.id, task.id))
                        }
                    }
                } else {
                    let done = tasks.count { $0.state == .merged }
                    row(
                        stage.managerAgent, tree.name, tree.repoId,
                        (
                            String(localized: "\(done) of \(tasks.count) done"),
                            done == tasks.count ? .textGreen : .secondary
                        )
                    ) { stage.place.show(.goal(tree.id)) }
                }
            }
        }
        .padding(Metrics.gapTight).groupCard().padding(.top, Metrics.gapTight)
    }

    private func row(
        _ agent: String, _ name: String, _ project: String, _ state: (words: String, color: Color),
        _ go: @escaping () -> Void
    ) -> some View {
        RowButton(act: go) {
            HStack(spacing: Metrics.gapWide) {
                AgentLogo(app: stage.app, agent: agent)
                Text(verbatim: name).font(.ui(TextSize.reading, weight: .semibold)).lineLimit(1).layoutPriority(1)
                Text(verbatim: stage.app.repo(project)?.name ?? "").foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: Metrics.gapWide)
                Text(verbatim: state.words).foregroundStyle(state.color).fixedSize()
            }
            .font(.ui(TextSize.body)).padding(.horizontal, Metrics.gapWide)
            .frame(minHeight: TextSize.of(Metrics.rowCard)).contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
    }
}

/// How the work looks: before and after side by side, and under them its video. A click opens one in a tab.
private struct TalkProof: View {
    let proof: TreeProof, app: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.inset) {
            HStack(alignment: .top, spacing: Metrics.inset) {
                if let path = proof.before { picture(String(localized: "Before"), path) }
                if let path = proof.after { picture(String(localized: "After"), path) }
                if (proof.before == nil) != (proof.after == nil) {
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                }
            }
            if let path = proof.video { ProofVideo(path: path) { open(path) } }
        }
        .padding(.top, Metrics.gapTight).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func picture(_ name: String, _ path: String) -> some View {
        Button {
            open(path)
        } label: {
            VStack(alignment: .leading, spacing: Metrics.gap) {
                DraftPicture(path: path)
                Text(verbatim: name).font(.ui(TextSize.row)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle()).accessibilityElement(children: .combine)
        }
        .buttonStyle(PointerButtonStyle(flush: true))
    }
    private func open(_ path: String) { app.workbench.open(TabURI.file(path)) }
}

/// The first frame of a video with a play mark on it, and at its right how long it is.
struct ProofVideo: View {
    private static let play: CGFloat = 40
    let path: String, open: () -> Void
    @State private var frame: NSImage?
    @State private var length: String?

    var body: some View {
        Button(action: open) {
            HStack(spacing: Metrics.inset) {
                Group {
                    if let frame {
                        Image(nsImage: frame).resizable().scaledToFit()
                            .frame(maxWidth: frame.size.width)   // it was made no higher than it may be
                    } else {
                        Color(nsColor: .fillRest).frame(height: Metrics.chatPictureRow)
                    }
                }
                .overlay {
                    Image(systemName: "play.circle.fill").font(.symbol(Self.play))
                        .symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(Metrics.tabDim))
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: [String(localized: "Video"), length].compactMap(\.self).joined(separator: ", "))
                    .font(.ui(TextSize.row).monospacedDigit()).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle()).accessibilityElement(children: .combine)
        }
        .buttonStyle(PointerButtonStyle(flush: true))
        .task(id: path) {
            frame = await FirstPage.picture(
                of: path, in: CGSize(width: Metrics.chatPicture, height: Metrics.chatPicture))
            do {
                length = Self.clock(try await AVURLAsset(url: URL(fileURLWithPath: path)).load(.duration).seconds)
            } catch { length = nil }   // it says only that there is a video
        }
    }
    /// "0:12"
    static func clock(_ seconds: Double) -> String? {
        guard seconds.isFinite, seconds > 0 else { return nil }
        return Duration.seconds(seconds.rounded(.up)).formatted(.time(pattern: .minuteSecond))
    }
}
