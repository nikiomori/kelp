import AppKit
import DesignKit
import TestSupport
import Testing

@testable import AppTestKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// A squeezed chat's tab drops whole words from its title instead of cutting it with "…". Room is counted in letters
// here; the tab counts points.

@Test(
    arguments: [
        ("Notarize build", 34, "Notarize build"),
        ("Fix the sidebar resize flicker on Sonoma", 34, "sidebar resize flicker on Sonoma"),
        ("Fix the sidebar resize flicker on Sonoma", 20, "sidebar resize"),
        ("Fix the sidebar resize flicker on Sonoma", 12, "sidebar"),
        ("Review PR #412: This Mac server page", 34, "PR #412: This Mac server page"),
        ("Review PR #412: This Mac server page", 20, "PR #412"),
        ("Add retries to the Stripe webhook handler", 34, "retries to Stripe webhook handler"),
        ("Add retries to the Stripe webhook handler", 20, "retries to Stripe"),
        ("Add retries to the Stripe webhook handler", 12, "retries"),
        ("Sidebar fold review", 12, "Sidebar fold"),
        ("Release notes for 0.25", 20, "Release notes"),
        ("Why does the TSan job time out?", 12, "Why does"),
        ("Почини мигание сайдбара при ресайзе", 34, "мигание сайдбара при ресайзе"),
        ("Почини мигание сайдбара при ресайзе", 20, "мигание сайдбара"),
        ("Добавь повторы для вебхуков Stripe", 20, "повторы для вебхуков"),
        ("Ревью PR #412: страница This Mac", 12, "PR #412"),
        ("Sidebar-Flackern beim Verkleinern beheben", 20, "Sidebar-Flackern"),
        // One word too wide stays for the field to cut, and Japanese keeps its words whatever the spaces.
        ("Supercalifragilistic", 12, "Supercalifragilistic"),
        ("サイドバーの ちらつきを 修正する 作業", 8, "サイドバーの ちらつきを 修正する 作業")
    ])
func aSqueezedTitleKeepsWholeWords(title: String, room: Int, shown: String) {
    #expect(TitleWords.short(title) { $0.count <= room } == shown)
}

/// A chat's tab squeezed to `room` points: what its title shows, the width it asks for, and what VoiceOver hears.
@MainActor private func squeezed(chat: Bool, room: CGFloat) -> (shown: String, fits: Bool, asks: CGFloat, said: String)
{
    let window = NSWindow(
        contentRect: .init(x: 0, y: 0, width: 600, height: 40), styleMask: [], backing: .buffered, defer: true)
    let tab = TabButton()
    window.contentView?.addSubview(tab)
    let item = TabStrip.Item(id: "a", title: wholeTitle, card: chat ? .agent("a") : nil)
    tab.set(item, selected: false, groupFocused: false)
    let asks = tab.title.intrinsicContentSize.width
    tab.title.setFrameSize(NSSize(width: room, height: 20))
    let shown = tab.title.stringValue
    let cell = tab.title.cell?.copy() as? NSCell
    cell?.stringValue = shown
    return (
        shown, (cell?.cellSize.width ?? .infinity) <= room, asks - tab.title.intrinsicContentSize.width,
        tab.accessibilityLabel() ?? ""
    )
}
private let wholeTitle = "Fix the sidebar resize flicker on Sonoma"

/// Squeezed, a chat's tab shows whole words of its title that fit, asks for its whole title's width until the strip
/// gives it less, and is heard whole; any other tab keeps its title for the field to cut with "…".
@MainActor
@Test(arguments: [(true, 110.0), (true, 60.0), (false, 110.0)])
func aSqueezedChatsTabShowsWords(chat: Bool, room: Double) {
    let tab = squeezed(chat: chat, room: room)
    let words = wholeTitle.split(separator: " ")
    #expect(tab.asks == 0 && tab.said.hasPrefix(wholeTitle))
    if chat {
        #expect(tab.fits && tab.shown.split(separator: " ").allSatisfy(words.contains) && tab.shown != wholeTitle)
    } else {
        #expect(tab.shown == wholeTitle)
    }
}

/// Fitting measures the title's shorter forms one after another, and a tab gives its title the font it has at every
/// update: only another font fits the words again.
@MainActor @Test func aTitleIsFittedAgainOnlyInAnotherFont() {
    final class Measured: WordsLabel {
        var times = 0
        override func width(of text: String, in font: NSFont? = nil) -> CGFloat {
            times += 1
            return super.width(of: text, in: font)
        }
    }
    let title = Measured(labelWithString: "")
    title.font = .ui(TextSize.row)
    title.setFrameSize(NSSize(width: 110, height: 20))
    title.showWords(wholeTitle)
    let fitted = title.times
    title.font = .ui(TextSize.row)
    #expect(fitted > 1 && title.times == fitted)
    title.font = .ui(TextSize.row, weight: .semibold)
    #expect(title.times > fitted)
}

