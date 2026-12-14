import Core
import DesignKit
import SwiftUI

/// A password's tag in its colour. Work, Test accounts and Private have one each, and the user's own are grey.
struct PasswordTag: View {
    let name: String
    var on = false

    static func title(_ name: String) -> String {
        switch name {
        case BrowserPasswords.Tag.work: String(localized: "Work")
        case BrowserPasswords.Tag.test: String(localized: "Test accounts")
        case BrowserPasswords.Tag.hidden: String(localized: "Private")
        default: name
        }
    }

    private var colors: (ink: NSColor, fill: NSColor) {
        switch name {
        case BrowserPasswords.Tag.work: (.textBlue, .fillTint(.systemBlue))
        case BrowserPasswords.Tag.test: (.textGreen, .fillTint(.systemGreen))
        case BrowserPasswords.Tag.hidden: (.textPink, .fillTint(.systemPink))
        default: (.labelColor, .fillSelected)
        }
    }

    var body: some View {
        TagShape(text: Self.title(name), ink: colors.ink, fill: colors.fill, on: on)
    }
}

/// A capsule with a word in it; `on` rings it in the word's colour.
struct TagShape: View {
    let text: String, ink: NSColor, fill: NSColor
    var on = false

    var body: some View {
        Text(verbatim: text).font(.ui(TextSize.caption)).lineLimit(1).fixedSize()
            .foregroundStyle(Color(nsColor: ink))
            .padding(.horizontal, Metrics.gapWide).padding(.vertical, Metrics.lineGap)
            .background(Color(nsColor: fill), in: Capsule())
            .overlay { if on { Capsule().strokeBorder(Color(nsColor: ink), lineWidth: Metrics.hairline) } }
    }
}

extension BrowserPasswords.Rule {
    /// As a tag's choice: "Ask me first".
    var title: String {
        switch self {
        case .use: String(localized: "Agents may use")
        case .ask: String(localized: "Ask me first")
        case .hidden: String(localized: "Agents don’t know")
        }
    }
    /// After "Agents" on a password's page: "ask you first".
    var said: String {
        switch self {
        case .use: String(localized: "use it without asking")
        case .ask: String(localized: "ask you first")
        case .hidden: String(localized: "don’t know it exists")
        }
    }
}
