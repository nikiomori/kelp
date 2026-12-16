import AppKit
import DesignKit
import Testing

@testable import KelpKit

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
    #expect(TabTitleWords.short(title) { $0.count <= room } == shown)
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

/// Squeezed, a chat's tab shows whole words of its title that fit, still asks for its whole title's width (so the
/// strip doesn't shrink it further) and is heard whole; any other tab keeps its title for the field to cut with "…".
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
    let settle = { try await Task.sleep(for: .seconds(Motion.words + 0.4)) }
    window.contentView?.layoutSubtreeIfNeeded()
    try await settle()
    let wide = words()
    for room in [130.0, 300.0] {
        let shown = words()
        width.constant = room
        window.contentView?.layoutSubtreeIfNeeded()
        let pictures = try #require(moving())
        // Every word shown before or after has its picture: those that stay, go or come.
        #expect(tab.title.layer?.opacity == 0 && pictures.sublayers?.count == max(shown, words()))
        #expect(pictures.sublayers?.allSatisfy { $0.animation(forKey: "words") != nil } == true)
        try await settle()
        #expect(moving() == nil && tab.title.layer?.opacity == 1)
    }
    #expect(words() == wide)
}
