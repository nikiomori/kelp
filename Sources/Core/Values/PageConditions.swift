import Foundation

/// What a web page is tested under: its size, a slower processor, no network, no graphics acceleration, light or dark,
/// and the engine's own switches. They reach one tab and end with it. The card on a page's tab and `kelp browser set`
/// change the same ones.
public struct PageConditions: Equatable, Sendable {
    public struct Size: Equatable, Hashable, Sendable {
        public var width: Int, height: Int
        public init(_ width: Int, _ height: Int) {
            self.width = width
            self.height = height
        }
    }
    public enum Appearance: String, CaseIterable, Sendable { case light, dark }

    /// The page's size in CSS pixels, or nil while it fills the pane.
    public var size: Size?
    /// How many times slower the page's processor runs.
    public var slower = 1
    public var offline = false
    public var graphics = true
    /// Nil is the app's own appearance.
    public var appearance: Appearance?
    /// The engine's switches that aren't as they come, by the engine's name for each.
    public var flags: [String: Bool] = [:]

    public init() {}

    public static let slowest = 20

    /// Sets one condition from `kelp browser set name=value`.
    public mutating func set(_ name: String, _ value: String) throws {
        func pick<T>(_ choices: KeyValuePairs<String, T>) throws -> T {
            if let found = choices.first(where: { $0.key == value }) { return found.value }
            throw BrowserWords.Wrong("\(name) takes \(choices.map(\.key).joined(separator: ", "))")
        }
        switch name {
        case "size": size = try value == "pane" ? nil : Self.size(value)
        case "cpu":
            guard let times = Int(value), (1...Self.slowest).contains(times) else {
                throw BrowserWords.Wrong("cpu takes how many times slower, 1 to \(Self.slowest) (cpu=4)")
            }
            slower = times
        case "network": offline = try pick(["online": false, "offline": true])
        case "gpu": graphics = try pick(["on": true, "off": false])
        case "appearance": appearance = try pick(["light": .light, "dark": .dark, "default": nil])
        default:
            throw BrowserWords.Wrong(
                "No condition \(name): size, cpu, network, gpu, appearance, sound, flag.<name>")
        }
    }

    public static func size(_ typed: String) throws -> Size {
        let sides = typed.lowercased().split(whereSeparator: { $0 == "x" || $0 == "×" }).map { Int($0) ?? 0 }
        guard sides.count == 2, sides.allSatisfy((200...4000).contains) else {
            throw BrowserWords.Wrong("A size is WIDTHxHEIGHT, 200 to 4000 each (390x844)")
        }
        return Size(sides[0], sides[1])
    }

    /// The conditions as an agent reads them: `390×844, 4× slower, no graphics acceleration`. Nil when none is changed.
    public var said: String? {
        let parts = [
            size.map { "\($0.width)×\($0.height)" },
            slower > 1 ? "\(slower)× slower" : nil,
            offline ? "offline" : nil,
            graphics ? nil : "no graphics acceleration",
            appearance?.rawValue,
            flags.isEmpty
                ? nil
                : flags.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value ? "on" : "off")" }.joined(
                    separator: ", ")
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}
