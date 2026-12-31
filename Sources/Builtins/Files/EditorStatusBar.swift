import AppKit
import Core
import DesignKit
import KelpKit
import UniformTypeIdentifiers

/// The bar under a file, like Xcode's and BBEdit's: what kind of file it is, and for code where the cursor is and the
/// indentation the file uses. A file that isn't code has its `facts` there (a picture's size, a PDF's page) and its
/// `actions` (the zoom, Unpack). It names an encoding only when that isn't UTF-8, which every file edited here is in.
@MainActor
final class EditorStatusBar: NSView {
    private let place = NSTextField(labelWithString: "")
    /// "Wrap" while long lines wrap: a click turns it off.
    private let wrap = PointerButton()
    private var wrapping = false
    /// Reads "Restricted", as VS Code's Restricted Mode does, while the project isn't trusted to run its language
    /// server or formatter. The banner that asked about trust is long gone by then, but this label stays. A click
    /// offers Trust.
    private let restricted = PointerButton()
    /// Names the file's language servers, or says that none is installed. A click lists each server, with Restart and
    /// Install.
    private let servers = PointerButton()
    var onServers: ((NSView) -> Void)?
    /// Names the model that suggests code, or that suggestions are off or have no model (Suggestions). A click opens
    /// what it does today, or how to turn it on.
    private let suggestions = PointerButton()
    var onSuggestions: ((NSView) -> Void)?
    /// Reads "Read Only" while the text can't be changed.
    private let readOnly = NSTextField.label(
        String(localized: "Read Only"), font: .ui(TextSize.caption), color: .secondaryLabelColor)
    /// Names the encoding of a file that isn't UTF-8, after Read Only, which such a file is.
    private let encoding = NSTextField.label("", font: .ui(TextSize.caption), color: .secondaryLabelColor)
    /// What there is to say of a file that isn't code, after its kind: labels, or buttons where a click changes them.
    let facts = NSStackView()
    /// What can be done with a file that isn't code, at the bar's end, before the switch of its views (`show(modes:)`).
    let actions = NSStackView()
    private let bar = Bar.status([])
    private var row: NSStackView { bar.stack }
    var onTrust: (() -> Void)?
    /// Shows how many problems the file has. A click lists the problems of every open file.
    private let problems = PointerButton()
    /// The message of the problem under the cursor.
    private let problem = NSTextField.label("", font: .ui(TextSize.caption), color: .secondaryLabelColor)
    /// Says a definition is being looked for, once the lookup has taken over a second (`whileSlow`).
    private let finding = NSTextField.label(
        String(localized: "Finding the definition…"), font: .ui(TextSize.caption), color: .secondaryLabelColor)
    private var findingSince: Date?
    var onProblems: (() -> Void)? { didSet { problems.onClick = onProblems } }
    var onWrap: (() -> Void)? { didSet { wrap.onClick = onWrap } }
    /// The Wrap chip's tooltip, with Word Wrap's key. The file's tab sets it, because the tab has the app to ask.
    var wrapTip: String? { didSet { wrap.toolTip = wrapTip } }
    /// Shows the indentation in use. A click offers another one, or converts the file.
    private let indentButton = PointerButton()
    var indentMenu: (() -> NSMenu)?
    /// The right-click menu of editor options. The file's tab sets it, because the tab has the app to ask.
    var contextMenu: (() -> NSMenu)?
    override func menu(for event: NSEvent) -> NSMenu? { contextMenu?() }
    /// False in a Markdown preview and over a CSV's table, because there's no cursor to place, and how the source is
    /// indented or wrapped doesn't matter there.
    var editing = true {
        didSet {
            place.isHidden = !editing
            indentButton.isHidden = !editing || !readOnly.isHidden
            showWrap()
        }
    }
    /// A Markdown file written on its page wraps by rules of its own, so whether lines wrap isn't a choice there.
    var wrapsItself = false { didSet { showWrap() } }
    private func showWrap() { wrap.isHidden = !(editing && wrapping) || wrapsItself }

