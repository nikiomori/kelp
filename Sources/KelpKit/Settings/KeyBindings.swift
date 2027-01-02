import AppKit
import Core
import DesignKit
import SwiftUI
import WorkbenchKit

/// The one place a `KeySpec`'s modifiers meet AppKit's flags (menu items, key events).
extension KeySpec.Modifiers {
    private static let appKit: [(Self, NSEvent.ModifierFlags)] = [
        (.control, .control), (.option, .option), (.shift, .shift), (.command, .command)
    ]
    /// The shortcut modifiers among `flags`; caps lock, fn and the like are dropped.
    init(_ flags: NSEvent.ModifierFlags) { self.init(Self.appKit.filter { flags.contains($0.1) }.map(\.0)) }
    @_spi(Window) public var flags: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(Self.appKit.filter { contains($0.0) }.map(\.1))
    }
}

/// Settings › Keyboard, where any menu command's shortcut is set by pressing it. The menu is built with Kelp's
/// defaults, and then the overrides in settings.json are laid over it: `"keys": {"editor.saveAll": "opt+cmd+s"}` (""
/// means none). Kelp's commands are named by their id, and the menu's other items (Copy, Minimize, the agents in New
/// Tab) by their English path.
@MainActor
@_spi(Window) public enum KeyBindings {
    struct Entry: Identifiable {
        let id: String
        let menu: String
        let title: String
        var key: KeySpec?
        let defaultKey: KeySpec?
    }

    /// Each item's default, recorded every time the menu is built (always with the defaults).
    private static var defaults: [String: KeySpec?] = [:]
    private static let mask: NSEvent.ModifierFlags = [.command, .shift, .option, .control]

    /// The shortcuts settings.json sets, by item. One Kelp can't read (`unreadable`) is left out, so the item keeps
    /// its own.
    package static func overrides(_ settings: SettingsStore) -> [String: String] {
        written(settings).filter { $0.value.isEmpty || KeySpec.readable($0.value) }
    }
    /// The shortcuts in settings.json Kelp can't read ("cmd+sihft+k"), as written there.
    static func unreadable(_ settings: SettingsStore) -> [String] {
        written(settings).values.filter { !$0.isEmpty && !KeySpec.readable($0) }.sorted()
    }
    private static func written(_ settings: SettingsStore) -> [String: String] {
        guard case .object(let keys)? = settings[SettingKeys.keys] else { return [:] }
        return keys.compactMapValues(\.string)
    }

    /// Names every item and applies the overrides. Runs while the titles are English.
    package static func apply(to menu: NSMenu, _ settings: SettingsStore) {
        let over = overrides(settings)
        for (item, path) in menu.leaves() {
            // An alternate (⌥ or ⌘ held) has its item's key, so it gets no shortcut of its own.
            guard let action = item.action, !item.isAlternate else { continue }
            // A command's item goes by the command id, the others by their English path ("Edit › Copy").
            let command = action == #selector(AppActions.runCommand(_:)),
                name = item.identifier?.rawValue ?? item.title
            // in English, so the id is the same in every language
            let id = command ? name : (path.map(\.title) + [item.title]).joined(separator: " › ")
            item.identifier = NSUserInterfaceItemIdentifier(id)
            defaults[id] =
                item.keyEquivalent.isEmpty
                ? KeySpec?.none : KeySpec(key: item.keyEquivalent, mods: .init(item.keyEquivalentModifierMask))
            guard let spec = over[id] else { continue }
            let shortcut = spec.isEmpty ? nil : KeySpec(spec)
            item.keyEquivalent = shortcut?.key ?? ""
            item.keyEquivalentModifierMask = shortcut?.mods.flags ?? []
        }
    }

    /// macOS's own app-menu commands (About, Hide, Hide Others, Show All, Quit), which System Settings › Keyboard
    /// rebinds.
    private static let systemActions: Set<Selector> = [
        #selector(NSApplication.orderFrontStandardAboutPanel(_:)), #selector(NSApplication.hide(_:)),
        #selector(NSApplication.hideOtherApplications(_:)), #selector(NSApplication.unhideAllApplications(_:)),
        #selector(NSApplication.terminate(_:))
    ]

    static func entries() -> [Entry] {
        (NSApp.mainMenu?.leaves() ?? []).compactMap { item, path in
            guard let id = item.identifier?.rawValue, defaults.keys.contains(id),
                !(item.action.map(systemActions.contains) ?? false)
            else { return nil }
            let key =
                item.keyEquivalent.isEmpty
                ? nil : KeySpec(key: item.keyEquivalent, mods: .init(item.keyEquivalentModifierMask))
            let menu = path.map { loc($0.identifier?.rawValue ?? $0.title) }.joined(separator: " › ")
            return Entry(id: id, menu: menu, title: item.title, key: key, defaultKey: defaults[id] ?? nil)
        }
    }

