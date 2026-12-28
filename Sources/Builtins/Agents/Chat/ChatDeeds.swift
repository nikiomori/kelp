import Core
import Foundation

extension ChatDeed {
    /// `deeds` as one line in Kelp's language.
    static func line(_ deeds: [ChatDeed]) -> String {
        let words = deeds.map(\.words).joined(separator: ", ")
        return words.prefix(1).localizedUppercase + words.dropFirst()
    }

    private var words: String {
        let names = names?.joined(separator: ", ") ?? ""
        return switch kind {
        case .searched: String(localized: "searched for \(count) patterns")
        case .read: String(localized: "read \(count) files")
        case .edited where !names.isEmpty: String(localized: "edited (files)", defaultValue: "edited \(names)")
        case .edited: String(localized: "edited \(count) files")
        case .ran: String(localized: "ran \(count) commands")
        case .artifacts: String(localized: "used \(count) artifacts")
        case .agents: String(localized: "started \(count) agents")
        case .tools: String(localized: "used \(count) tools")
        case .wants: String(localized: "wants to edit \(names)")
        case .wantsRun: String(localized: "wants to run \(count) commands")
        }
    }
}
