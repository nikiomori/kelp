// One setting's row, shaped by its spec, and the controls it's made of.
import AppKit
import Core
import DesignKit
import SwiftUI

/// One settings row, shaped by its spec, that reads and writes settings.json through the daemon. It is one line. The
/// title is the control's own label, so macOS sets it, keeps it left of the control and reads it out with the control.
/// The rest of the help is behind the row's ⓘ.
struct SettingRow: View {
    let spec: SettingSpec
    /// In search results, goes back to the row's section.
    var reveal: (() -> Void)?
    /// The value for this language's files, kept in its block.
    var language: String?
    /// Whether another row of its group has a tile: a row without one keeps the tile's room, so every title in the
    /// group starts in one column.
    var tiled: Bool
    /// Whether a link into Settings just opened this row (`SettingsLink`): it lights up for a moment.
    var lit = false
    @Environment(AppModel.self) var app
    var store: SettingsStore { app.settings }
    /// Whether the pointer is over the row, which turns its changed dot into Reset.
    @State private var hovering = false
    init(
        spec: SettingSpec, language: String? = nil, tiled: Bool = false, lit: Bool = false,
        reveal: (() -> Void)? = nil
    ) {
        self.spec = spec
        self.language = language
        self.tiled = tiled
        self.lit = lit
        self.reveal = reveal
    }

    /// Whether a group of `rows` lines its titles up after a tile's room (`tiled`).
    static func tiled(_ rows: [SettingSpec]) -> Bool { rows.contains { $0.icon != nil } }

    var body: some View {
        marked
        if spec.key == SettingKeys.language.key { RelaunchRow() }
    }

    private var marked: some View {
        control
            .onHover { hovering = $0 }
            // Only a row a link opened gets a plate, for a moment, taller than any control in it. Under the pointer a
            // changed row shows its Reset and no plate: a control's own grey ran into it.
            .padding(.horizontal, Metrics.gap).padding(.vertical, Metrics.gapTight)
            .rowPlate(hovered: false, selected: lit)
            .padding(.horizontal, -Metrics.gap).padding(.vertical, -Metrics.gapTight)
            .contextMenu {
                Button(reset) { put(nil) }.disabled(!changed)
                Button("Copy Key") {
                    copyText(spec.key)
                }
                if let reveal { Button("Show in Section", action: reveal) }
            }
    }

    private var title: some View {
        HStack(spacing: Metrics.gap) {
            if let icon = spec.icon {
                SettingsIcon(symbol: icon.symbol, tint: icon.tint)
            } else if tiled {
                Color.clear.frame(width: Metrics.iconMenu, height: Metrics.iconMenu).accessibilityHidden(true)
            }
            Text(loc(spec.title))
            if let help = spec.help ?? spec.description { HelpMark(text: loc(help)) }
            if changed { Self.changedMark(reset: hovering ? reset : nil, put: { put(nil) }) }
        }
    }