    static func matches(_ entry: Entry, _ query: String) -> Bool {
        let needle = query.lowercased()
        return needle.isEmpty
            || [entry.id, entry.menu, entry.title, entry.key.map(display) ?? ""].contains {
                $0.lowercased().contains(needle)
            }
    }

    /// Opens Settings › Keyboard on command `id`, recording its new keys (⌘↩ on a command in ⇧⌘P).
    static func edit(_ id: String, in app: AppModel) {
        app.settings.askedShortcut = id
        SettingsWindow.show(app, section: "keyboard", group: id)
    }

    /// Sets a command's shortcut. nil goes back to Kelp's default key, and a key with no key text means no shortcut.
    static func set(_ id: String, _ key: KeySpec?, in settings: SettingsStore) {
        var keys = written(settings)   // one Kelp can't read stays for its owner to mend
        if let key { keys[id] = key.key.isEmpty ? "" : key.description } else { keys[id] = nil }
        settings.set(SettingKeys.keys, keys.isEmpty ? nil : .object(keys.mapValues { .string($0) }))
    }

    /// Returns the shortcut as menus show it, such as "⇧⌘K".
    static func display(_ key: KeySpec) -> String {
        var text = ""
        if key.mods.contains(.control) { text += "⌃" }
        if key.mods.contains(.option) { text += "⌥" }
        if key.mods.contains(.shift) { text += "⇧" }
        if key.mods.contains(.command) { text += "⌘" }
        let named: [String: String] = [
            "\u{F700}": "↑", "\u{F701}": "↓", "\u{F702}": "←", "\u{F703}": "→", "\r": "↩", "\t": "⇥",
            " ": String(localized: "Space"),
            "\u{1b}": "esc", "\u{8}": "⌫", "\u{7f}": "⌫"   // Escape in words, as the design system names it
        ]
        return text + (named[key.key] ?? key.key.uppercased())
    }

    /// Returns what else answers to this combination: another of Kelp's commands, or macOS (which gets it first).
    static func conflict(_ key: KeySpec, keyCode: UInt16?, except id: String) -> String? {
        let norm = KeySpec(key: key.key.lowercased(), mods: key.mods)
        if let other = entries().first(where: {
            $0.id != id && $0.key.map { KeySpec(key: $0.key.lowercased(), mods: $0.mods) } == norm
        }) {
            let name = "\(other.menu) › \(other.title)"
            return String(localized: "Also the shortcut for \(name).")
        }
        if let code = keyCode, let name = system[SystemKey(code: code, mods: key.mods.flags.rawValue)] {
            return String(
                localized:
                    "macOS uses this for \(name), so Kelp won’t see it (System Settings › Keyboard › Keyboard Shortcuts)."
            )
        }
        return nil
    }

    struct SystemKey: Hashable {
        var code: UInt16
        var mods: UInt
    }
    /// The enabled shortcuts in System Settings › Keyboard Shortcuts (Spotlight, Mission Control, input sources…).
    static let system: [SystemKey: String] = {
        let names: [Int: String] = [
            7: String(localized: "moving focus to the menu bar"), 8: String(localized: "moving focus to the Dock"),
            9: String(localized: "moving focus to the active window"),
            27: String(localized: "moving focus to the next window"), 28: String(localized: "a screenshot"),
            29: String(localized: "a screenshot to the clipboard"),
            30: String(localized: "a screenshot of an area"),
            31: String(localized: "an area screenshot to the clipboard"),
            32: "Mission Control",
            33: String(localized: "application windows"), 36: String(localized: "Show Desktop"),
            52: String(localized: "Dock hiding"),
            60: String(localized: "the previous input source"),
            61: String(localized: "the next input source"), 64: "Spotlight",
            65: String(localized: "Finder search"), 79: String(localized: "moving a space left"),
            81: String(localized: "moving a space right"), 98: String(localized: "the Help menu"),
            160: "Launchpad", 175: String(localized: "Do Not Disturb"),
            184: String(localized: "screenshot options"), 190: String(localized: "Quick Note")
        ]
        guard let all = UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys")
        else { return [:] }
        var out: [SystemKey: String] = [:]
        for (id, value) in all {
            guard let hotKey = value as? [String: Any],
                (hotKey["enabled"] as? Bool) == true || (hotKey["enabled"] as? Int) == 1,
                let parameters = (hotKey["value"] as? [String: Any])?["parameters"] as? [Int], parameters.count == 3,
                parameters[1] != 65535
            else { continue }
            out[SystemKey(code: UInt16(parameters[1]), mods: UInt(parameters[2]) & mask.rawValue)] =
                names[Int(id) ?? -1] ?? String(localized: "a system shortcut")
        }
        return out
    }()
}

