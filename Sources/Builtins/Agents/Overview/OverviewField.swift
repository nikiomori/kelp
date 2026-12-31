import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import UniformTypeIdentifiers

/// The field at the foot of a conversation. What is typed goes to whom it is with, with the pictures put there.
struct NewGoal: View {
    @Bindable var field: OverviewField

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            SaidPictures(files: field.files) { [field] file in field.files.removeAll { $0 == file } }
            HStack(alignment: .bottom, spacing: Metrics.gapWide) {
                AddPictures(files: $field.files) { [field] in field.onClick?() }.frame(height: Metrics.sendButton)
                Host(field: field).fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: Metrics.sendButton)
                Button {
                    field.submit()
                } label: {
                    Image(systemName: "arrow.up")
                }
                .buttonStyle(RoundSendStyle()).help(String(localized: "Send"))
                .accessibilityLabel(String(localized: "Send")).disabled(field.isEmpty)
            }
        }
        .padding(.leading, Metrics.chatGap).padding([.vertical, .trailing], Metrics.gapWide)
        .background(
            Color(nsColor: .fillRest), in: RoundedRectangle(cornerRadius: Metrics.radiusXL, style: .continuous)
        )
        .onDrop(of: [.fileURL, .image], isTargeted: nil) { [field] _ in
            field.onClick?()
            // What SwiftUI hands over is read off this board, which still has all of it.
            return Pictures.take(NSPasteboard(name: .drag)) { field.files += $0 }
        }
    }

    private struct Host: NSViewRepresentable {
        let field: OverviewField
        func makeNSView(context: Context) -> StartPrompt { field.prompt }
        func updateNSView(_ view: StartPrompt, context: Context) {}
    }
}

/// Blue once there is something to send.
private struct RoundSendStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.symbol(Metrics.iconPoint))
            .foregroundStyle(enabled ? Color.white : .secondary)
            .frame(width: Metrics.sendButton, height: Metrics.sendButton)
            .background(enabled ? Color.accentColor : Color(nsColor: .fillSelected), in: Circle())
            .contentShape(Circle()).pressDip(configuration.isPressed)
    }
}

/// The one field of the page, which shows what was begun on the conversation that is open. ↩ sends it.
@MainActor @Observable
final class OverviewField {
    @ObservationIgnored let prompt: StartPrompt
    @ObservationIgnored private var wantsFocus = false
    @ObservationIgnored var onSend: (() -> Void)?
    /// Something was typed or a picture put there. It is told at once, so what is sent is what the field shows.
    @ObservationIgnored var onChange: (() -> Void)?
    /// The conversation whose words these are.
    @ObservationIgnored private(set) var page = OverviewPlace.Page.manager
    /// ↩ with nothing typed: it gives the answer that the page has ready.
    @ObservationIgnored var onBlank: (() -> Void)?
    /// The user clicked into it or began to add pictures, to write to whom the page shows.
    @ObservationIgnored var onClick: (() -> Void)?
    var files: [String] = [] { didSet { onChange?() } }
    private var words = "" { didSet { onChange?() } }
    var isEmpty: Bool { said.isBlank }
    var text: String {
        get { prompt.value }
        set { prompt.value = newValue }
    }
    var said: Said {
        get { Said(words: words, files: files) }
        set {
            if text != newValue.words { text = newValue.words }
            if files != newValue.files { files = newValue.files }
        }
    }
    /// Shows what was begun on `page`, and keeps what is typed from here on for it.
    func take(_ said: Said, on page: OverviewPlace.Page) { (self.page, self.said) = (page, said) }
    var hint: String {
        get { prompt.placeholder }
        set {
            prompt.placeholder = newValue
            prompt.setAccessibilityLabel(newValue)
        }
    }

    init() {
        let hint = String(localized: "What needs doing?")
        prompt = StartPrompt(placeholder: hint, accessibilityLabel: hint, size: TextSize.reading)
        prompt.onChange = { [weak self] in self?.words = $0 }
        prompt.onReturn = { [weak self] _ in
            guard let self, NSApp.currentEvent?.isHeldDown != true else { return }
            if isEmpty { onBlank?() } else { submit() }
        }
        prompt.onFocus = { [weak self] in
            if $0, NSApp.currentEvent?.type == .leftMouseDown { self?.onClick?() }
        }
        prompt.onPaste = { [weak self] board in
            let isTaken = Pictures.take(board) { self?.files += $0 }
            if isTaken { self?.onClick?() }
            return isTaken
        }
        prompt.onWindow = { [weak self] in
            guard let self, wantsFocus else { return }
            focus()
        }
    }

