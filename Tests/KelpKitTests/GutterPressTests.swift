import AppKit
import TestSupport
import Testing

@testable import AppTestKit
@testable import DesignKit
@testable import EditorKit

/// An editor with one block that folds, its gutter laid out in a window (unseen), with motion on until `done`.
@MainActor private final class Gutter {
    let editor = CodeEditor(text: "func f() {\n    let a = 1\n}\n", url: URL(fileURLWithPath: "/tmp/gutter.swift"))
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
    var ruler: LineNumbers { editor.gutter! }
    init() {
        _ = NSApplication.shared
        Motion.pinned = false
        window.contentView = editor.scroll
        editor.scroll.frame = window.contentView?.bounds ?? .zero
        editor.scroll.layoutSubtreeIfNeeded()
    }
    func done() { Motion.pinned = nil }
    /// The first line's chevron, in the gutter.
    var chevron: NSPoint {
        let tv = editor.textView
        let line = tv.layoutManager!.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
        let y = ruler.convert(NSPoint(x: 0, y: line.midY + tv.textContainerOrigin.y), from: tv).y
        return NSPoint(x: ruler.ruleThickness - 8, y: y)
    }
    var folded: Bool { editor.textView.folds.fold(at: 10) != nil }   // the first line's end
    func picture() -> Data? {
        guard let bitmap = ruler.bitmapImageRepForCachingDisplay(in: ruler.bounds) else { return nil }
        ruler.cacheDisplay(in: ruler.bounds, to: bitmap)
        return bitmap.tiffRepresentation
    }
    func send(_ type: NSEvent.EventType, at point: NSPoint) {
        let event = mouse(type, at: point, in: ruler)
        switch type {
        case .leftMouseDown: ruler.mouseDown(with: event)
        case .leftMouseDragged: ruler.mouseDragged(with: event)
        case .leftMouseUp: ruler.mouseUp(with: event)
        case .mouseMoved: ruler.mouseMoved(with: event)
        default: break
        }
    }
}

extension OneAtATime {
    /// The chevrons show as the pointer comes onto the gutter, and when it leaves they fade out with their grey rather
    /// than going at once.
    @Test func theGuttersChevronsFadeOutWhenThePointerLeaves() async throws {
        let rig = Gutter()
        defer { rig.done() }
        let none = rig.picture()
        rig.ruler.mouseEntered(with: mouse(.mouseMoved, at: rig.chevron, in: rig.ruler))
        let shown = rig.picture()
        #expect(shown != none)
        rig.ruler.mouseExited(with: mouse(.mouseMoved, at: .zero, in: rig.ruler))
        #expect(rig.picture() == shown)   // still there, fading
        #expect(try await waitFor(5) { rig.picture() == none })
    }

    /// A chevron is a button: held, its plate darkens (and dips) and nothing folds yet; let go on it, the block folds.
    /// Dragged off and let go there, nothing happens.
    @Test func aChevronFoldsWhenLetGoOnIt() {
        let rig = Gutter()
        defer { rig.done() }
        rig.ruler.mouseEntered(with: mouse(.mouseMoved, at: rig.chevron, in: rig.ruler))
        rig.send(.mouseMoved, at: rig.chevron)
        let hovered = rig.picture()
        rig.send(.leftMouseDown, at: rig.chevron)
        #expect(!rig.folded && rig.picture() != hovered)
        rig.send(.leftMouseDragged, at: NSPoint(x: 500, y: 500))
        rig.send(.leftMouseUp, at: NSPoint(x: 500, y: 500))
        #expect(!rig.folded)
        rig.send(.leftMouseDown, at: rig.chevron)
        rig.send(.leftMouseUp, at: rig.chevron)
        #expect(rig.folded)
    }
}
