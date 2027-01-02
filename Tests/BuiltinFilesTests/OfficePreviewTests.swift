import AppKit
import Core
import DesignKit
import Foundation
import TestSupport
import Testing
import WebKit

@testable import AppTestKit
@testable import BuiltinFiles
@_spi(Window) @testable import KelpKit

/// A Word file's bar has its zoom, which changes the page Quick Look draws. Its lines break anew as it grows, so it has
/// no Fit.
@MainActor @Test func aWordFileIsZoomed() throws {
    let app = BareApp().app
    let word = OfficePreview.of(URL(fileURLWithPath: "/tmp/kelp-none.docx"), app: app)
    let zooming = try #require(word as? any ZoomingPreview), bar = EditorStatusBar(url: URL(fileURLWithPath: "/a.docx"))
    word.fill(bar)
    #expect(FramedPreviews.words(bar).actions.first == "100%")
    let web = WKWebView()
    word.subviews.first?.addSubview(web)   // where Quick Look puts its own
    for (step, size, title) in [(1.0, 1.25, "125%"), (nil, 1, "100%"), (-1, 0.75, "75%")]
        as [(Double?, CGFloat, String)]
    {
        zooming.zoom(by: step)
        #expect(web.pageZoom == size && FramedPreviews.words(bar).actions.first == title)
    }
    #expect(ZoomButton(zooming, app: app).menu().items.map(\.title) == ["Actual Size", "", "Zoom In", "Zoom Out"])
    word.close()

    let excel = OfficePreview.of(URL(fileURLWithPath: "/tmp/kelp-none.xlsx"), app: app)
    #expect(!(excel is any ZoomingPreview))
    excel.close()
}

/// ⌘F looks through the page Quick Look shows now: when it has made another, the card of the last one goes.
@MainActor @Test func findFollowsQuickLooksPage() throws {
    let preview = OfficePreview.of(URL(fileURLWithPath: "/tmp/kelp-none.docx"), app: BareApp().app)
    FramedPreviews.show(preview)
    let find = NSMenuItem(title: "", action: #selector(OfficePreview.performFindPanelAction(_:)), keyEquivalent: "")
    find.tag = Int(NSFindPanelAction.showFindPanel.rawValue)
    var cards: [FindCard] = []
    for web in [WKWebView(), WKWebView()] {
        defer { web.removeFromSuperview() }
        preview.subviews.first?.addSubview(web)
        #expect(preview.validateMenuItem(find))
        preview.performFindPanelAction(find)
        cards += preview.subviews.compactMap { $0 as? FindCard }
    }
    #expect(cards.count == 2 && cards.first !== cards.last)
    preview.close()
}

extension AppOfItsOwn {
    /// Writes a workbook with a sheet for each of `sheets`, which has the rows of those numbers.
    private func workbook(_ name: String, _ sheets: [[Int]], in rig: AppRig) async throws -> String {
        let folder = "\(name)-parts"
        try FileManager.default.createDirectory(
            atPath: "\(rig.repo)/\(folder)/xl/worksheets", withIntermediateDirectories: true)
        for (index, rows) in sheets.enumerated() {
            let cells = rows.map { #"<row r="\#($0)"><c r="A\#($0)"><v>1</v></c></row>"# }.joined()
            try rig.write(
                "\(folder)/xl/worksheets/sheet\(index + 1).xml",
                "<worksheet><sheetData>\(cells)</sheetData></worksheet>")
        }
        let zip = ["/usr/bin/bsdtar", "--format", "zip", "-cf", "\(rig.repo)/\(name)", "xl"]
        #expect(await Shell.exec(rig.app, zip, cwd: "\(rig.repo)/\(folder)").code == 0)
        return "\(rig.repo)/\(name)"
    }

    /// Quick Look leaves out the rows after the 4,096th, in whichever sheet and however few there are before them.
    @Test func aWorkbookLongerThanQuickLookDrawsIsTold() async throws {
        let rig = try await AppRig(files: ["words.xlsx": "no workbook\n"])
        defer { rig.done() }
        let rows: [(String, [[Int]], Bool)] = [
            ("whole.xlsx", [Array(1...4096)], false), ("one more.xlsx", [Array(1...4097)], true),
            ("gap.xlsx", [[1, 2, 5000]], true), ("second.xlsx", [[1], [1, 20000]], true), ("empty.xlsx", [[]], false)
        ]
        for (name, sheets, isCut) in rows {
            let path = try await workbook(name, sheets, in: rig)
            #expect(await OfficePreview.isCut(path, app: rig.app) == isCut, "\(name)")
        }
        #expect(await OfficePreview.isCut(rig.repo + "/words.xlsx", app: rig.app) == false)

        let long = OfficePreview.of(URL(fileURLWithPath: rig.repo + "/one more.xlsx"), app: rig.app)
        let bar = EditorStatusBar(url: URL(fileURLWithPath: rig.repo + "/one more.xlsx"))
        long.fill(bar)
        let rowsShown = ["Only the first \(4096.formatted()) rows are shown"]
        #expect(try await waitFor { FramedPreviews.words(bar).facts == rowsShown })
        long.close()
    }

    /// The bar opens the file in the app this Mac opens it with. A host's file is a copy here, so its bar doesn't.
    @Test func anOfficeFileOpensInItsOwnApp() async throws {
        let rig = try await AppRig(files: ["letter.rtf": #"{\rtf1 Hello}"#])
        defer { rig.done() }
        let host = RemoteHost.copies(on: "box-\(UUID().uuidString)"), copy = host.appendingPathComponent("a/letter.rtf")
        defer { try? FileManager.default.removeItem(at: host) }
        try FileManager.default.createDirectory(
            at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        let mine = URL(fileURLWithPath: rig.repo + "/letter.rtf")
        try FileManager.default.copyItem(at: mine, to: copy)
        let own = try #require(WorkspaceActions.ownApp(of: mine.path))   // TextEdit, when nothing else does
        for (url, actions) in [(mine, ["Open in \(own.name)"]), (copy, [])] as [(URL, [String])] {
            let preview = OfficePreview.of(url, app: rig.app), bar = EditorStatusBar(url: url)
            preview.fill(bar)
            #expect(FramedPreviews.words(bar).actions == actions)
            preview.close()
        }
    }
}
