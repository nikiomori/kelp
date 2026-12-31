import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import UniformTypeIdentifiers

/// "What needs doing?" over the list. What is typed goes to the agent that manages the goals, with the pictures put
/// there, as in the chat with it.
struct NewGoal: View {
    @Bindable var field: OverviewField

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            SaidPictures(files: field.files) { [field] file in field.files.removeAll { $0 == file } }
            HStack(alignment: .bottom, spacing: Metrics.gapWide) {
                AddPictures(files: $field.files).frame(height: Metrics.sendButton)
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
        .takingPictures($field.files)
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

/// Where what needs doing is typed, kept while something else stands in the list's place. ↩ sends it.
@MainActor @Observable
final class OverviewField {
    @ObservationIgnored let prompt: StartPrompt
    @ObservationIgnored private var wantsFocus = false
    @ObservationIgnored var onSend: ((Said) -> Void)?
    /// True while what was typed is being handed over.
    @ObservationIgnored var sending = false
    var files: [String] = []
    private var isBlank = true
    var isEmpty: Bool { isBlank && files.isEmpty }
    var text: String {
        get { prompt.value }
        set { prompt.value = newValue }
    }

    init() {
        let hint = String(localized: "What needs doing?")
        prompt = StartPrompt(placeholder: hint, accessibilityLabel: hint, size: TextSize.reading)
        prompt.onChange = { [weak self] in self?.isBlank = $0.allSatisfy(\.isWhitespace) }
        prompt.onReturn = { [weak self] _ in self?.submit() }
        prompt.onPaste = { [weak self] board in Pictures.take(board) { self?.files += $0 } }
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
    func submit() { if !isEmpty { onSend?(Said(words: text, files: files)) } }
    /// Takes what is there out as it goes on its way, so it can't be sent twice.
    func take() {
        text = ""
        files = []
    }
    /// Puts back what didn't arrive, before what was typed since.
    func putBack(_ said: Said) {
        var now = Said(words: text, files: files)
        now.putBack(said)
        (text, files) = (now.words, now.files)
    }
}

/// The field beside the answers, for words and for pictures too where `files` has a place for them. ↩ sends it.
struct StageField: View {
    /// What it needs beside the buttons, however long the words in it are.
    private static let narrowest: CGFloat = 160
    let hint: String
    @Binding var words: String
    var files: Binding<[String]>?
    let send: () -> Void
    /// Hears when the user goes into the field and out of it.
    var typing: (Bool) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            if let files {
                SaidPictures(files: files.wrappedValue) { file in files.wrappedValue.removeAll { $0 == file } }
            }
            HStack(alignment: .bottom, spacing: Metrics.gapWide) {
                Host(hint: hint, words: $words, files: files, send: send, typing: typing)
                    .fixedSize(horizontal: false, vertical: true).frame(minHeight: Metrics.control)
                if let files { AddPictures(files: files) }
            }
        }
        .onDisappear { typing(false) }
        .padding(.leading, Metrics.inset).padding(.trailing, files == nil ? Metrics.inset : Metrics.gap)
        .padding(.vertical, Metrics.gapTight).frame(minHeight: TextSize.of(Metrics.rowMenu))
        .frame(minWidth: Self.narrowest, idealWidth: Self.narrowest, maxWidth: .infinity)
        .groupCard().takingPictures(files)
    }

    private struct Host: NSViewRepresentable {
        let hint: String
        @Binding var words: String
        let files: Binding<[String]>?
        let send: () -> Void, typing: (Bool) -> Void

        func makeNSView(context: Context) -> StartPrompt {
            let prompt = StartPrompt(placeholder: hint, accessibilityLabel: hint, size: TextSize.body)
            prompt.value = words
            return prompt
        }
        func updateNSView(_ prompt: StartPrompt, context: Context) {
            prompt.onChange = { if words != $0 { words = $0 } }
            prompt.onReturn = { _ in send() }
            prompt.onFocus = typing
            prompt.onPaste = files.map { files in { board in Pictures.take(board) { files.wrappedValue += $0 } } }
            if prompt.value != words { prompt.value = words }
        }
    }
}
extension StageField {
    init(hint: String, said: Binding<Said>, send: @escaping () -> Void, typing: @escaping (Bool) -> Void = { _ in }) {
        self.init(hint: hint, words: said.words, files: said.files, send: send, typing: typing)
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
    var body: some View {
        Button {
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

extension View {
    /// Takes pictures dropped here, in a field that has a place for them.
    fileprivate func takingPictures(_ files: Binding<[String]>?) -> some View {
        onDrop(of: files == nil ? [] : [.fileURL, .image], isTargeted: nil) { _ in
            guard let files else { return false }
            // What SwiftUI hands over is read off this board, which still has all of it.
            return Pictures.take(NSPasteboard(name: .drag)) { files.wrappedValue += $0 }
        }
    }
}
