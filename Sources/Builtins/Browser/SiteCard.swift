// The card under the site's icon in the address's plate: whether the way to the site is encrypted, what its pages get
// (SiteRules.swift) and what the site may do without asking, each changed in its place.
import AppKit
import DesignKit
import KelpKit
import SwiftUI
import WebKit

/// How a page came to this Mac.
enum PageWay: CaseIterable {
    case encrypted, unchecked, partly, onThisMac, open

    /// `trusted`: the user opened it though its certificate can't be checked. Nil for a page of no site.
    static func of(_ url: URL?, trusted: Bool, allSecure: Bool) -> PageWay? {
        switch url?.scheme?.lowercased() {
        case "https": trusted ? .unchecked : allSecure ? .encrypted : .partly
        case "http": url.map(BrowserTab.isLocal) == true ? .onThisMac : .open
        default: nil
        }
    }
    var isSafe: Bool { self == .encrypted || self == .onThisMac }
    var symbol: String { self == .onThisMac ? "desktopcomputer" : isSafe ? "lock" : "lock.open" }
    var words: String {
        switch self {
        case .encrypted: String(localized: "Encrypted, certificate valid")
        case .unchecked: String(localized: "Encrypted, certificate can’t be checked")
        case .partly: String(localized: "Parts of this page aren’t encrypted")
        case .onThisMac: String(localized: "A server on this Mac")
        case .open: String(localized: "Not encrypted")
        }
    }
}

enum SiteAnswer: CaseIterable {
    case ask, allow, never
    var name: String {
        switch self {
        case .ask: String(localized: "Ask")
        case .allow: String(localized: "Allow")
        case .never: String(localized: "Never")
        }
    }
}

/// What a site asks for.
enum SiteWish: CaseIterable {
    case capture, location, news, popups
    var name: String {
        switch self {
        case .capture: String(localized: "Camera and microphone")
        case .location: String(localized: "Location")
        case .news: String(localized: "Notifications")
        case .popups: String(localized: "Pop-ups")
        }
    }
    var symbol: String {
        switch self {
        case .capture: "video"
        case .location: "location"
        case .news: "bell"
        case .popups: "rectangle.on.rectangle"
        }
    }
    /// The words the lists have it by.
    fileprivate var things: [String] {
        switch self {
        case .capture: ["camera", "microphone"]
        case .location: ["location"]
        case .news: ["news"]
        case .popups: ["popups"]
        }
    }
}

extension BrowserTab {
    var way: PageWay? {
        guard failed == nil, let url = page.url else { return nil }
        let trusted = Self.trusted["\(url.host ?? ""):\(url.port ?? 443)"] != nil
        return .of(url, trusted: trusted, allSecure: web.hasOnlySecureContent)
    }

    /// What the page's site gets when it wants that. A private tab remembers nothing, and is always asked.
    func answer(_ wish: SiteWish) -> SiteAnswer {
        guard !isPrivate, let site = listed else { return .ask }
        func any(_ list: SiteList) -> Bool { wish.things.contains { list.has("\($0) \(site)", app) } }
        if wish == .news {
            return SiteList.news.has(site, app) ? .allow : SiteList.noNews.has(site, app) ? .never : .ask
        }
        return any(.never) ? .never : any(.capture) ? .allow : .ask
    }

    func set(_ wish: SiteWish, _ answer: SiteAnswer) {
        guard !isPrivate, let site = listed else { return }
        let entries = wish.things.map { "\($0) \(site)" }
        asked.refused.subtract(entries)
        if wish == .news {
            setNews(site, answer)
            // The page learns it as it loads. What was typed on it, or sent to it, isn't worth that.
            if answer == .allow, holds.typed.isEmpty, !holds.posted { web.reload() }
            return
        }
        for entry in entries {
            SiteList.capture.set(entry, answer == .allow, app)
            SiteList.never.set(entry, answer == .never, app)
        }
        guard wish == .capture, answer != .allow else { return }
        web.setCameraCaptureState(.none)
        web.setMicrophoneCaptureState(.none)
    }

