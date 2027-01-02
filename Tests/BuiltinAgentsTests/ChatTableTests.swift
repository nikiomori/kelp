import AppKit
import DesignKit
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

// How a table in an answer fits its place.

/// The widest columns give way first, all to one width and none below its longest word. They stand closer only where
/// their longest words need it.
@Test(
    arguments: [
        ([100.0, 60], [40.0, 30], 180.0, [100.0, 60], 20.0), ([300, 60], [50, 30], 200, [120, 60], 20),
        ([300, 250], [50, 40], 200, [90, 90], 20), ([300, 250], [110, 40], 200, [110, 70], 20),
        ([300, 250], [110, 75], 200, [110, 78], 12), ([300, 250], [150, 75], 200, [150, 75], 12)
    ] as [([CGFloat], [CGFloat], CGFloat, [CGFloat], CGFloat)])
func theWidestColumnsGiveWayFirst(
    natural: [CGFloat], least: [CGFloat], room: CGFloat, widths: [CGFloat], gap: CGFloat
) {
    let columns = zip(natural, least).map { ChatColumns.Column(natural: $0, least: $1) }
    let fit = ChatColumns.fit(columns, in: room), again = ChatColumns.fit(columns, in: widths.reduce(gap, +))
    #expect(fit.widths == widths && fit.gap == gap)
    #expect(again.widths == widths && again.gap == gap, "it is placed as it was measured")
}

/// A cell gets no narrower than its longest word. A number stays beside its unit, a path breaks after 16 letters, and
/// words written without spaces after four.
@Test(arguments: [
    ("Nothing starts any more", "Nothing"), ("12 ms", "12 ms"), ("3 of 5", "3 of 5"), ("12 files are lost", "files"),
    ("Sources/Uploads/Queue.swift", "Sources/Uploads/"), ("一个文件丢失了", "一个文件"), ("", "")
])
@MainActor func aCellKeepsItsLongestWord(cell: String, word: String) {
    func width(_ font: NSFont) -> CGFloat { NSAttributedString(string: word, attributes: [.font: font]).size().width }
    func isWide(_ least: CGFloat, _ font: NSFont) -> Bool { (0...2.5).contains(least - width(font)) }
    #expect(isWide(ChatCell.least(AttributedString(cell), bold: false), .ui(TextSize.reading)))
    #expect(isWide(ChatCell.least(AttributedString(cell), bold: true), .ui(TextSize.reading, weight: .semibold)))
    var code = AttributedString(cell)
    code.inlinePresentationIntent = .code
    #expect(isWide(ChatCell.least(code, bold: false), .uiMono(TextSize.row)))
}

/// In half a window and in a third of one all the columns are in sight, on more lines. In a place too narrow for their
/// longest words the table scrolls.
@Test(arguments: [(800.0, false, false), (340, true, false), (208, true, false), (110, false, true)])
@MainActor func aTableShowsAllItsColumns(width: CGFloat, wraps: Bool, scrolls: Bool) {
    let model = ChatModel(id: "a", app: BareApp().app)
    func drawn(_ row: String) -> (height: CGFloat, scrolls: Bool) {
        let blocks = ChatMarkdown.blocks("| A | B | C |\n|---|---|---|\n" + row)
        let answer = AnswerText(turn: "a", blocks: blocks, code: .orange, needle: "", model: model)
        let view = NSHostingView(rootView: answer.frame(width: width))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: view.fittingSize), styleMask: .borderless, backing: .buffered,
            defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        return (view.fittingSize.height, !view.allSubviews(of: NSScrollView.self).isEmpty)
    }
    let table = drawn("| One file is lost | It goes to the end of the queue | It is tried again first |")
    #expect((table.height > drawn("| a | b | c |").height) == wraps && table.scrolls == scrolls)
}

/// A long table is written word by word, and a word measures the cell it goes to. One under the table measures none.
@Test @MainActor func aWordMeasuresItsOwnCellAlone() {
    let model = ChatModel(id: "a", app: BareApp().app)
    let rows = (0..<200).map { "| File \($0) | It goes to the end of the queue | \($0) ms |\n" }
        .reduce("| What | Before | Took |\n|---|---|---|\n", +)
    func answer(_ last: String, _ under: String) -> some View {
        AnswerText(
            turn: "a", blocks: ChatMarkdown.blocks(rows + "| The last | \(last) | 1 ms |\n\n\(under)"), code: .orange,
            needle: "", model: model)
    }
    let view = NSHostingView(rootView: answer("It", "")), size = NSSize(width: 340, height: 500)
    let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    view.sizingOptions = []
    window.contentView = view
    func measured(_ last: String, _ under: String) -> Int {
        ChatCell.measured = 0
        view.rootView = answer(last, under)
        view.layoutSubtreeIfNeeded()
        return ChatCell.measured
    }
    view.layoutSubtreeIfNeeded()
    #expect(measured("It goes", "") == 1)
    #expect(measured("It goes", "Then") == 0)
}
