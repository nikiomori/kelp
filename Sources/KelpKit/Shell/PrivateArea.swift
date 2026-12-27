import AppKit
import SwiftUI

extension View {
    /// For content of the user's that agents may not see (the Passwords tab): an agent can ask for the window's picture
    /// (`kelp shot`), and there this view is painted over.
    package func keptFromAgents() -> some View { background(PrivateArea()) }
}

extension NSView {
    /// The same for a view of AppKit's: the user's web pages, and the list of them.
    package func keepFromAgents() {
        let area = PrivateView(frame: bounds)
        area.autoresizingMask = [.width, .height]
        addSubview(area, positioned: .below, relativeTo: nil)   // it takes no click
    }
}

private struct PrivateArea: NSViewRepresentable {
    func makeNSView(context: Context) -> PrivateView { PrivateView() }
    func updateNSView(_ view: PrivateView, context: Context) {}
}

/// The size and place of what is kept from agents.
final class PrivateView: NSView {
    /// Where an area was that just left a window. The window server's picture can be a frame or a fade behind, so the
    /// place stays covered a moment longer.
    private static var left: [(window: Int, rect: NSRect, at: Date)] = []
    private static let lag: TimeInterval = 1

    override func viewWillMove(toWindow next: NSWindow?) {
        super.viewWillMove(toWindow: next)
        if next !== window { noteLeaving() }
    }
    override func viewDidHide() {
        super.viewDidHide()
        noteLeaving()
    }
    private func noteLeaving() {
        guard let window else { return }
        Self.left.removeAll { Date.now.timeIntervalSince($0.at) > Self.lag }
        Self.left.append((window.windowNumber, convert(bounds, to: nil), .now))
    }

    /// The private places in `window`, in its coordinates.
    static func places(in window: NSWindow) -> [NSRect] {
        let root = window.contentView?.superview ?? window.contentView
        let shown = root?.allSubviews(of: PrivateView.self).filter { !$0.isHiddenOrHasHiddenAncestor } ?? []
        return shown.map { $0.convert($0.bounds, to: nil) }
            + left.filter { $0.window == window.windowNumber && Date.now.timeIntervalSince($0.at) <= lag }.map(\.rect)
    }

    /// `picture` of a window `size` points big with `places` painted over. Nil when it can't be drawn, so no picture
    /// is handed out rather than an uncovered one.
    static func cover(_ places: [NSRect], in picture: CGImage, of size: NSSize) -> CGImage? {
        guard !places.isEmpty else { return picture }
        guard size.width > 0, size.height > 0,
            let context = CGContext(
                data: nil, width: picture.width, height: picture.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        context.scaleBy(x: CGFloat(picture.width) / size.width, y: CGFloat(picture.height) / size.height)
        context.setFillColor(CGColor(gray: 0.5, alpha: 1))
        context.fill(places)
        return context.makeImage()
    }
}