    /// `language` is the editor's id for the language it reads the file as (`CodeEditor.languageId`).
    init(url: URL, language: String = "plaintext") {
        super.init(frame: .zero)
        for button in [indentButton, wrap, restricted, servers, suggestions, problems] {
            button.font = .ui(TextSize.caption)
            button.padding = Metrics.gap
        }
        indentButton.onClick = { [weak self] in
            guard let self, let button = Optional(indentButton), let menu = indentMenu?() else { return }
            button.popUpMenuBelow(menu)
        }
        let kind = NSTextField(labelWithString: Self.kind(of: url, language: language))
        for label in [kind, place] {
            label.font = .ui(TextSize.caption)
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byTruncatingTail
        }
        place.font = .uiDigits(TextSize.caption)   // the line and column change as the caret moves: the row stays still
        kind.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        wrap.title = String(localized: "Wrap")
        wrap.isHidden = true
        restricted.title = String(localized: "Restricted")
        restricted.contentTintColor = .textOrange
        restricted.isHidden = true
        restricted.toolTip = String(
            localized: "Language servers and formatters don’t run in this project until you trust it")
        restricted.onClick = { [weak self] in self?.offerTrust() }
        servers.isHidden = true
        servers.onClick = { [weak self] in self.map { $0.onServers?($0.servers) } }
        suggestions.isHidden = true
        suggestions.onClick = { [weak self] in self.map { $0.onSuggestions?($0.suggestions) } }
        problems.isHidden = true
        problems.toolTip = String(localized: "Show Problems")
        problem.setContentCompressionResistancePriority(.init(100), for: .horizontal)
        finding.lineBreakMode = .byTruncatingTail
        finding.isHidden = true
        readOnly.isHidden = true
        encoding.isHidden = true
        bar.set(
            [kind, facts, place, readOnly, encoding, problems, problem, finding],
            [restricted, servers, suggestions, wrap, indentButton, actions])
        // The buttons' words have `padding` round them for the hover fill, so the gaps and the right edge take it off:
        // a button's word stands 8 pt from a label, as labels from each other, and the last word 12 pt from the edge.
        row.spacing = Metrics.gapWide - Metrics.gap
        for label in [kind, place] { row.setCustomSpacing(Metrics.gapWide, after: label) }
        for group in [facts, actions] {
            group.spacing = Metrics.gapWide
            group.isHidden = true
        }
        row.setCustomSpacing(Metrics.gapWide, after: facts)
        row.setCustomSpacing(Metrics.gap, after: problem)   // with the row's spacing round an empty problem: 8 pt
        row.edgeInsets.right = Metrics.inset - Metrics.gap
        pin(bar)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The kinds the system names by their standard ("Office Open XML spreadsheet"), or not at all.
    private static let named = [
        "docx": String(localized: "Word document"), "xlsx": String(localized: "Excel workbook"),
        "pptx": String(localized: "PowerPoint presentation"), "zst": String(localized: "Zstandard archive"),
        "tzst": String(localized: "Zstandard archive"), "zip": String(localized: "ZIP archive")
    ]

    /// Puts `views` after the file's kind; none hides them.
    func show(facts views: [NSView]) { fill(facts, views) }
    /// Puts `buttons` at the bar's end; none hides them.
    func show(actions buttons: [NSView]) { fill(actions, buttons) }
    private func fill(_ group: NSStackView, _ views: [NSView]) {
        group.setViews(views, in: .leading)
        group.isHidden = views.isEmpty
    }

    /// A fact as the bar's other words are, in digits that keep their room as they change.
    static func fact(_ text: String) -> NSTextField {
        NSTextField.label(text, font: .uiDigits(TextSize.caption), color: .secondaryLabelColor)
    }
    /// A button as the bar's others are. Its word has padding round it for the hover fill, which the bar's gaps allow
    /// for.
    static func button(_ title: String, tip: String? = nil, _ run: @escaping () -> Void) -> PointerButton {
        let button = PointerButton()
        button.title = title
        button.font = .uiDigits(TextSize.caption)
        button.padding = Metrics.gap
        button.toolTip = tip
        button.onClick = run
        return button
    }

    /// The file's kind: the system's name for its type, unless the system doesn't take the file for text (it takes a
    /// .ts file for an MPEG-2 Transport Stream, and go.mod for a MOD audio file). Then it's the name of the language
    /// the editor reads it as.
    static func kind(of url: URL, language: String = "plaintext") -> String {
        let type = UTType(filenameExtension: url.pathExtension)
        if type?.conforms(to: .text) != true, language != "plaintext" { return LanguageName.of(language) }
        let name = named[url.pathExtension.lowercased()] ?? type?.localizedDescription
        return name.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? url.pathExtension.uppercased()
    }

    func show(wrapping: Bool) {
        self.wrapping = wrapping
        showWrap()
    }

    /// The indentation says nothing about a text nobody types in.
    func show(readOnly on: Bool) {
        readOnly.isHidden = !on
        indentButton.isHidden = !editing || on
    }
    func show(encoding name: String?) {
        encoding.stringValue = name ?? ""
        encoding.isHidden = name == nil
        // Two labels stand further apart than a label and a button, which has padding of its own.
        row.setCustomSpacing(name == nil ? NSStackView.useDefaultSpacing : Metrics.gapWide, after: readOnly)
    }
    func show(restricted on: Bool) { restricted.isHidden = !on }
    func show(servers summary: ServerSummary?) {
        servers.isHidden = summary == nil
        servers.title = summary?.title ?? ""
        // Grey: "No Language Server" offers an install, and nothing waits on it (orange is for what waits on you).
        // Red when a server stopped, which the click's list restarts.
        let stopped = summary?.stopped ?? []
        servers.contentTintColor =
            !stopped.isEmpty ? .textRed : summary?.missing == true ? .secondaryLabelColor : nil
        servers.toolTip =
            stopped.isEmpty
            ? nil
            : String(
                localized: "\(stopped.joined(separator: ", ")) stopped. Click to see the servers, then Restart.")
    }
    func show(suggestions status: SuggestionStatus?) {
        suggestions.isHidden = status == nil
        suggestions.title = status?.text ?? ""
        suggestions.contentTintColor = status?.needsYou == true ? .textOrange : nil
    }
    /// Adds a Markdown file's Edit / Split / Preview control, last in the bar.
    func show(modes: NSControl) {
        modes.controlSize = .mini
        modes.font = .ui(TextSize.caption)   // the bar's own text size, like "Markdown" beside it
        row.addArrangedSubview(modes)
        row.edgeInsets.right = Metrics.inset   // it has no padding of its own

    }

    private func offerTrust() {
        let menu = NSMenu()
        menu.add(String(localized: "Trust This Project")) { [weak self] in self?.onTrust?() }
        restricted.popUpMenuBelow(menu)
    }

    func show(indent: Indentation) {
        indentButton.title =
            switch indent {
            case .tabs: String(localized: "Tab Indentation")
            case .spaces(let width): String(localized: "Spaces: \(width)")
            }
    }

    /// The count in two parts, each with its own symbol and colour, so warnings stay orange beside red errors.
    func show(errors: Int, warnings: Int) {
        problems.isHidden = errors + warnings == 0
        problems.attributedTitle = Self.problemCount(errors: errors, warnings: warnings)
        problems.setAccessibilityLabel(String(localized: "Errors: \(errors), Warnings: \(warnings)"))
    }

    static func problemCount(errors: Int, warnings: Int) -> NSAttributedString {
        let font = NSFont.uiDigits(TextSize.caption), out = NSMutableAttributedString()
        let parts = [(errors, "xmark.circle", NSColor.textRed), (warnings, "exclamationmark.triangle", .textOrange)]
        for (count, name, color) in parts where count > 0 {
            if out.length > 0 {
                out.addAttribute(.kern, value: Metrics.gap, range: NSRange(location: out.length - 1, length: 1))
            }
            let part = NSMutableAttributedString()
            if let symbol = NSImage.symbol(name).withSymbolConfiguration(.chrome(Metrics.iconSmall)) {
                let sign = NSTextAttachment()
                sign.image = symbol
                // On the digits' middle: an attachment stands on the baseline otherwise.
                sign.bounds = NSRect(
                    origin: NSPoint(x: 0, y: (font.capHeight - symbol.size.height) / 2), size: symbol.size)
                part.append(NSAttributedString(attachment: sign))
                part.addAttribute(.kern, value: Metrics.iconGap, range: NSRange(location: 0, length: 1))
            }
            part.append(NSAttributedString(string: "\(count)"))
            part.addAttributes([.font: font, .foregroundColor: color], range: NSRange(location: 0, length: part.length))
            out.append(part)
        }
        return out
    }

    func show(problem text: String?) { problem.stringValue = text ?? "" }

    /// Shows "Finding the definition…" (`whileSlow` calls it past a second).
    func showFinding() {
        findingSince = .now
        finding.fadeIn()
    }

    /// The definition's lookup is over: the line goes, once it has been up `LoadingView.held`.
    func found() async {
        guard let since = findingSince else { return }
        findingSince = nil
        let left = LoadingView.held - Date.now.timeIntervalSince(since)
        if left > 0 { do { try await Task.sleep(for: .seconds(left)) } catch { return } }
        if findingSince == nil { leaveFinding() }   // not when another lookup began meanwhile
    }

    /// The line fades out in two thirds of the time it took to come.
    private func leaveFinding() { finding.fadeOut(Motion.fast * 2 / 3) { self.findingSince != nil } }

    func show(cursor: (line: Int, column: Int)?) {
        place.stringValue =
            cursor.map { String(localized: "Line \(String($0.line)), Column \(String($0.column))") } ?? ""
    }
}

extension EditorStatusBar {
    /// The menu of editor options: wrapping, auto-save, format on save, and a link to Editor Settings.
    static func menu(_ app: AppModel, language: String?) -> NSMenu {
        let menu = NSMenu()
        menu.add(String(localized: "Wrap Long Lines")) { app.extensions.run("editor.toggleWordWrap") }.state =
            app.settings[SettingKeys.wordWrap, language: language] ? .on : .off
        menu.addToggle(SettingKeys.autoSave, app, title: String(localized: "Save Automatically"))
        menu.addToggle(SettingKeys.formatOnSave, app, title: String(localized: "Format on Save"))
        menu.addItem(.separator())
        menu.addSettingsLink(String(localized: "Editor Settings…"), section: "editor", app)
        return menu
    }
}