/// Squeezed in a window on screen, the words that go fade and the rest slide, on pictures laid over the title, which
/// shows again once they're done. Widened, the words come back the same way.
@MainActor @Test func wordsThatGoFadeWhileTheRestSlide() async throws {
    guard !Motion.reduced else { return }
    let window = NSWindow(
        contentRect: .init(x: 0, y: 0, width: 600, height: 40), styleMask: [], backing: .buffered, defer: false)
    window.orderFront(nil)   // unseen: a test's windows are see-through
    defer { window.orderOut(nil) }
    let tab = TabButton()
    tab.translatesAutoresizingMaskIntoConstraints = false
    window.contentView?.addSubview(tab)
    let width = tab.widthAnchor.constraint(equalToConstant: 300)
    width.isActive = true
    tab.set(TabStrip.Item(id: "a", title: wholeTitle, card: .agent("a")), selected: false, groupFocused: false)
    let moving = { tab.title.superview?.layer?.sublayers?.first { $0.name == TabTitle.wordsMoving } }
    let words = { tab.title.stringValue.split(separator: " ").count }
    window.contentView?.layoutSubtreeIfNeeded()
    try await waitFor { moving() == nil }
    let wide = words()
    for room in [130.0, 300.0] {
        let shown = words()
        width.constant = room
        window.contentView?.layoutSubtreeIfNeeded()
        let pictures = try #require(moving())
        // Every word shown before or after has its picture: those that stay, go or come.
        #expect(tab.title.layer?.opacity == 0 && pictures.sublayers?.count == max(shown, words()))
        #expect(pictures.sublayers?.allSatisfy { $0.animation(forKey: "words") != nil } == true)
        try await waitFor { moving() == nil }
        #expect(tab.title.layer?.opacity == 1)
    }
    #expect(words() == wide)
}

/// A squeezed strip gives every title the same share, never less than its least width; a chat's title takes only its
/// longest form that fits, and what it leaves goes to the others. Titles that fit whole stay whole.
@MainActor
@Test(
    arguments: [
        // room, titles (least, whole, forms; nil = cut with "…"), what each gets
        (1000.0, [(30.0, 200.0, nil), (30.0, 100.0, nil)], [200.0, 100.0]),
        (200.0, [(30.0, 200.0, nil), (30.0, 200.0, nil)], [100.0, 100.0]),
        (200.0, [(30.0, 200.0, [200.0, 120.0, 60.0]), (30.0, 200.0, nil)], [60.0, 140.0]),
        (100.0, [(30.0, 200.0, [200.0, 40.0]), (30.0, 200.0, [200.0, 60.0])], [40.0, 60.0]),
        (40.0, [(30.0, 200.0, nil), (30.0, 200.0, nil)], [30.0, 30.0]),
        (100.0, [(50.0, 200.0, [200.0, 40.0]), (30.0, 200.0, nil)], [50.0, 50.0])   // a form under its least width
    ] as [(Double, [(Double, Double, [CGFloat]?)], [Double])])
func aSqueezedStripSharesItsRoom(room: Double, titles: [(Double, Double, [CGFloat]?)], gets: [Double]) {
    let needs = titles.map { TabStrip.Need(parts: 0, least: $0.0, whole: $0.1, span: 0...1000, forms: $0.2) }
    let given = TabStrip.share(needs, room: room)
    #expect(zip(given, gets).allSatisfy { abs($0 - $1) < 0.5 }, "\(given)")
}

/// A squeezed strip of chats has no empty room after a title: each chat's title is as wide as the words it shows, and
/// some show fewer words than their whole title.
@MainActor @Test func aSqueezedStripOfChatsLeavesNoGaps() {
    let names = [
        "Database query window views", "Analytics improvement ideas", "Agent activity animation in tab titles",
        "Side panel keyboard shortcuts", "View redesign with merge support", "MP4 animation effect"
    ]
    let strip = TabStrip()
    strip.set(names.map { TabStrip.Item(id: $0, title: $0, card: .agent($0)) }, selected: names[0])
    strip.frame = NSRect(x: 0, y: 0, width: 760, height: 40)
    strip.layoutSubtreeIfNeeded()
    let titles = strip.buttons.map(\.title)
    #expect(titles.contains { $0.stringValue != $0.whole })
    for title in titles {
        let words = title.width(of: title.stringValue, in: TabTitle.widest)
        #expect(title.frame.width <= words + 1, "\(title.stringValue): \(title.frame.width) for \(words)")
        #expect(title.whole?.hasPrefix(title.stringValue.split(separator: " ").first.map(String.init) ?? "-") == true)
    }
}

/// A strip of `count` chats, with the chat's own control at its end or without.
@MainActor private func stripOfChats(_ count: Int, control: Bool) -> TabStrip {
    let strip = TabStrip()
    if control {
        let language = TextButton("Russian", symbol: "translate") {}
        let wide = NSStackView(views: [language, CapsuleSegments(labels: ["Chat", "Terminal"], name: "Show As")])
        strip.control = TabControl(wide: wide, narrow: NSView(), setting: language)
        strip.setNewAgent(icon: .symbol("sparkle"), grey: nil, name: "Claude Code")
    }
    strip.set(
        (0..<count).map { TabStrip.Item(id: "\($0)", title: "Some longer chat title \($0)", card: .agent("\($0)")) },
        selected: "0")
    return strip
}