    /// A changed setting's mark: the grey dot, as StateDot is (in Settings the shape tells the state, and accent
    /// isn't for marks; hovering it or VoiceOver says what it means), and under the pointer Reset in its place
    /// (`reset`, its words), as a row's actions show at its end under the pointer. Reset is taller than the row's
    /// words, so it takes the dot's height and its square spills into the row's padding: the row grew under the
    /// pointer, and the rows under it moved.
    static func changedMark(reset: String?, put: @escaping () -> Void) -> some View {
        ZStack(alignment: .leading) {
            if let reset {
                Button(action: put) { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(IconButtonStyle(reset, size: .row))
            } else {
                let said = String(localized: "Changed from its default")
                DotIcon().help(said).accessibilityElement(children: .ignore).accessibilityLabel(said)
            }
        }
        .frame(height: TextSize.of(Metrics.dot))
    }

    @ViewBuilder private var control: some View {
        switch spec.type {
        case .boolean:
            Toggle(isOn: Binding(get: { bool() ?? false }, set: { put(.bool($0)) })) { title }
        case .number where spec.options?.isEmpty == false:
            // A number with options is a choice (minutes…), so it is a picker of those values, plus any value set by
            // hand in settings.json.
            let current = number() ?? 0
            let values: [Double] = (spec.options ?? []).compactMap { Double($0) }
            let shown: [Double] = values.contains(current) ? values : values + [current]
            Picker(selection: Binding<Double>(get: { current }, set: { put(number: $0) })) {
                ForEach(shown, id: \.self) { option in
                    Text(Self.label(spec.key, option == option.rounded() ? String(Int(option)) : String(option), app))
                        .tag(option)
                }
            } label: {
                title
            }
        case .number:
            // Bordered, with a stepper, because borderless in a grouped form the number read as a label.
            let value = Binding<Double>(get: { number() ?? 0 }, set: { put(number: spec.clamped($0)) })
            // The stepper keeps the number in bounds, and the field's help says what the bounds are, as macOS
            // panels do.
            centred(
                HStack(spacing: Metrics.gap) {
                    TextField("", value: value, format: .number).textFieldStyle(.roundedBorder).multilineTextAlignment(
                        .trailing
                    ).frame(width: Metrics.numberField)
                    Stepper("", value: value, in: spec.bounds ?? -.greatestFiniteMagnitude ... .greatestFiniteMagnitude)
                        .labelsHidden()
                }
                .help(
                    spec.bounds.map { String(localized: "From \(Int($0.lowerBound)) to \(Int($0.upperBound))") } ?? ""
                ))
        case .enum where spec.look == .pictures:
            let options = Self.shown(Self.options(spec), string() ?? "")
            let grid = PictureGrid(
                key: spec.key, name: loc(spec.title), options: options,
                selection: text,
                label: { Self.label(spec.key, $0, app) },
                beside: options.count <= PictureGrid.inRow ? AnyView(title) : nil)
            if grid.beside != nil {
                // Two or three choices sit beside the title, as a menu would, with the title at their top edge, in
                // the columns of the theme grid above.
                grid.padding(.vertical, Metrics.gapWide)
            } else {
                VStack(alignment: .leading, spacing: Metrics.gapWide) {
                    title
                    grid
                }
                .padding(.vertical, Metrics.lineGap)
            }
        case .enum where spec.look == .segments:
            // The segments sit beside the label, as a menu would, because a segmented picker of its own goes under a
            // two-line label.
            let options = Self.shown(Self.options(spec), string() ?? "")
            centred(
                Segments(
                    labels: options.map { Self.label(spec.key, $0, app) },
                    name: loc(spec.title),
                    selection: Binding(
                        get: { options.firstIndex(of: string() ?? "") ?? -1 },
                        set: { if options.indices.contains($0) { put(.string(options[$0])) } })
                ))
        case .enum:
            Picker(selection: text) {
                ForEach(Self.shown(Self.options(spec), string() ?? ""), id: \.self) {
                    Text(Self.label(spec.key, $0, app)).tag($0)
                }
            } label: {
                title
            }
        case .panels:
            InspectorPanelsRow(title: AnyView(title))
        case .theme:
            ThemeGallery(
                selection: Binding(get: { string() ?? "auto" }, set: { put(.string($0)) }),
                heading: AnyView(title))
        case .color:
            ColorPicker(
                selection: Binding(
                    get: { Color(hex: string() ?? "") ?? .accentColor },
                    set: { put(.string(NSColor($0).hexString)) })
            ) { title }
        case .font:
            // A plain picker, like the enum rows, because in a fixed-width frame it ended short of the other rows'
            // trailing edge.
            Picker(selection: text) {
                Text("Default").tag("")
                ForEach(Self.shown(Self.monospaced, string() ?? ""), id: \.self) { Text($0).tag($0) }
            } label: {
                title
            }
        case .string, .unknown:
            centred(
                SettingTextField(key: spec.key, language: language, placeholder: spec.placeholder.map(loc))
                    .settingFieldWidth())
        }
    }

    /// The title beside `control`, the two centred on each other. By baseline, the title rode high beside a number's
    /// stepper (taller than its field) and above a text field's text, and segments, which have no text baseline, hung
    /// under it.
    private func centred(_ control: some View) -> some View {
        LabeledContent {
            control.alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] }
        } label: {
            title.alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] }
        }
    }

    /// A string setting as a picker or a grid reads and writes it, "" while it's unset.
    private var text: Binding<String> { Binding(get: { string() ?? "" }, set: { put(.string($0)) }) }

    /// What puts the row back: its default, or for one language's files the value for all files.
    private var reset: String {
        language == nil ? String(localized: "Reset to Default") : String(localized: "Use the Value for All Files")
    }

    /// Returns what a picker lists: the choices, plus a value from outside them (set by hand in settings.json, or an
    /// agent that isn't installed), which would otherwise leave the picker blank.
    static func shown(_ options: [String], _ current: String) -> [String] {
        current.isEmpty || options.contains(current) ? options : options + [current]
    }

    /// Returns a setting's options. Choices that depend on what's installed are computed when shown
    /// (`SettingSpec.choices`).
    static func options(_ spec: SettingSpec) -> [String] {
        spec.choices?.options?() ?? spec.options ?? []
    }

    /// Returns an option value made readable. It uses the name the code declaring the setting gives (themes, agents:
    /// `SettingChoices`), else the label in its declaration (`SettingSpec.labels`), else the value capitalized. A
    /// label is data, as a title is, so it's looked up in the user's language when shown.
    static func label(_ key: String, _ value: String, _ app: AppModel, in bundle: Bundle = .main) -> String {
        let spec = app.extensions.specs[key]
        if let name = spec?.choices?.name { return name(value) }
        return loc(spec?.labels?[value] ?? value.prefix(1).uppercased() + value.dropFirst(), in: bundle)
    }

    /// The fonts to choose from for code: those with letters of one width. macOS is asked which they are, because
    /// making a font of every family to look at it held Settings › Terminal for 0.1 s.
    static let monospaced: [String] = {
        let trait = [NSFontDescriptor.TraitKey.symbolic: NSFontDescriptor.SymbolicTraits.monoSpace.rawValue]
        let faces = NSFontDescriptor(fontAttributes: [.traits: trait])
            .matchingFontDescriptors(withMandatoryKeys: [.traits])
        let fixed = Set(faces.compactMap { $0.object(forKey: .family) as? String })
        return NSFontManager.shared.availableFontFamilies.filter { family in
            family.contains("Mono") || family.contains("Code")
                || fixed.contains(family) && NSFont(name: family, size: 12)?.isFixedPitch == true
        }
    }()
}

