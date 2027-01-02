import AppKit
import DesignKit
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@_spi(Window) @testable import KelpKit

// Each pane's strip ends with a zoom button while the area has more than one pane: it lets that pane fill the area,
// growing out of its place, and the same button brings the other panes back, a picture of the pane shrinking into it.

/// A tab that is only a view.
@MainActor private final class Plain: TabContent {
    let uri: String
    let view = NSView()
    var title: String { uri }
    var icon: NSImage? { nil }
    init(_ uri: String) { self.uri = uri }
    func focus() {}
    func close() async -> Bool { true }
}

/// An editor area of `panes` panes side by side, one page each, in a window on screen (unseen, as every test's is).
/// The window server keeps no picture of a see-through window, so a moving test takes a stand-in picture.
@MainActor private final class Panes {
    let app: AppModel, area: EditorArea, window: NSWindow
    var ids: [String] { area.layout.root?.sessions ?? [] }
    init(_ panes: Int) {
        _ = testHome
        let pages = Builtin("test.zoom", "Pages", "", icon: "doc") { _ in
            Contributions(tabs: [TabProvider(schemes: ["page"]) { Plain($0) }])
        }
        app = AppModel(builtins: Builtins.tested + [pages])
        app.extensions.reload()
        var layout = WorkspaceLayout()
        var beside: String?
        for n in 0..<panes {
            beside = layout.newGroup(beside: beside, vertical: true)
            layout.add("page:\(n)", to: beside)
        }
        layout.manual = true   // split by hand, so it stays as many panes
        app.workbench.layouts["w"] = layout
        area = EditorArea(app: app, workspaceId: "w")
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = area.view
        area.view.wantsLayer = true
        window.orderFrontRegardless()
        area.render()
        area.view.layoutSubtreeIfNeeded()
    }
    /// Pictures and motion are process-wide: only a test that runs alone (`OneAtATime`) sets them.
    func moving(reduced: Bool) {
        Motion.pinned = reduced
        let stand = CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        NSView.takePicture = { _, _ in stand }
    }
    func done() {
        if Motion.pinned != nil {
            Motion.pinned = nil
            NSView.takePicture = { $0.serverPicture(of: $1) }
        }
        window.orderOut(nil)
    }
    func strip(_ gid: String) -> TabStrip? { area.groupViews[gid]?.strip }
    /// The panes on screen, in reading order.
    var shown: [String] { ids.filter { area.groupViews[$0]?.window != nil } }
}

/// One pane has nothing to fill, so no button; with more, every pane's strip ends with ⤢ "Maximize Pane".
@MainActor @Test(arguments: [(1, false), (2, true)])
func everyPaneHasAZoomButtonOnceThereAreTwo(panes: Int, button: Bool) async throws {
    let rig = Panes(panes)
    defer { rig.done() }
    // The focused pane is drawn at once, the others one per run-loop turn.
    let drawn = try await waitFor { rig.ids.allSatisfy { rig.strip($0)?.zoom.isHidden == !button } }
    #expect(drawn)
    for gid in rig.ids {
        let zoom = rig.strip(gid)?.zoom
        #expect(zoom?.isHidden == !button)
        #expect(zoom?.toolTip?.hasPrefix(String(localized: "Maximize Pane")) == true)
    }
}

