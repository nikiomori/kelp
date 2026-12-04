/// A shortcut as commands, extension manifests and settings.json `keys` write it: "shift+cmd+k".
/// `key` is AppKit's key equivalent ("K" with shift, "\r", "\u{F700}" for up); the app maps `mods` to NSEvent's flags.
public struct KeySpec: Equatable, LosslessStringConvertible {
    public struct Modifiers: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let control = Self(rawValue: 1), option = Self(rawValue: 2), shift = Self(rawValue: 4),
            command = Self(rawValue: 8)
    }
    public var key: String
    public var mods: Modifiers

    public init(key: String, mods: Modifiers) {
        self.key = key
        self.mods = mods
    }

    /// Keys a spec writes by name.
    private static let named = [
        "up": "\u{F700}", "down": "\u{F701}", "left": "\u{F702}", "right": "\u{F703}", "return": "\r", "tab": "\t",
        "space": " ", "esc": "\u{1b}", "delete": "\u{8}", "plus": "+", "f2": "\u{F705}", "f8": "\u{F70B}",
        "f12": "\u{F70F}"
    ]
    private static let names = Dictionary(uniqueKeysWithValues: named.map { ($1, $0) }).merging(["\u{7f}": "delete"]) {
        $1
    }

    /// The words a spec writes modifiers with.
    private static let modifiers: [String: Modifiers] = [
        "cmd": .command, "command": .command, "shift": .shift, "opt": .option, "option": .option, "alt": .option,
        "ctrl": .control, "control": .control
    ]

    /// Reads "cmd+shift+k", with modifiers in any order ("command", "opt", "alt", "control" too). Returns nil without a
    /// key.
    public init?(_ s: String) {
        var mods: Modifiers = [], key = ""
        for part in s.lowercased().split(separator: "+").map(String.init) {
            if let mod = Self.modifiers[part] { mods.insert(mod) } else { key = Self.named[part] ?? part }
        }
        guard !key.isEmpty else { return nil }
        self.init(key: mods.contains(.shift) && key.count == 1 ? key.uppercased() : key, mods: mods)
    }

    /// Whether `s` reads as one shortcut: modifiers, then one key, last. "cmd+sihft+k" doesn't, though `init` would
    /// take it for ⌘K.
    public static func readable(_ s: String) -> Bool {
        let parts = s.lowercased().split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        guard let key = parts.last else { return false }
        return parts.dropLast().allSatisfy { modifiers[$0] != nil } && (named[key] != nil || key.count == 1)
    }

    /// Writes "shift+cmd+k", with modifiers in the order menus show them.
    public var description: String {
        let order: [(Modifiers, String)] = [(.control, "ctrl"), (.option, "opt"), (.shift, "shift"), (.command, "cmd")]
        return (order.filter { mods.contains($0.0) }.map(\.1) + [Self.names[key] ?? key.lowercased()]).joined(
            separator: "+")
    }
}