/// The Keyboard page, listing every command with its shortcut, which you click to record a new one. Menus start folded
/// except the first, and what you changed is listed above them. Settings' own search lists what it finds by menu
/// (`query`), so the page has no second search field.
struct KeyboardSettings: View {
    var query = ""
    @Environment(AppModel.self) private var app
    @State private var entries: [KeyBindings.Entry] = []
    @State private var recording: String?
    @State private var warning: [String: String] = [:]
    @State private var recorder: KeyRecorder?
    @State private var open: Set<String> = []

    var body: some View {
        Group {
            if query.isEmpty {
                page
            } else {
                ForEach(groups, id: \.0) { menu, items in
                    TitledSection(verbatim: "\(String(localized: "Keyboard")) › \(menu)") {
                        ForEach(items) { e in row(e) }
                    }
                }
            }
        }
        .onAppear {
            entries = KeyBindings.entries()
            // Open the first menu, so "click a shortcut" has shortcuts to click.
            if open.isEmpty, let first = entries.first?.menu { open = [first] }
            answer()
        }
        .onChange(of: app.settings.askedShortcut) { _, _ in answer() }
        .onDisappear { stop() }
    }

    @ViewBuilder private var page: some View {
        Section {
            LabeledContent {
                Button("Restore Defaults…") { restore() }.disabled(KeyBindings.overrides(app.settings).isEmpty)
            } label: {
                Text("Click a shortcut, then press the new keys.")
                Text("⌫ removes it, esc keeps it.").font(.ui(TextSize.caption)).foregroundStyle(.secondary)
            }
        }
        let changed = entries.filter { KeyBindings.overrides(app.settings)[$0.id] != nil }
        if !changed.isEmpty { TitledSection("Changed by you") { ForEach(changed) { e in row(e) } } }
        TitledSection("Menus") {
            ForEach(groups, id: \.0) { menu, items in
                fold(menu, count: items.count)
                if open.contains(menu) { ForEach(items) { e in row(e) } }
            }
        }
    }

    /// A menu's line, which folds its shortcuts under it. It is a row of the form's own height, because a
    /// DisclosureGroup in a grouped form made each folded menu half again as tall as a row.
    private func fold(_ menu: String, count: Int) -> some View {
        let shown = open.contains(menu)
        return Button {
            withAnimation(.fold) {
                if shown { open.remove(menu) } else { open.insert(menu) }
            }
        } label: {
            HStack(spacing: Metrics.gap) {
                Image(systemName: "chevron.right").font(.symbol(Metrics.iconTiny)).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(shown ? 90 : 0))
                Text(menu)
                Spacer()
                Text("\(count)").monospacedDigit().foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PointerButtonStyle(flush: true))
        .accessibilityValue(shown ? Text("Expanded") : Text("Collapsed"))
    }

    private func restore() {
        Task {
            guard
                await confirm(
                    String(localized: "Restore every shortcut to Kelp’s default?"),
                    detail: String(localized: "The shortcuts you set are lost."),
                    action: String(localized: "Restore Defaults"), destructive: true)
            else { return }
            withAnimation(Motion.reduced ? nil : .easeOut(duration: Motion.fast)) {
                app.settings.set(SettingKeys.keys, nil)
            }
            later()
        }
    }

    private var groups: [(String, [KeyBindings.Entry])] {
        let shown = entries.filter { KeyBindings.matches($0, query) }
        var order: [String] = [], by: [String: [KeyBindings.Entry]] = [:]
        for entry in shown {
            if by[entry.menu] == nil { order.append(entry.menu) }
            by[entry.menu, default: []].append(entry)
        }
        return order.map { ($0, by[$0] ?? []) }
    }

    /// Opens the menu of the command asked for and records its keys. The form scrolls to it (`settings.group`).
    private func answer() {
        guard let id = app.settings.askedShortcut else { return }
        app.settings.askedShortcut = nil
        guard let entry = entries.first(where: { $0.id == id }) else { return }
        open.insert(entry.menu)
        record(id)
    }