extension OneAtATime {
    /// The button of a pane without focus focuses that pane and lets it fill the area: the button turns into ⤡ "Show
    /// All Panes", which brings every pane back.
    @Test func aPanesZoomButtonFillsTheAreaWithItAndBringsTheOthersBack() throws {
        let rig = Panes(2)
        defer { rig.done() }
        rig.moving(reduced: true)
        let left = rig.ids[0], right = rig.ids[1]
        rig.area.layout.focused = left
        click(try #require(rig.strip(right)?.zoom))
        #expect(rig.area.zoomed == right)
        #expect(rig.area.layout.focused == right)
        #expect(rig.shown == [right])
        let zoom = try #require(rig.strip(right)?.zoom)
        #expect(zoom.isHidden == false)
        #expect(zoom.toolTip?.hasPrefix(String(localized: "Show All Panes")) == true)

        click(zoom)
        #expect(rig.area.zoomed == nil)
        #expect(rig.shown == [left, right])
        #expect(rig.strip(right)?.zoom.toolTip?.hasPrefix(String(localized: "Maximize Pane")) == true)
    }

    /// Going in, the pane grows from its place (a transform on its layer) over a picture of the panes before, which
    /// fades under it; coming back, a picture of the pane shrinks into its place over the others. The area doesn't
    /// crossfade as well. Under Reduce Motion the area just changes: no picture, nothing moves.
    @Test(arguments: [false, true]) func aZoomedPaneMovesRatherThanFades(reduced: Bool) throws {
        let rig = Panes(2)
        defer { rig.done() }
        rig.moving(reduced: reduced)
        let right = rig.ids[1], host = try #require(rig.area.view.layer)
        func pictures() -> [CALayer] { host.sublayers?.filter { $0.name == EditorArea.zoomPicture } ?? [] }

        rig.area.toggleZoom(right)
        let pane = rig.area.groupViews[right]?.layer
        #expect((pane?.animation(forKey: EditorArea.zoomPicture) != nil) == !reduced)
        #expect(pictures().map(\.zPosition) == (reduced ? [] : [-1]))   // one picture, under the pane
        #expect(host.animation(forKey: "crossfade") == nil)
        pictures().forEach { $0.removeFromSuperlayer() }

        rig.area.toggleZoom(right)
        let back = pictures()
        #expect(back.map(\.zPosition) == (reduced ? [] : [1]))   // one picture, over the panes that are back
        #expect(back.first?.animation(forKey: EditorArea.zoomPicture) != nil || reduced)
        let place = rig.area.view.convert(
            try #require(rig.area.groupViews[right]).bounds, from: rig.area.groupViews[right])
        if let shrinking = back.first { #expect(shrinking.frame == place) }
    }
}

/// The transform a move starts from draws the layer, wherever it is anchored, exactly over the place it comes from:
/// each corner of its frame lands on that corner of the place.
@Test(arguments: [
    (CGRect(x: 0, y: 0, width: 800, height: 600), CGRect(x: 400, y: 300, width: 400, height: 300), CGPoint.zero),
    (
        CGRect(x: 0, y: 0, width: 800, height: 600), CGRect(x: 400, y: 300, width: 400, height: 300),
        CGPoint(x: 0.5, y: 0.5)
    ),
    (
        CGRect(x: 420, y: 40, width: 380, height: 260), CGRect(x: 0, y: 0, width: 800, height: 600),
        CGPoint(x: 0.5, y: 0.5)
    ),
    (CGRect(x: 10, y: 20, width: 300, height: 200), CGRect(x: 10, y: 20, width: 300, height: 200), CGPoint(x: 1, y: 0))
])
func aMoveStartsWithThePaneOverItsOldPlace(frame: CGRect, place: CGRect, anchor: CGPoint) {
    let t = EditorArea.transform(showing: frame, at: place, anchor: anchor)
    let a = CGPoint(x: frame.minX + anchor.x * frame.width, y: frame.minY + anchor.y * frame.height)
    func drawn(_ p: CGPoint) -> CGPoint {   // where the layer draws its point p: a + T(p - a)
        CGPoint(x: a.x + t.m11 * (p.x - a.x) + t.m41, y: a.y + t.m22 * (p.y - a.y) + t.m42)
    }
    for (from, to) in [
        (CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: place.minX, y: place.minY)),
        (CGPoint(x: frame.maxX, y: frame.maxY), CGPoint(x: place.maxX, y: place.maxY))
    ] {
        let at = drawn(from)
        #expect(abs(at.x - to.x) < 0.001 && abs(at.y - to.y) < 0.001, "\(from) → \(at), not \(to)")
    }
}
