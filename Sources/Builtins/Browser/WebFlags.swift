// WebKit's own switches for its experiments, as Safari lists them in its feature flags.
import Core
import Foundation
import WebKit

/// The switches of the WebKit on this Mac. Apple has no public name for them (`WKPreferences._features`), and they come
/// and go with macOS: on a system without them the list is empty.
@MainActor
enum WebFlags {
    struct Flag: Identifiable {
        /// WebKit's own name, such as `CSSCornerShapeEnabled`.
        let id: String
        let name: String, detail: String, group: String, stage: String
        /// Whether it is on as WebKit comes.
        let usual: Bool
    }

    /// The ones that make a page draw without the graphics processor.
    static let graphics = [
        "AcceleratedDrawingEnabled", "AcceleratedCompositingEnabled", "CanvasUsesAcceleratedDrawing", "WebGLEnabled",
        "WebGPUEnabled", "UseGPUProcessForDOMRenderingEnabled", "UseGPUProcessForCanvasRenderingEnabled"
    ]
    static var canDrawWithoutGraphics: Bool { graphics.allSatisfy { features[$0] != nil } }

    private static let setter = NSSelectorFromString("_setEnabled:forFeature:")
    private static let features: [String: NSObject] = {
        let list = NSSelectorFromString("_features")
        guard WKPreferences.responds(to: list), WKPreferences.instancesRespond(to: setter) else { return [:] }
        let all = WKPreferences.perform(list)?.takeUnretainedValue() as? [NSObject] ?? []
        return Dictionary(all.compactMap { one in text(one, "key").map { ($0, one) } }) { first, _ in first }
    }()

    private static func text(_ feature: NSObject, _ key: String) -> String? {
        feature.responds(to: Selector((key))) ? feature.value(forKey: key) as? String : nil
    }
    private static func number(_ feature: NSObject, _ key: String) -> Int? {
        feature.responds(to: Selector((key))) ? (feature.value(forKey: key) as? NSNumber)?.intValue : nil
    }

    // WebKit's numbers for a feature's status and category, in its own words.
    private static let stages = [3: "Developer", 4: "Testable", 5: "Preview", 6: "Stable"]
    private static let groups = [
        (2, "CSS"), (9, "HTML"), (3, "DOM"), (4, "JavaScript"), (1, "Animation"), (5, "Media"), (6, "Networking"),
        (7, "Privacy"), (8, "Security"), (10, "Extensions"), (0, "Other")
    ]

    /// The ones Safari shows, group by group and by name.
    static let listed: [Flag] = {
        let flags = features.compactMap { key, feature -> Flag? in
            guard let stage = number(feature, "status").flatMap({ stages[$0] }) else { return nil }
            let category = number(feature, "category")
            return Flag(
                id: key, name: text(feature, "name") ?? key, detail: text(feature, "details") ?? "",
                group: groups.first { $0.0 == category }?.1 ?? "Other", stage: stage, usual: usual(feature))
        }
        let place = Dictionary(uniqueKeysWithValues: groups.enumerated().map { ($1.1, $0) })
        return flags.sorted {
            $0.group == $1.group
                ? $0.name.localizedStandardCompare($1.name) == .orderedAscending
                : place[$0.group] ?? 0 < place[$1.group] ?? 0
        }
    }()

    private static func usual(_ feature: NSObject) -> Bool { number(feature, "defaultValue") == 1 }

    /// Switches one on or off, or back to how it comes (nil).
    static func set(_ key: String, _ on: Bool?, on preferences: WKPreferences) {
        guard let feature = features[key], let method = preferences.method(for: setter) else { return }
        typealias Set = @convention(c) (NSObject, Selector, Bool, NSObject) -> Void
        unsafeBitCast(method, to: Set.self)(preferences, setter, on ?? usual(feature), feature)
    }

    /// The flag an agent means by `corner-shape`: WebKit's own name or the one the list shows, or a part only one has.
    static func find(_ typed: String) throws -> Flag {
        func bare(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        let word = bare(typed), all = listed
        if let exact = all.first(where: { bare($0.id) == word || bare($0.name) == word }) { return exact }
        let near = word.isEmpty ? [] : all.filter { bare($0.id).contains(word) || bare($0.name).contains(word) }
        if near.count == 1 { return near[0] }
        throw BrowserWords.Wrong(
            near.isEmpty
                ? "WebKit here has no flag \(typed)"
                : "\(near.count) flags match \(typed): " + near.prefix(8).map(\.id).joined(separator: ", "))
    }
}
