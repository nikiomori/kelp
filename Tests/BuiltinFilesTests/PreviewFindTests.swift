import AppKit
import DesignKit
import Foundation
import PDFKit
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinFiles
@_spi(Window) @testable import KelpKit

private let pages = [["Alpha beta", "gamma delta"], ["Nothing here"], ["ALPHA again", "f(x) + a.b"]]

/// A PDF is looked through in any case, and over the end of a line; signs are signs, not a pattern.
@MainActor
@Test(
    arguments: [
        ("alpha", [0, 2]), ("beta  gamma", [0]), ("a.b", [2]), ("f(x) +", [2]), ("a.a", []), ("zeta", []), ("  ", []),
        ("", [])
    ] as [(String, [Int])])
func aPDFIsLookedThrough(needle: String, on places: [Int]) async throws {
    let found = await PDFWords(try FramedPreviews.pdf(pages)).find(needle, most: 1000)
    #expect(found.map(\.page) == places)
}

/// Past the most that is counted the search stops, at the end of its page.
@MainActor @Test func aSearchStopsPastTheMost() async throws {
    let words = PDFWords(try FramedPreviews.pdf(Array(repeating: ["one one"], count: 5)))
    #expect(await words.find("one", most: 3).count == 4)
    #expect(await words.find("one", most: 1000).count == 10)
}

/// ⌘F in a PDF marks what it finds and says which match it is on, ⌘G and ⇧⌘G go round, a PDF made again is looked
/// through again, and closing the card takes the marks away and leaves the last match selected.
@MainActor @Test func findInAPDFStepsThroughItsMatches() async throws {
    let bytes = try FramedPreviews.pdf([["Alpha beta alpha"], ["Nothing here"], ["ALPHA again"]])
    let pdf = LinkedPDFView(app: BareApp().app)
    pdf.show(try #require(PDFDocument(data: bytes)), bytes: bytes)
    pdf.displayMode = .singlePageContinuous
    pdf.autoScales = true
    let window = FramedPreviews.show(pdf)
    func find(_ action: NSFindPanelAction) {
        let item = NSMenuItem()
        item.tag = Int(action.rawValue)
        pdf.performFindPanelAction(item)
    }
    find(.showFindPanel)
    let card = try #require(pdf.finder.card)
    #expect(card.superview === pdf.superview && !card.isHidden)
    card.field.stringValue = "alpha"
    pdf.finder.search("alpha")
    await pdf.finder.searching?.value
    #expect(card.total == 3 && card.selected == 0 && pdf.currentSelection?.string == "Alpha")
    #expect(pdf.highlightedSelections?.map(\.string) == ["alpha"])
    let steps: [(NSFindPanelAction, Int, String)] = [
        (.next, 1, "alpha"), (.next, 2, "ALPHA"), (.next, 0, "Alpha"), (.previous, 2, "ALPHA")
    ]
    for (action, at, word) in steps {
        find(action)
        #expect(card.selected == at && pdf.currentSelection?.string == word)
    }

    let shorter = try FramedPreviews.pdf([["No more"], ["alpha"]])
    pdf.showAgain(try #require(PDFDocument(data: shorter)), bytes: shorter)
    await pdf.finder.searching?.value
    #expect(card.total == 1 && pdf.finder.found.map(\.page) == [1])

    find(.next)
    card.close()
    #expect(card.isHidden && pdf.finder.found.isEmpty && pdf.highlightedSelections == nil)
    #expect(pdf.currentSelection?.string == "alpha" && window.firstResponder === pdf)
    find(.next)   // opens the card again, on the same words
    await pdf.finder.searching?.value
    #expect(!card.isHidden && card.total == 1)
}

/// Which files Quick Look shows as documents, with an app of their own to open them in.
@MainActor @Test func officesFilesAreToldByTheirEnding() {
    for (shown, names) in [
        (
            true,
            [
                "a.doc", "a.docx", "a.xls", "a.XLSX", "a.ppt", "a.pptx", "a.pages", "a.numbers", "a.key", "a.rtf",
                "a.odt"
            ]
        ),
        (false, ["a.mov", "a.zip", "a.ttf", "a.png", "a.csv", "a.epub", "a", "a.usdz"])
    ] {
        for name in names {
            #expect(OfficePreview.shows(URL(fileURLWithPath: "/tmp/" + name)) == shown, "\(name)")
        }
    }
}

/// Until Quick Look has a page to look through, Edit › Find is off over its preview, so ⌘F beeps.
@MainActor @Test func findIsOffUntilThereIsAPage() {
    let preview = OfficePreview(URL(fileURLWithPath: "/tmp/kelp-none.docx"), app: BareApp().app)
    let find = NSMenuItem(title: "", action: #selector(OfficePreview.performFindPanelAction(_:)), keyEquivalent: "")
    #expect(!preview.validateMenuItem(find))
    preview.close()
}
