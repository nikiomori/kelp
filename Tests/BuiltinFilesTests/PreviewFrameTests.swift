import AppKit
import Core
import DesignKit
import Foundation
import PDFKit
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinFiles
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

/// Views in windows that are never shown, kept, as a view only holds its window weakly.
@MainActor
enum FramedPreviews {
    private static var windows: [NSWindow] = []

    @discardableResult static func show(_ view: NSView, _ size: NSSize = NSSize(width: 400, height: 300)) -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: true)
        let box = NSView()
        window.contentView = box
        box.pin(view)
        box.layoutSubtreeIfNeeded()
        windows.append(window)
        return window
    }

    /// A picture of `wide` × `high` points in a 400 × 300 tab.
    static func picture(_ wide: CGFloat, _ high: CGFloat, app: AppModel) -> (view: PicturePreview, window: NSWindow) {
        let image = NSImage(size: NSSize(width: wide, height: high))
        let shown = ImagePreview(image: image, url: URL(fileURLWithPath: "/tmp/a.png"), bytes: Data(count: 2048))
        let view = PicturePreview(shown, app: app)
        return (view, show(view))
    }

    /// A PDF with a page for each of `pages`, its lines on it.
    static func pdf(_ pages: [[String]]) throws -> Data {
        let data = NSMutableData()
        var paper = CGRect(x: 0, y: 0, width: 612, height: 792)
        let context = try #require(
            CGDataConsumer(data: data).flatMap { CGContext(consumer: $0, mediaBox: &paper, nil) })
        for lines in pages {
            context.beginPDFPage(nil)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            for (index, line) in lines.enumerated() {
                let at = NSPoint(x: 72, y: 700 - CGFloat(index) * 24)
                (line as NSString).draw(at: at, withAttributes: [.font: NSFont.systemFont(ofSize: 14)])
            }
            NSGraphicsContext.restoreGraphicsState()
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    /// What the bar says of the file after its kind, and the buttons at its end, in words.
    static func words(_ bar: EditorStatusBar) -> (facts: [String], actions: [String]) {
        func said(_ group: NSStackView) -> [String] {
            group.isHidden
                ? [] : group.views.map { ($0 as? NSButton)?.title ?? ($0 as? NSTextField)?.stringValue ?? "" }
        }
        return (said(bar.facts), said(bar.actions))
    }
}

/// Zooming goes by steps, from a size between two of them too, and stops at the ends.
@MainActor
@Test(
    arguments: [
        (1, true, 1.25), (1, false, 0.75), (0.62, true, 0.75), (0.62, false, 0.5), (16, true, 16), (0.02, false, 0.02)
    ] as [(Double, Bool, Double)])
func aStepOfZoomGoesToTheNextSize(from: Double, larger: Bool, to: Double) {
    #expect(ZoomButton.next(after: CGFloat(from), larger: larger) == CGFloat(to))
}

/// A picture opens as large as fits, never above its own size, and its bar says so.
@MainActor
@Test(arguments: [(800, 200, "50%"), (300, 1200, "25%"), (100, 50, "100%")])
func aPictureOpensFitted(wide: Int, high: Int, size: String) {
    let view = FramedPreviews.picture(CGFloat(wide), CGFloat(high), app: BareApp().app).view
    let bar = EditorStatusBar(url: URL(fileURLWithPath: "/tmp/a.png"))
    view.fill(bar)
    let words = FramedPreviews.words(bar)
    #expect(words.facts == ["\(wide) × \(high)", bytes(2048, file: true)])
    #expect(words.actions == [size])
    #expect(view.isFitted == true)
}

/// A fitted picture follows the tab's size. Zoomed, it keeps its zoom and scrolls, until Fit.
@MainActor @Test func aZoomedPictureStaysAsLarge() {
    let (view, window) = FramedPreviews.picture(800, 600, app: BareApp().app)
    func resize(_ wide: CGFloat, _ high: CGFloat) {
        window.setContentSize(NSSize(width: wide, height: high))
        window.contentView?.layoutSubtreeIfNeeded()
    }
    func zoom() -> Int { Int((view.magnification * 100).rounded()) }
    #expect(zoom() == 50)
    resize(200, 150)
    #expect(zoom() == 25 && !view.hasVerticalScroller)
    view.zoom(by: 1)
    #expect(zoom() == 50 && view.isFitted == false && view.hasVerticalScroller)
    resize(400, 300)
    #expect(zoom() == 50)
    view.zoom(by: nil)
    #expect(zoom() == 100)
    view.fit()
    #expect(zoom() == 50 && view.isFitted == true)
}