    @ViewBuilder private func row(_ entry: KeyBindings.Entry) -> some View {
        VStack(alignment: .leading, spacing: Metrics.lineGap) {
            HStack {
                Text(entry.title)
                Spacer()
                if KeyBindings.overrides(app.settings)[entry.id] != nil {
                    Button("Default") { change(entry.id, to: nil, shows: entry.defaultKey) }
                        .buttonStyle(.bordered)
                        .help(
                            entry.defaultKey.map { String(localized: "Kelp’s default: \(KeyBindings.display($0))") }
                                ?? String(localized: "Kelp’s default: none"))
                }
                // The keys show as text at the row's end, greying in under the pointer, and outlined while recording.
                // A grey plate on every row, the "—" ones too, made a column of empty boxes.
                Button {
                    record(entry.id)
                } label: {
                    Text(
                        recording == entry.id
                            ? String(localized: "Type shortcut…") : entry.key.map(KeyBindings.display) ?? "—"
                    ).monospacedDigit()
                }
                .buttonStyle(PointerButtonStyle())
                // Named by its action, with the keys as its value: by the keys alone, VoiceOver didn't say what for.
                .accessibilityLabel(entry.title)
                .accessibilityValue(
                    recording == entry.id
                        ? String(localized: "Type shortcut…")
                        : entry.key.map(KeyBindings.display) ?? String(localized: "None")
                )
                .overlay {
                    if recording == entry.id {
                        RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous).strokeBorder(
                            Color.accentColor)
                    }
                }
                .foregroundStyle(
                    recording == entry.id
                        ? Color.accentColor : entry.key == nil ? Color(nsColor: .tertiaryLabelColor) : .secondary)
            }
            if let message = warning[entry.id] {
                // A clash to know about, not something waiting for you: grey with the triangle, not orange.
                Label(message, systemImage: "exclamationmark.triangle").font(.ui(TextSize.caption)).foregroundStyle(
                    .secondary)
            }
        }
        .id(entry.id)   // where Settings scrolls when asked for the command (`KeyBindings.edit`)
    }

    /// Starts recording `id`'s keys. The row fades to "Type shortcut…" and back, as it does once a key is set.
    private func record(_ id: String) {
        withAnimation(Self.fade) {
            stop()
            recording = id
        }
        recorder = KeyRecorder(in: SettingsWindow.window, key: { ev in take(ev, for: id) }, ended: { stop() })
    }

    /// A key typed in Settings while `id` is recorded: Esc keeps the shortcut, ⌫ removes it, and a key with a
    /// modifier, or an F key, becomes it.
    private func take(_ ev: NSEvent, for id: String) {
        let mods = ev.modifierFlags.intersection([.command, .shift, .option, .control])
        let chars = ev.charactersIgnoringModifiers ?? ""
        switch ev.keyCode {
        case 53 where mods.isEmpty: stop()   // Esc keeps the shortcut
        case 51 where mods.isEmpty: change(id, to: .init(key: "", mods: []), shows: nil)   // ⌫ removes the shortcut
        default:
            let fKey = (0xF704...0xF70F).contains(chars.unicodeScalars.first?.value ?? 0)
            guard !mods.subtracting(.shift).isEmpty || fKey else {
                NSSound.beep()
                return
            }   // a plain letter would type, so it needs a modifier or an F key
            let key = KeySpec(
                key: mods.contains(.shift) && chars.count == 1 ? chars.uppercased() : chars, mods: .init(mods))
            change(id, to: key, shows: key, warning: KeyBindings.conflict(key, keyCode: ev.keyCode, except: id))
        }
    }

    private func stop() {
        recorder?.stop()
        recorder = nil
        withAnimation(Self.fade) { recording = nil }
    }
    private static var fade: Animation? { Motion.reduced ? nil : .easeOut(duration: Motion.fast) }

    /// Sets a shortcut and shows the key it `shows` on its row at once, fading from "Type shortcut…" (the menu is
    /// rebuilt a moment later, and until then the entries held the old key, which flashed back).
    private func change(_ id: String, to key: KeySpec?, shows: KeySpec?, warning message: String? = nil) {
        withAnimation(Self.fade) {
            KeyBindings.set(id, key, in: app.settings)
            warning[id] = message
            stop()
            if let i = entries.firstIndex(where: { $0.id == id }) { entries[i].key = shows }
        }
        later()
    }

    /// Reads the entries back a moment later, once the menu is rebuilt from the setting.
    private func later() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { entries = KeyBindings.entries() } }
}
