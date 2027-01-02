import AppKit
import DesignKit
import SwiftUI
import TestSupport
import Testing

@_spi(Window) @testable import KelpKit

/// The window the user works in: a switch that is on is blue there.
final class WindowInUse: NSWindow { override var isKeyWindow: Bool { true } }

/// Writes a picture of the page where KELP_SHOT says, and nothing without it.
@MainActor func picture(
    _ name: String, _ page: some View, width: CGFloat = 1044, height: CGFloat = 760
) async throws {
    let knobs = ProcessInfo.processInfo.environment
    guard let dir = knobs["KELP_SHOT"] else { return }
    let dark = knobs["KELP_SHOT_DARK"] != nil
    // As in the window the user works in: its main button is blue.
    let view = NSHostingView(
        rootView: page.frame(width: width, height: height).environment(\.controlActiveState, .key))
    view.frame = NSRect(x: 0, y: 0, width: width, height: height)
    let window = WindowInUse(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = view
    let end = Date().addingTimeInterval(0.6)
    try await waitFor { Date() >= end }   // what it shows from files loads meanwhile
    view.layoutSubtreeIfNeeded()
    let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: rep)
    // The tab stands on the editor's card, which the picture's empty ground would leave black.
    let picture = NSImage(size: view.bounds.size)
    picture.lockFocus()
    window.appearance?.performAsCurrentDrawingAppearance {
        NSColor.cardGround.setFill()
        view.bounds.fill()
    }
    rep.draw(in: view.bounds)
    picture.unlockFocus()
    let png = picture.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }?.representation(
        using: .png, properties: [:])
    try png?.write(to: URL(fileURLWithPath: "\(dir)/overview-\(name)\(dark ? "-dark" : "").png"))
}

/// A name's colour as it is drawn now, in the name's own look.
@MainActor func drawnInk(_ field: NSTextField) -> NSColor? {
    var ink: NSColor?
    field.effectiveAppearance.performAsCurrentDrawingAppearance { ink = field.textColor?.usingColorSpace(.sRGB) }
    return ink
}