/// A relaunch button for Language, which takes effect at launch. It shows once the setting differs from what this
/// launch read.
private struct RelaunchRow: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        if app.settings[SettingKeys.language] != SettingsWindow.language {
            LabeledContent("Kelp needs to reopen for this.") {
                Button("Relaunch") {
                    guard app.workbench.editedFiles.isEmpty else {
                        Banner.show(String(localized: "Save your files, then relaunch."))
                        return
                    }
                    NSApp.sendAction(#selector(AppActions.relaunch), to: nil, from: nil)
                }
            }
        }
    }
}

/// A text setting, saved when editing ends (`CommitField`).
private struct SettingTextField: View {
    let key: String
    var language: String?
    @Environment(AppModel.self) private var app
    private var store: SettingsStore { app.settings }
    var placeholder: String?
    init(key: String, language: String? = nil, placeholder: String? = nil) {
        self.key = key
        self.language = language
        self.placeholder = placeholder
    }

    var body: some View {
        CommitField(
            "", text: Binding(get: { store.string(key, language: language) ?? "" }, set: save),
            prompt: placeholder.map { Text($0) })
    }

    private func save(_ text: String) {
        if let language {
            store.setOwn(key, .string(text), language: language)
        } else {
            store.set(key, .string(text))
        }
    }
}

extension Color {
    init?(hex: String) {
        guard let color = NSColor(hex: hex) else { return nil }
        self.init(nsColor: color)
    }
}
