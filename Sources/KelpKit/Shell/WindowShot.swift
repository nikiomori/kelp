import AppKit
import DesignKit

/// A window's picture as a .png.
@MainActor
@_spi(Window) public enum WindowShot {
    /// Saves the window as the window server composites it (`serverPicture`), including the macOS 26 materials
    /// (sidebar, inspector, glass) and web content, which the layer render draws white or not at all. The layer render
    /// stays as the fallback. `covering` are the places painted over (`PrivateView.places`).
    package static func save(_ window: NSWindow, to path: String, covering places: [NSRect] = []) {
        guard !composited(window, to: path, covering: places),
            let view = window.contentView?.superview ?? window.contentView
        else {
            return
        }
        render(view, scale: window.backingScaleFactor, to: path, covering: places)
    }
    private static func composited(_ window: NSWindow, to path: String, covering places: [NSRect]) -> Bool {
        guard let shown = window.serverPicture(),
            let img = PrivateView.cover(places, in: shown, of: window.frame.size),
            let png = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])
        else { return false }
        return (try? png.write(to: URL(fileURLWithPath: path), options: .atomic)) != nil
    }

    /// Renders the layer tree (what the compositor shows), because cacheDisplay misses layer-only content.
    private static func render(_ view: NSView, scale: CGFloat, to path: String, covering places: [NSRect] = []) {
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let size = view.bounds.size
        guard let layer = view.layer,
            let ctx = CGContext(
                data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
                bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return }
        ctx.scaleBy(x: scale, y: scale)
        var bg = NSColor.windowBackgroundColor.cgColor
        NSApp.effectiveAppearance.performAsCurrentDrawingAppearance { bg = NSColor.windowBackgroundColor.cgColor }
        ctx.setFillColor(bg)
        ctx.fill(CGRect(origin: .zero, size: size))   // the window frame paints this on screen
        if view.isFlipped {
            ctx.translateBy(x: 0, y: size.height)
            ctx.scaleBy(x: 1, y: -1)
        }
        layer.render(in: ctx)
        guard let drawn = ctx.makeImage(), let img = PrivateView.cover(places, in: drawn, of: size),
            let png = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])
        else { return }
        try? png.write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}

extension NSView {
    @_spi(Window) public func allSubviews<T: NSView>(of type: T.Type) -> [T] {
        subviews.flatMap { ($0 as? T).map { [$0] } ?? [] + $0.allSubviews(of: type) }
    }
}
