import AppKit
import Core
import DesignKit
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinFiles
@_spi(Window) @testable import KelpKit

private func svg(_ wide: Int, _ high: Int) -> String {
    #"<svg xmlns="http://www.w3.org/2000/svg" width="\#(wide)" height="\#(high)"><rect width="5" height="5"/></svg>"#
}

/// A text draws a picture when it is a whole SVG with a size, whatever encoding its first line names.
@Test(
    arguments: [
        (svg(30, 10), 30), (#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 12"/>"#, 24),
        (#"<?xml version="1.0" encoding="UTF-16"?>"# + "\n" + svg(40, 10), 40), (String(svg(30, 10).dropLast(12)), nil),
        (#"<svg xmlns="http://www.w3.org/2000/svg"/>"#, nil), ("", nil), ("<p>words</p>", nil)
    ] as [(String, Int?)])
func aTextDrawsAPictureWhenItIsAWholeSVG(text: String, wide: Int?) {
    #expect(SVGPicture.image(text).map { Int($0.size.width) } == wide)
}

extension AppOfItsOwn {
    private func opened(_ name: String, _ data: Data, line: Int? = nil, in rig: AppRig) async throws -> FileTab {
        let path = rig.workspace.path + "/" + name
        try data.write(to: URL(fileURLWithPath: path))
        let tab = FileTab(uri: TabURI.file(path, line: line), app: rig.app)
        await tab.loading?.value
        FramedPreviews.show(tab.view)
        await tab.svg?.drawing?.value
        return tab
    }

    private func choose(_ mode: Int, _ svg: SVGPicture) async {
        svg.modes.selectedSegment = mode
        svg.modeChosen()
        await svg.drawing?.value
    }

    private func facts(_ tab: FileTab) throws -> [String] {
        FramedPreviews.words(try #require(tab.statusBar)).facts
    }

    /// An SVG opens as a picture. Its text is a click away, and what is typed there, or written by an agent, is drawn.
    @Test func anSVGIsAPictureOfItsText() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let tab = try await opened("a.svg", Data(svg(30, 10).utf8), in: rig)
        let picture = try #require(tab.svg), editor = try #require(tab.editor)
        #expect(picture.preview === picture.picture && editor.view.window == nil)
        #expect(try facts(tab).first == "30 × 10" && tab.statusBar?.editing == false)

        await choose(1, picture)
        #expect(editor.view.window != nil && picture.picture?.window == nil)
        #expect(try facts(tab).isEmpty && tab.statusBar?.editing == true)
        editor.replace([(NSRange(location: 0, length: (editor.text as NSString).length), svg(60, 20))])
        await choose(0, picture)
        #expect(try facts(tab).first == "60 × 20" && editor.view.window == nil)

        tab.show(svg(80, 20))   // as a new version on the disk is
        await picture.drawing?.value
        #expect(try facts(tab).first == "80 × 20")
        tab.show("<svg")   // half written
        await picture.drawing?.value
        #expect(try facts(tab).first == "80 × 20" && picture.preview === picture.picture)
    }

    /// What draws nothing opens as its text. Asked for its picture, it says there is none.
    @Test func anSVGThatDrawsNothingOpensAsText() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let tab = try await opened("new.svg", Data("<svg".utf8), in: rig)
        let picture = try #require(tab.svg)
        #expect(picture.preview == nil && picture.modes.selectedSegment == 1 && tab.editor?.view.window != nil)
        await choose(0, picture)
        #expect(picture.picture == nil && tab.editor?.view.window == nil)
        #expect(
            picture.view.allSubviews(of: NSTextField.self).map(\.stringValue).contains("This picture can’t be shown."))
        tab.show(svg(30, 10))
        await picture.drawing?.value
        #expect(picture.picture?.window != nil)
    }

    /// The keys go to what is shown: over the picture ⌘+ zooms it, over the text it is the text's. A line is in the
    /// text.
    @Test func theKeysGoToAnSVGsPictureOrItsText() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let tab = try await opened("a.svg", Data((svg(30, 10) + "\n\n").utf8), in: rig)
        let picture = try #require(tab.svg)
        tab.focus()
        #expect(picture.picture?.picture === tab.view.window?.firstResponder)
        #expect(tab.zoomContent(by: 1) && picture.picture?.isFitted == false)
        tab.goTo(line: 2)
        #expect(picture.preview == nil && tab.editor?.cursor?.line == 2)
        #expect((tab.view.window?.firstResponder as? NSView)?.isDescendant(of: picture.view) == true)
        #expect(!tab.zoomContent(by: 1))
        await choose(0, picture)
        #expect(picture.picture?.picture === tab.view.window?.firstResponder)

        let linked = try await opened("b.svg", Data((svg(30, 10) + "\n\n").utf8), line: 2, in: rig)
        linked.focus()
        #expect(try await waitFor { linked.svg?.preview == nil && linked.editor?.cursor?.line == 2 })
    }

    /// One that can't be read as text stays a picture, without its text.
    @Test func anSVGThatIsNoTextIsAPictureOnly() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let latin = #"<?xml version="1.0" encoding="ISO-8859-1"?><!-- \#u{e9} -->"# + svg(30, 10)
        let tab = try await opened("old.svg", try #require(latin.data(using: .isoLatin1)), in: rig)
        #expect(tab.svg == nil && tab.editor == nil)
        #expect(try await waitFor { tab.following?.shown is PicturePreview })
    }
}