    /// Types here, at once or as soon as the page shows the field.
    func focus() {
        wantsFocus = prompt.window == nil
        prompt.focus()
    }
    func submit() { if !isEmpty { onSend?() } }
}

extension NSEvent {
    fileprivate var isHeldDown: Bool { type == .keyDown && isARepeat }
}

/// A field beside answers, for words alone. ↩ sends them.
struct StageField: View {
    /// What it needs beside the buttons, however long the words in it are.
    private static let narrowest: CGFloat = 160
    let hint: String
    @Binding var words: String
    let send: () -> Void

    var body: some View {
        Host(hint: hint, words: $words, send: send)
            .fixedSize(horizontal: false, vertical: true).frame(minHeight: Metrics.control)
            .padding(.horizontal, Metrics.inset).padding(.vertical, Metrics.gapTight)
            .frame(minHeight: TextSize.of(Metrics.rowMenu))
            .frame(minWidth: Self.narrowest, idealWidth: Self.narrowest, maxWidth: .infinity)
            .groupCard()
    }

    private struct Host: NSViewRepresentable {
        let hint: String
        @Binding var words: String
        let send: () -> Void

        func makeNSView(context: Context) -> StartPrompt {
            let prompt = StartPrompt(placeholder: hint, accessibilityLabel: hint, size: TextSize.body)
            prompt.value = words
            return prompt
        }
        func updateNSView(_ prompt: StartPrompt, context: Context) {
            prompt.onChange = { if words != $0 { words = $0 } }
            prompt.onReturn = { _ in send() }
            if prompt.value != words { prompt.value = words }
        }
    }
}

/// Pictures that go with what is said here.
@MainActor
enum Pictures {
    /// Takes the pictures off `board` and hands over their files, some of them only once another program has written
    /// them. False when there are none, so words go into the text.
    static func take(_ board: NSPasteboard, _ add: @escaping @MainActor ([String]) -> Void) -> Bool {
        if board.availableType(from: [.fileURL, .URL]) == nil,
            let promised = board.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver],
            !promised.isEmpty, let folder = Dropped.folder()
        {
            PaneView.receive(promised, folder) { file in if let file, isOne(file.path) { add([file.path]) } }
            return true
        }
        let files = Dropped(board, inTerminal: false).files.filter(isOne)
        if !files.isEmpty { add(files) }
        return !files.isEmpty
    }
    static func isOne(_ path: String) -> Bool { SentPictures.isOne(path) }

    static func choose() async -> [String] {
        let panel = NSOpenPanel()
        (panel.allowsMultipleSelection, panel.allowedContentTypes) = (true, [.image])
        return await runSheet(panel) == .OK ? panel.urls.map(\.path).filter(isOne) : []
    }
}

/// "+" in a field, which asks for pictures.
private struct AddPictures: View {
    @Binding var files: [String]
    /// The page is to stay while they are chosen.
    let begins: () -> Void
    var body: some View {
        Button {
            begins()
            Task { files += await Pictures.choose() }
        } label: {
            Image(systemName: "plus")
        }
        .buttonStyle(IconButtonStyle(String(localized: "Add Pictures…")))
    }
}

/// The pictures that go or went with what the user says. A click shows one large, and × takes one off that isn't sent
/// yet.
struct SaidPictures: View {
    private static let small = CGSize(width: Metrics.tileFile, height: Metrics.tileFile)
    let files: [String]
    var remove: ((String) -> Void)?
    var body: some View {
        if !files.isEmpty {
            PictureRows {
                ForEach(Array(files.enumerated()), id: \.offset) { _, file in
                    Button {
                        PathQuickLook.show(URL(fileURLWithPath: file))
                    } label: {
                        DraftPicture(path: file, room: remove == nil ? Metrics.smallPage : Self.small)
                            .clipShape(RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous))
                    }
                    .buttonStyle(PointerButtonStyle(flush: true))
                    .accessibilityLabel((file as NSString).lastPathComponent)
                    .overlay(alignment: .topTrailing) {
                        if let remove {
                            Button {
                                remove(file)
                            } label: {
                                Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, Color(nsColor: .systemGray))
                                    .font(.symbol(Metrics.appIcon))
                            }
                            .buttonStyle(PointerButtonStyle(flush: true))
                            .help(String(localized: "Remove"))
                            .accessibilityLabel(String(localized: "Remove \((file as NSString).lastPathComponent)"))
                            .offset(x: Metrics.gap, y: -Metrics.gap)
                        }
                    }
                }
            }
            .padding(.top, Metrics.gapTight)
        }
    }
}