/// A new version of a picture is looked at where the last one was, and the bar says its size.
@MainActor @Test func aPictureMadeAgainKeepsItsZoom() {
    let view = FramedPreviews.picture(800, 600, app: BareApp().app).view
    let bar = EditorStatusBar(url: URL(fileURLWithPath: "/tmp/a.png"))
    view.fill(bar)
    view.zoom(by: nil)
    view.showAgain(NSImage(size: NSSize(width: 1000, height: 700)), bytes: Data(count: 3000))
    view.layoutSubtreeIfNeeded()
    let words = FramedPreviews.words(bar)
    #expect(words.facts == ["1000 × 700", bytes(3000, file: true)] && words.actions == ["100%"])
}

/// The zoom's menu ticks Fit while the picture is fitted, and its sizes show the keys that do the same.
@MainActor @Test func theZoomMenuTeachesTheKeys() throws {
    let app = BareApp().app, view = FramedPreviews.picture(800, 600, app: app).view
    app.extensions.reload()
    let button = ZoomButton(view, app: app)
    #expect(button.menu().items.map(\.title) == ["Fit", "Actual Size", "", "Zoom In", "Zoom Out"])
    #expect(button.menu().items.map(\.keyEquivalent) == ["", "0", "", "+", "-"])
    #expect(button.menu().items[0].state == .on)
    MenuCard.send(button.menu().items[1])
    #expect(view.magnification == 1 && button.menu().items[0].state == .off)
    MenuCard.send(button.menu().items[0])
    #expect(view.isFitted == true)
}

extension AppOfItsOwn {
    /// The bar under a PDF says the page read and the zoom, as they change, and goes on with the PDF made again.
    @Test func aPDFsBarFollowsItsPageAndZoom() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let path = rig.repo + "/paper.pdf"
        try FramedPreviews.pdf((1...12).map { ["Page \($0)"] }).write(to: URL(fileURLWithPath: path))
        let tab = FileTab(uri: TabURI.file(path), app: rig.app)
        FramedPreviews.show(tab.view)
        #expect(try await waitFor { tab.following?.shown is LinkedPDFView })
        let pdf = try #require(tab.following?.shown as? LinkedPDFView), bar = try #require(tab.following?.bar)
        tab.view.layoutSubtreeIfNeeded()
        func says(_ page: String) async throws -> Bool {
            try await waitFor { FramedPreviews.words(bar).facts == [page] }
        }
        #expect(try await says("Page 1 of 12"))
        for (asked, page) in [("3", "Page 3 of 12"), (" 99 ", "Page 12 of 12"), ("0", "Page 1 of 12")] {
            pdf.showPage(asked)
            #expect(try await says(page), "\(asked)")
        }
        #expect(pdf.isFitted == true && tab.zoomContent(by: nil))
        #expect(pdf.isFitted == false && FramedPreviews.words(bar).actions == ["100%"])
        #expect(tab.zoomContent(by: -1) && FramedPreviews.words(bar).actions == ["75%"])
        pdf.showPage("12")
        #expect(try await says("Page 12 of 12"))
        let shorter = try FramedPreviews.pdf([["One"], ["Two"]])
        pdf.showAgain(try #require(PDFDocument(data: shorter)), bytes: shorter)
        #expect(try await says("Page 2 of 2"))
        #expect(FramedPreviews.words(bar).actions == ["75%"])
    }
}

extension OneAtATime {
    /// ⌘+ and ⌘0 zoom the picture in front and leave the code's text alone. Over a text they change that.
    @Test func theTextSizeKeysZoomWhatIsInFront() async throws {
        _ = NSApplication.shared
        let rig = try await AppRig(files: ["a.txt": "a\n"])
        let app = rig.app, main = MainWindowController(app: rig.app)
        defer { withExtendedLifetime(main) { rig.done() } }
        app.extensions.reload()
        main.showWorkspace(rig.workspace.id)
        let area = try #require(main.editors.current), size = app.settings[SettingKeys.editorFontSize]
        let png = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?
                .representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: rig.repo + "/a.png"))
        area.open(TabURI.file(rig.repo + "/a.png"))
        let picture = try #require(area.focusedContent as? FileTab)
        #expect(try await waitFor { picture.following?.shown is PicturePreview })
        app.extensions.run("view.biggerText")
        #expect((picture.following?.shown as? PicturePreview)?.isFitted == false)
        #expect(app.settings[SettingKeys.editorFontSize] == size)
        area.open(TabURI.file(rig.repo + "/a.txt"))
        app.extensions.run("view.biggerText")
        #expect(app.settings[SettingKeys.editorFontSize] == size + 1)
        app.extensions.run("view.defaultTextSize")
        #expect(app.settings[SettingKeys.editorFontSize] == SettingKeys.editorFontSize.fallback)
    }
}
