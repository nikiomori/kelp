import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// What the key in the address field shows for a page: nothing, a grey key where a sign-in form has nothing saved, or
/// the number of accounts kept for the site.
enum KeyLook: Equatable {
    case none, empty, accounts(Int)

    init(accounts: Int, form: Bool) { self = accounts > 0 ? .accounts(accounts) : form ? .empty : .none }
}

/// What the key's card lists: the site's accounts, and whose page it is.
struct KeyCardModel {
    let site: String, entries: [BrowserPasswords.Entry]
    /// The agent whose page it is, by name; nil on the user's own page.
    let agent: String?

    /// Who made the account and when it was used, or on an agent's page what agents may do with it.
    func detail(_ entry: BrowserPasswords.Entry, names: (String?) -> String, now: Date = .now) -> String {
        if let maker = entry.maker {
            let made = String(localized: "\(names(maker.agent)) made it")
            return [made, agent == nil ? entry.purpose : nil].compactMap { $0 }.joined(separator: " · ")
        }
        let ago = RelativeDateTimeFormatter()
        ago.dateTimeStyle = .named   // "now", "yesterday"
        let used = entry.used.map { String(localized: "used \(ago.localizedString(for: $0, relativeTo: now))") }
        let second = agent == nil ? used : Self.said(entry.ruling).lowercased()
        return [String(localized: "Yours"), second].compactMap { $0 }.joined(separator: " · ")
    }

    /// What agents may do with a password, in the card's words.
    static func said(_ rule: BrowserPasswords.Rule) -> String {
        switch rule {
        case .use: String(localized: "Agents may use")
        case .ask: String(localized: "Agents ask first")
        case .hidden: String(localized: "Hidden from agents")
        }
    }

    /// How the card shows an account's rule: a menu when it is the user's to answer (the password asks), else the tag
    /// that says it, or nil when it is the rule of all passwords without a tag.
    enum RuleControl: Equatable { case choose(BrowserPasswords.Rule), tag(String?) }

    static func control(_ entry: BrowserPasswords.Entry) -> RuleControl {
        entry.rule == .ask ? .choose(entry.ruling) : .tag(entry.ruledBy)
    }
}

/// What the open card shows, read again as the passwords change.
@MainActor @Observable
final class KeyCardSource {
    var model: KeyCardModel
    init(_ model: KeyCardModel) { self.model = model }
}

/// The card under the key: the site's accounts, a click on one fills the form (on an agent's page, signs the agent in
/// with it), and on the user's page what agents may do with each.
struct KeyCardView: View {
    let source: KeyCardSource
    let names: (String?) -> String
    let pick: (BrowserPasswords.Entry) -> Void
    let rule: (BrowserPasswords.Entry, BrowserPasswords.Rule) -> Void
    let all: () -> Void
    @State private var hovered: BrowserPasswords.Login?
    private var model: KeyCardModel { source.model }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.lineGap) {
            HStack {
                Text(verbatim: model.site).font(.ui(TextSize.row, weight: .semibold)).lineLimit(1)
                Spacer(minLength: Metrics.gapWide)
                Text(verbatim: model.agent.map { String(localized: "\($0)’s page") } ?? count)
                    .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, Metrics.gapWide).frame(minHeight: TextSize.of(Metrics.rowSection))
            if model.entries.isEmpty {
                Text("No passwords saved for this site").foregroundStyle(.secondary)
                    .padding(.horizontal, Metrics.gapWide).frame(minHeight: TextSize.of(Metrics.rowSection))
            }
            ForEach(model.entries) { row($0) }
            Divider().padding(.horizontal, Metrics.gapWide).padding(.vertical, Metrics.gapTight)
            Button(action: all) {
                Text("All Passwords…").padding(.horizontal, Metrics.gapWide)
                    .frame(maxWidth: .infinity, minHeight: TextSize.of(Metrics.rowSection), alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .font(.ui(TextSize.row)).controlSize(.small)
        .frame(width: Metrics.popoverWidth)
        .padding(Metrics.rowPlateInset)
    }

    private var count: String { String(localized: "\(model.entries.count) accounts") }

    private func row(_ entry: BrowserPasswords.Entry) -> some View {
        HStack(spacing: Metrics.gapWide) {
            Image(nsImage: IconTile.site(entry.login.host, size: Metrics.control)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Metrics.lineGap) {
                Text(verbatim: entry.login.username).font(.ui(TextSize.row, weight: .medium))
                Text(verbatim: model.detail(entry, names: names)).font(.ui(TextSize.caption))
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: Metrics.gap)
            Group {
                if let agent = model.agent {
                    let label = String(localized: "Sign \(agent) In")
                    // The account used last is the one to pick, as it comes first in the list under a field.
                    if entry.id == model.entries.first?.id {
                        Button(label) { pick(entry) }.buttonStyle(.borderedProminent)
                    } else {
                        Button(label) { pick(entry) }.buttonStyle(BarButtonStyle())
                    }
                } else {
                    ruleControl(entry)
                }
            }
            .fixedSize().layoutPriority(1)
        }
        .padding(.horizontal, Metrics.gapWide)
        .frame(minHeight: TextSize.of(Metrics.rowTwoLine))
        .background(
            Color(nsColor: hovered == entry.login ? .fillHover : .clear),
            in: RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous)
        )
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? entry.login : hovered == entry.login ? nil : hovered }
        .onTapGesture { if model.agent == nil { pick(entry) } }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: model.agent == nil ? Text("Fill") : Text("Sign In")) { pick(entry) }
    }

    @ViewBuilder private func ruleControl(_ entry: BrowserPasswords.Entry) -> some View {
        switch KeyCardModel.control(entry) {
        case .choose(let now):
            Menu {
                ForEach(BrowserPasswords.Rule.allCases, id: \.self) { choice in
                    Toggle(
                        KeyCardModel.said(choice),
                        isOn: Binding(get: { now == choice }, set: { if $0 { rule(entry, choice) } }))
                }
            } label: {
                HStack(spacing: Metrics.gapTight) {
                    Text(verbatim: KeyCardModel.said(now))
                    Image(systemName: "chevron.up.chevron.down").imageScale(.small).foregroundStyle(.secondary)
                }
            }
            .menuStyle(.button).buttonStyle(BarButtonStyle()).menuIndicator(.hidden).pointerMenu()
            .accessibilityLabel(Text("What agents may do with it"))
        case .tag(let tag):
            Button(tag.map(PasswordTag.title) ?? KeyCardModel.said(entry.ruling), action: all)
                .buttonStyle(BarButtonStyle())
                .help(Text("Its tags say what agents may do: change them in Passwords"))
        }
    }
}
