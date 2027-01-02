import AppKit
import Foundation
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

/// The scroller style is the whole process's (AppleShowScrollBars): one at a time.
extension OneAtATime {
    @Test func theFirstTaskFieldGrowsToSixLinesAndKeepsWhatsTyped() {
        UserDefaults.standard.set("Always", forKey: "AppleShowScrollBars")   // with a mouse: the scroller takes its width
        defer { UserDefaults.standard.removeObject(forKey: "AppleShowScrollBars") }
        let field = StartPrompt(placeholder: "", accessibilityLabel: "")
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered,
            defer: true)
        window.contentView = field
        var kept = ""
        field.onChange = { kept = $0 }
        field.layoutSubtreeIfNeeded()
        field.value = "x"
        let one = field.fittingSize.height
        field.value = "1\n2\n3"
        #expect(abs(field.fittingSize.height - one * 3) <= 3)
        field.value = String(repeating: "word ", count: 150)   // no line ends: the rows are the ones it wraps into
        #expect(field.fittingSize.height >= one * 2)
        field.value = String(repeating: "x\n", count: 30)
        #expect(abs(field.fittingSize.height - one * 6) <= 6)
        #expect(kept.count == 60)
    }
}

/// The signs that stand for pictures in words from Notes stay out of what is pasted.
@MainActor
@Test func aPasteLeavesTheSignsOfPicturesOut() throws {
    let field = StartPrompt(placeholder: "", accessibilityLabel: "")
    let views = field.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? NSTextView }
    let text = try #require(views.first)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.setString("a \u{FFFC} few \u{FFFC}words", forType: .string)
    #expect(text.readSelection(from: board, type: .string))
    #expect(field.value == "a few words")
}

/// A step of ⌘Z that isn't typing (a file taken off a message) ends with its text, as those of typing do: the message
/// was sent. Words put after what is there are a step as well.
@MainActor
@Test func aStepThatIsntTypingEndsWithTheText() throws {
    let window = NSWindow(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    let field = StartPrompt(placeholder: "", accessibilityLabel: "")
    window.contentView = field
    let undo = try #require(field.undoManager(for: NSTextView()))
    var undone = [String]()
    field.onUndo { undone.append("of a message sent") }
    field.value = ""
    field.append("one", after: " ")
    field.append("two", after: " ")
    field.onUndo { undone.append("of this one") }
    #expect(field.value == "one two")
    undo.undo()
    #expect(field.value.isEmpty && undone == ["of this one"])
}
