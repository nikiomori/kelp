import Core
import CorePasswords
import DesignKit
import SwiftUI

extension BrowserPasswords.Rule {
    /// As a choice where little else says what it is about, in Settings and the key's card: "Ask me first".
    var title: String {
        switch self {
        case .use: String(localized: "Agents may use")
        case .ask: String(localized: "Ask me first")
        case .hidden: String(localized: "Agents don’t know")
        }
    }
    /// Over the logins it holds for: "Agents ask you first".
    var heading: String { self == .ask ? String(localized: "Agents ask you first") : title }
    /// Beside "Agents" on a login's page: "May use it without asking".
    var choice: String {
        switch self {
        case .use: String(localized: "May use it without asking")
        case .ask: title
        case .hidden: String(localized: "Don’t know it exists")
        }
    }
}

/// What agents may do with a login, as the menu that changes it. `rule` is nil for several that differ.
struct RuleMenu: View {
    let rule: BrowserPasswords.Rule?, name: (BrowserPasswords.Rule) -> String
    let pick: (BrowserPasswords.Rule) -> Void

    var body: some View {
        MenuButton { menu in
            for choice in BrowserPasswords.Rule.allCases {
                menu.add(name(choice)) { pick(choice) }.state = rule == choice ? .on : .off
            }
        } label: {
            HStack(spacing: Metrics.gapTight) {
                Text(verbatim: now)
                Image(systemName: "chevron.down").imageScale(.small).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(BarButtonStyle())
        .accessibilityLabel(Text("What agents may do with it"))
        .accessibilityValue(Text(verbatim: now))
    }

    private var now: String { rule.map(name) ?? String(localized: "Mixed") }
}
