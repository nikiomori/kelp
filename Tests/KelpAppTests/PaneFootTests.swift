import AppKit
import Core
import DesignKit
import TestSupport
import Testing

@testable import BuiltinAgents
@testable import KelpKit

/// A window that isn't shown, with `pane` and an empty pane beside it, each `width` wide.
@MainActor func halves(_ pane: NSView, _ width: CGFloat) -> NSWindow {
    let split = EqualizingSplitView(frame: NSRect(x: 0, y: 0, width: 2 * width + 1, height: 600))
    (split.isVertical, split.dividerStyle) = (true, .thin)
    let window = NSWindow(contentRect: split.frame, styleMask: [.titled], backing: .buffered, defer: true)
    window.contentView = split
    for half in [pane, NSView()] {
        half.frame.size = NSSize(width: width, height: 600)
        split.addArrangedSubview(half)
    }
    window.layoutIfNeeded()
    return window
}

@MainActor extension NSTextField {
    /// Whether all its words show, at the width it has.
    var showsAll: Bool {
        guard let asked = cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: frame.width, height: 1000)) else {
            return false
        }
        return asked.width <= frame.width + 1 && asked.height <= frame.height + 1
    }
}

/// Makes the window as wide as a drag of its edge does, so that each half is `width`.
@MainActor func drag(_ window: NSWindow, to width: CGFloat) {
    window.setContentSize(NSSize(width: 2 * width + 1, height: 600))
    window.layoutIfNeeded()
}

/// The strip of a reached limit takes nothing from the pane beside it and covers nothing of the chat, whose field stays
/// in sight. Its words are whole at each width the pane is dragged to: beside the buttons where there's room, else over
/// them, and the second button is in the first one's menu once their line is too short for both.
@MainActor @Test(arguments: [320, 900] as [CGFloat])
func aReachedLimitKeepsToItsPane(first: CGFloat) async throws {
    let known = KnownPages(["codex"]), app = BareApp().app
    #expect(app.catalog.installed.map(\.id) == ["codex"])   // read once, so no other test sees it
    known.end()
    var session = Session(
        id: "limit\(Int(first))", worktreeId: "w", cwd: "/", command: "claude", agent: "claude", status: .waiting)
    session.title = "Upload queue"
    app.upsert(session)
    let pane = PaneView(session: session, app: app)
    pane.showChat(true)
    let window = halves(pane, first), chat = try #require(pane.chat).view, whole = chat.frame

    session.limitHit = LimitHit(kind: "5-hour", resets: "in 3h", at: Date())
    app.upsert(session)
    pane.update(session)
    #expect(try await waitFor { pane.allSubviews(of: LimitStrip.self).first?.isHidden == false })
    let strip = try #require(pane.allSubviews(of: LimitStrip.self).first)
    let words = strip.allSubviews(of: NSTextField.self).prefix(2)   // not a button's own
    #expect(words.first?.stringValue == "Upload queue hit its 5-hour limit")
    let handOff = try #require(strip.allSubviews(of: NSComboButton.self).first)
    let later = try #require(strip.allSubviews(of: NSButton.self).first { $0.title.hasPrefix("Continue at ") })
    for width in [first, 900, 560, 420, 320, 420, 560, 900, first] {
        drag(window, to: width)
        let oneRow = width == 900, inMenu = handOff.menu.items.last?.title.hasPrefix("Continue at ") == true
        #expect(pane.frame.width == width && strip.frame.width <= width)
        #expect(chat.frame.height > 300 && chat.frame.minY >= strip.convert(strip.bounds, to: pane).maxY)
        #expect(words.last?.stringValue.contains("esets at ") == true && words.allSatisfy(\.showsAll), "\(width)")
        #expect(words.last?.stringValue.contains("The work so far") == oneRow)
        let ends = words[0].convert(words[0].bounds, to: strip).maxX
        #expect((ends < handOff.convert(handOff.bounds, to: strip).minX) == oneRow, "\(width)")
        // Between the two, whether the reset is today decides: another day's has its date too.
        #expect(later.isHidden == inMenu && (inMenu || width != 320) && !(inMenu && oneRow), "\(width)")
    }

    session.limitHit?.settled = true
    app.upsert(session)
    #expect(try await waitFor { strip.isHidden })
    window.layoutIfNeeded()
    #expect(chat.frame == whole)
}