/// A strip of chats settles at every width, with the chat's own control at its end and without. Its tabs once asked for
/// more than they were given, so the chevron that lists them came and went on every pass, and the window froze.
@MainActor @Test(arguments: ["compact", "auto"], [false, true])
func aStripOfChatsSettlesAtEveryWidth(tabWidth: String, control: Bool) {
    let strip = stripOfChats(6, control: control)
    strip.tabWidth = tabWidth
    let unsettled = stride(from: 300.0, through: 1200, by: 1).filter { width in
        strip.setFrameSize(NSSize(width: width, height: 40))
        // By hand: a strip that never settles would hang the test. `measured` is nil after a pass that needs another.
        for pass in 0..<6 where pass == 0 || strip.measured == nil { strip.layout() }
        return strip.measured == nil
    }
    #expect(unsettled == [])
}

/// So does a strip whose width nothing holds but its own "+", as between panes that a third one squeezes, whatever width
/// it comes to and from which side. The chevron once made such a strip wider by its own room: then all tabs fitted and
/// it went, then they didn't and it came back, and the window froze.
@MainActor @Test(arguments: [(1, true), (2, false)])
func aStripThatNothingHoldsSettlesAtEveryWidth(tabs: Int, control: Bool) {
    let strip = stripOfChats(tabs, control: control)
    strip.canZoom = true
    func pass(_ width: CGFloat) {
        strip.setFrameSize(NSSize(width: width, height: 40))
        strip.layout()
    }
    pass(0)
    let least = strip.fittingSize.width
    var unsettled: [String] = []
    for width in stride(from: least, through: 400, by: 1) {
        for before in [least, 500] {
            pass(before)
            pass(width)
            // By hand, as above: the strip gets the width it asks for.
            var passes = 0, asks = strip.fittingSize.width
            while passes < 6, strip.measured == nil || abs(asks - strip.frame.width) > 0.5 {
                pass(asks)
                (passes, asks) = (passes + 1, strip.fittingSize.width)
            }
            if passes == 6 { unsettled.append("\(before) to \(width)") }
        }
    }
    #expect(unsettled == [])
}

/// A sidebar row shows a chat's name by whole words, like its tab, and a reused row that then shows anything else
/// shows its name as set, for the field to cut with "…".
@MainActor @Test func aSidebarRowShowsAChatsNameByWords() {
    let label = RowLabel(labelWithString: "")
    label.showWords(wholeTitle)
    label.setFrameSize(NSSize(width: label.width(of: "Fix the sidebar resize") + 2, height: 20))
    #expect(label.stringValue == "sidebar resize flicker" || label.stringValue == "sidebar resize")
    #expect(label.width(of: label.stringValue) <= label.frame.width)
    label.showWords(nil)
    label.stringValue = wholeTitle
    label.setFrameSize(NSSize(width: 60, height: 20))
    #expect(label.stringValue == wholeTitle)
}

/// The names come before the settings beside them: the words of the chosen tab's go first, then the new agent's button,
/// which "+" offers as well. Only then are the names cut.
@MainActor
@Test(arguments: [(400.0, 0), (399, 1), (350, 1), (349, 2), (100, 2)])
func settingsGiveTheNamesTheirRoom(room: Double, gone: Int) {
    let needs = [180.0, 180].map { TabStrip.Need(parts: 20, least: 30, whole: $0, span: 0...300, forms: nil) }
    #expect(TabStrip.settingsGone(needs, room: room, saves: (setting: 50, agent: 24)) == gone)
}

/// In the strip itself, pulled narrower and wider: whatever is left out comes back, and no name is cut before.
@MainActor @Test func aStripsSettingsGoBeforeItsNames() {
    let strip = TabStrip(), language = TextButton("Russian", symbol: "translate") {}
    strip.control = TabControl(wide: NSStackView(views: [language]), narrow: NSView(), setting: language)
    strip.setNewAgent(icon: .symbol("sparkle"), grey: nil, name: "Claude Code")
    strip.set(
        (0..<3).map { TabStrip.Item(id: "\($0)", title: "Tide tables \($0)", card: .agent("\($0)")) }, selected: "0")
    let widths = Array(stride(from: 900.0, through: 380, by: -4))
    var seen: [Int] = []
    for width in widths + widths.reversed() {
        strip.setFrameSize(NSSize(width: width, height: 40))
        for pass in 0..<6 where pass == 0 || strip.measured == nil { strip.layout() }
        strip.layoutSubtreeIfNeeded()
        let gone = language.isGlyph ? strip.newAgent.isHidden ? 2 : 1 : 0
        #expect(!strip.newAgent.isHidden || language.isGlyph, "\(width)")
        let isCut = strip.buttons.contains { $0.title.stringValue != $0.title.whole }
        #expect(!isCut || gone == 2, "\(width): a name is cut, \(gone) gone")
        if seen.last != gone { seen.append(gone) }
    }
    #expect(seen == [0, 1, 2, 1, 0])
}