    /// What the card has a line for: what this page could ask for. Where the user is only once that was answered.
    var wishes: [SiteWish] {
        guard !isPrivate, !agent, !agentAnswers else { return [] }
        return SiteWish.allCases.filter { wish in
            switch wish {
            case .capture: way != .open   // WebKit gives neither to a page without encryption
            case .location: answer(.location) != .ask
            case .news: home != nil && way != .open
            case .popups: home != nil
            }
        }
    }

    /// Under the button of a window the page tried to open by itself: that one now, or all of the site's from now on.
    func blockedMenu() -> NSMenu? {
        guard let window = asked.window?.absoluteString, let host = SiteIcons.site(window) else { return nil }
        let menu = NSMenu(), site = listed
        let open: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            placeBar.blocked.isHidden = true
            home?.open(window, from: self)
        }
        menu.add(String(localized: "Open \(host)"), open)
        guard !isPrivate, let site else { return menu }
        menu.add(String(localized: "Always Allow from \(Self.shown(site))")) { [weak self] in
            guard let self, listed == site else { return }   // the page may have gone to another site meanwhile
            set(.popups, .allow)
            open()
        }
        return menu
    }

    func showSiteCard() {
        guard let way, let site = listed, let icon = plate?.door else { return }
        weak var shown: NSPopover?
        let card = Popover.make(
            Popover.host(SiteCard(tab: self, site: site, way: way, wishes: wishes) { shown?.performClose(nil) }))
        shown = card
        card.show(relativeTo: .zero, of: icon, preferredEdge: .maxY)
    }
}

struct SiteCard: View {
    let tab: BrowserTab, site: String, way: PageWay, wishes: [SiteWish]
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            line(way.symbol, way.words).font(.ui(TextSize.row, weight: .medium))
                .foregroundStyle(way.isSafe ? Color.primary : .red)
                .padding(Metrics.inset)
            Divider()
            if !tab.rules.isEmpty || !wishes.isEmpty {
                VStack(spacing: 0) {
                    ForEach(tab.rules, id: \.self) { rule in
                        row(rule.symbol, rule.name, follows(rule), [true, false]) {
                            $0 ? String(localized: "On") : String(localized: "Off")
                        }
                    }
                    ForEach(wishes, id: \.self) { wish in
                        row(wish.symbol, wish.name, answer(to: wish), SiteAnswer.allCases, called: \.name)
                    }
                }
                .padding(.vertical, Metrics.gap)
                Divider()
            }
            Button("Clear Cookies and Data…") {
                close()
                tab.clearSiteData()
            }
            .padding(Metrics.inset)
        }
        .frame(width: Metrics.popoverWidth, alignment: .leading)
        .onChange(of: tab.listed) { close() }   // the lines are another site's now
    }

    private func line(_ symbol: String, _ words: String) -> some View {
        HStack(spacing: Metrics.gapWide) {
            Image(systemName: symbol).frame(width: Metrics.iconSlot)
            Text(verbatim: words)
        }
    }
    private func row<Answer: Hashable>(
        _ symbol: String, _ name: String, _ now: Binding<Answer>, _ all: [Answer], called: @escaping (Answer) -> String
    ) -> some View {
        HStack {
            line(symbol, name)
            Spacer()
            Menu {
                Picker(selection: now) {
                    ForEach(all, id: \.self) { Text(verbatim: called($0)) }
                } label: {
                    Text(verbatim: name)
                }
                .pickerStyle(.inline).labelsHidden()
            } label: {
                HStack(spacing: Metrics.gapTight) {
                    Text(verbatim: called(now.wrappedValue))
                    Image(systemName: "chevron.down").imageScale(.small)
                }
                .foregroundStyle(.secondary).contentShape(.rect)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(name).accessibilityValue(called(now.wrappedValue))
        }
        .font(.ui(TextSize.row))
        .padding(.horizontal, Metrics.inset)
        .frame(minHeight: TextSize.of(Metrics.rowSection))
    }
    /// Only for the card's own site: the page may have gone to another by the time of the click.
    func follows(_ rule: SiteRule) -> Binding<Bool> {
        Binding {
            tab.follows(rule)
        } set: {
            if tab.listed == site { tab.set(rule, $0) }
        }
    }
    func answer(to wish: SiteWish) -> Binding<SiteAnswer> {
        Binding {
            tab.answer(wish)
        } set: {
            if tab.listed == site { tab.set(wish, $0) }
        }
    }
}
