import AppKit
import Core
import CoreDatabases
import DesignKit
import Testing

@testable import AppTestKit
@testable import BuiltinDatabases
@testable import BuiltinIssues
@testable import BuiltinWork
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

@MainActor private func tree(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(tree) }

/// Whether anything is drawn behind a mark's words: a filled stack, a control's resting fill, or a layer's colour.
@MainActor private func drawsAPlate(_ view: NSView) -> Bool {
    tree(view).contains { part in
        if let stack = part as? FillStack, stack.fill.alphaComponent > 0 { return true }
        if let control = part as? PointerControl, control.restFill != nil { return true }
        let layers = [part.layer].compactMap { $0 } + (part.layer?.sublayers ?? [])
        return layers.contains { ($0.backgroundColor?.alpha ?? 0) > 0 }
    }
}

enum BareMark: CaseIterable {
    case localStage, productionStage, attempt, worktree, panelCount
}

/// A mark that only says something is a word or a number with nothing behind it, in grey, or red for Production.
@MainActor @Test(arguments: BareMark.allCases)
func aMarkThatOnlySaysSomethingHasNothingBehindIt(mark: BareMark) throws {
    let view: NSView
    var colour = NSColor.secondaryLabelColor
    switch mark {
    case .localStage:
        view = try #require(DatabaseLook.stageChip(DatabaseInfo(name: "notes", engine: .sqlite, path: "/p/notes.db")))
    case .productionStage:
        var db = DatabaseInfo(name: "orders", engine: .postgres, host: "db.example.test", database: "orders")
        db.production = true
        view = try #require(DatabaseLook.stageChip(db))
        colour = .textRed
    case .attempt: view = AttemptWord(4)
    case .worktree: view = WorkFileList.badge("fix-login")
    case .panelCount:
        let badge = CountBadge()
        badge.badge = PanelBadge(count: 12)
        view = badge
    }
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 200, height: 40), styleMask: [], backing: .buffered, defer: true)
    window.contentView?.addSubview(view)
    view.frame.size = view.fittingSize
    view.layoutSubtreeIfNeeded()
    view.displayIfNeeded()
    #expect(!drawsAPlate(view))
    let words = tree(view).compactMap { $0 as? NSTextField }.filter {
        !$0.stringValue.isEmpty || $0.attributedStringValue.length > 0
    }
    #expect(!words.isEmpty && words.allSatisfy { $0.textColor == colour })
}
