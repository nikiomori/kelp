import AppKit
import Testing

@testable import AppTestKit
@testable import DesignKit

/// A menu in a card behaves as a menu: what can't be picked isn't, ⌥ puts an alternate in its item's place, a submenu
/// opens under its item, and an item's own keys pick it.
@MainActor @Test func aMenuInACardBehavesAsAMenu() throws {
    _ = NSApplication.shared   // menus turn their items on and off through it
    var ran: [String] = []
    let menu = NSMenu(), sub = NSMenu()
    menu.addItem(.sectionHeader(title: "Already Running"))
    menu.add("release", key: "r") { ran.append("release") }
    let stop = menu.add("Stop release", key: "r") { ran.append("stop") }
    stop.keyEquivalentModifierMask = [.command, .option]
    stop.isAlternate = true
    menu.addItem(.separator())
    sub.add("lint") { ran.append("lint") }
    menu.add("More", submenu: sub)
    menu.addItem(withTitle: "Nothing", action: nil, keyEquivalent: "")
    let card = MenuCard(menu), list = card.list
    list.picked = { NSApplication.shared.sendAction($0.action!, to: $0.target, from: $0) }

    #expect(list.rows.map(\.title) == ["Already Running", "release", "", "More", "Nothing"])
    for row in 0..<5 { #expect(list.tableView(list, shouldSelectRow: row) == [1, 3].contains(row)) }
    for row in [0, 1, 2, 4] { list.choose(row) }
    #expect(ran == ["release"])

    let short = list.height
    list.choose(3)
    #expect(list.rows.map(\.title) == ["Already Running", "release", "", "More", "lint", "Nothing"])
    #expect(list.height > short)
    list.choose(4)
    list.choose(3)
    #expect(ran == ["release", "lint"] && list.height == short)

    func key(_ type: NSEvent.EventType, _ held: NSEvent.ModifierFlags) throws -> NSEvent {
        let flags = type == .flagsChanged, typed = flags ? "" : "r"
        return try #require(
            NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: held, timestamp: 0, windowNumber: 0, context: nil,
                characters: typed, charactersIgnoringModifiers: typed, isARepeat: false, keyCode: flags ? 58 : 15))
    }
    #expect(list.performKeyEquivalent(with: try key(.keyDown, .command)))
    list.flagsChanged(with: try key(.flagsChanged, .option))
    #expect(list.rows.map(\.title) == ["Already Running", "Stop release", "", "More", "Nothing"])
    #expect(list.performKeyEquivalent(with: try key(.keyDown, [.command, .option])))
    #expect(ran == ["release", "lint", "release", "stop"])
    #expect(MenuCardCell.keys(stop) == "⌥⌘R")
}

/// A menu's delegate, as macOS talks to it: it fills the menu as it opens, and hears what is lit and when it's over.
@MainActor private final class Filler: NSObject, NSMenuDelegate {
    var heard: [String] = []
    let names: [String]
    init(_ names: [String]) { self.names = names }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for name in names { menu.add(name) {} }
    }
    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) { heard.append(item?.title ?? "none") }
    func menuDidClose(_ menu: NSMenu) { heard.append("closed") }
}

/// A menu and a menu in it are filled as they open, the inner one's rows a step in; the delegate hears each row lit.
@MainActor @Test func aCardsMenuIsFilledByItsDelegateAsItOpens() {
    let menu = NSMenu(), sub = NSMenu(), outer = Filler(["a", "b"]), inner = Filler(["c"])
    menu.delegate = outer
    sub.delegate = inner
    let list = MenuCard(menu).list
    #expect(list.rows.map(\.title) == ["a", "b"] && sub.items.isEmpty)
    list.selectRowIndexes([1], byExtendingSelection: false)
    list.deselectAll(nil)
    list.closed()
    #expect(outer.heard == ["b", "none", "closed"])

    let holder = NSMenu()
    holder.add("folder", submenu: sub)
    let nested = MenuCard(holder).list
    nested.choose(0)
    #expect(nested.rows.map(\.title) == ["folder", "c"] && nested.depth(sub.items[0]) == 1)
}

/// What macOS turns off in a menu is off in the card, and a badge stands where the keys do.
@MainActor @Test func aCardsItemsAreValidatedAndBadged() {
    _ = NSApplication.shared
    @MainActor final class Target: NSObject, NSMenuItemValidation {
        @objc func act() {}
        func validateMenuItem(_ item: NSMenuItem) -> Bool { item.title == "on" }
    }
    let menu = NSMenu(), target = Target()
    for title in ["on", "off"] {
        menu.addItem(withTitle: title, action: #selector(Target.act), keyEquivalent: "").target = target
    }
    menu.items[0].badge = NSMenuItemBadge(count: 3)
    let list = MenuCard(menu).list
    #expect(list.rows.map(MenuCardList.picks) == [true, false])
    #expect(MenuCardCell.end(menu.items[0]) == "3")
    menu.items[1].keyEquivalent = "\u{8}"
    menu.items[1].keyEquivalentModifierMask = .command
    #expect(MenuCardCell.end(menu.items[1]) == "⌘⌫")
}

/// A pop-up's choices are picked from the card as from its own menu: the title follows and its action runs. A
/// pull-down's first item is its title, and isn't one of the rows.
@MainActor @Test func aPopUpPicksFromTheCard() throws {
    @MainActor final class Target: NSObject {
        var picked: [String] = []
        @objc func act(_ sender: NSPopUpButton) { picked.append(sender.titleOfSelectedItem ?? "") }
    }
    _ = NSApplication.shared
    let target = Target(), popUp = PointerPopUpButton()
    popUp.addItems(withTitles: ["One", "Two"])
    (popUp.target, popUp.action) = (target, #selector(Target.act))
    let card = MenuCard(try #require(popUp.menu))
    #expect(card.list.rows.map(\.title) == ["One", "Two"])
    popUp.pick(card.list.rows[1])
    #expect(popUp.titleOfSelectedItem == "Two" && target.picked == ["Two"])

    let pullDown = PointerPopUpButton(frame: .zero, pullsDown: true)
    pullDown.addItems(withTitles: ["Files", "a.swift"])
    #expect(MenuCard(try #require(pullDown.menu), titled: true).list.rows.map(\.title) == ["a.swift"])
}

/// A caller that waits for the choice hears once that the menu is over, and at once when no card can open.
@MainActor @Test func aMenuThatCantOpenIsOverAtOnce() {
    var over = 0
    NSView().popUpMenuBelow(NSMenu()) { over += 1 }
    #expect(over == 1)
}

/// A long menu is measured by its longest rows only, and is still as wide as the widest.
@MainActor @Test func aLongMenusCardIsAsWideAsItsLongestRow() {
    let long = "a-branch-with-a-name-far-longer-than-the-others-here", menu = NSMenu(), one = NSMenu()
    for n in 0..<2000 { menu.add(n == 1500 ? long : "branch-\(n)") {} }
    one.add(long) {}
    #expect(MenuCard(menu).list.width == MenuCard(one).list.width)
}
