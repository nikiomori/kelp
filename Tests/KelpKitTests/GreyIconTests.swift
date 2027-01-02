import AppKit
import Testing

@testable import AppTestKit
@_spi(Window) @testable import KelpKit

/// A paused agent's icon is the same picture without its colour: every pixel grey, as light as its colour was, its
/// see-through parts kept and its size the same.
@MainActor @Test func aGreyIconKeepsItsShapeAndLightness() throws {
    let icon = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in
        NSColor(srgbRed: 0.1, green: 0.2, blue: 0.9, alpha: 1).setFill()   // dark blue, left
        NSRect(x: 0, y: 0, width: 8, height: 16).fill()
        NSColor(srgbRed: 1, green: 0.9, blue: 0.2, alpha: 1).setFill()   // light yellow, top right
        NSRect(x: 8, y: 8, width: 8, height: 8).fill()
        return true   // bottom right stays see-through
    }
    let grey = icon.grayscale
    #expect(grey.size == icon.size)
    let rep = try #require(grey.cgImage(forProposedRect: nil, context: nil, hints: nil).map(NSBitmapImageRep.init))
    func at(_ x: Int, _ y: Int) throws -> NSColor { try #require(rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)) }
    let (w, h) = (rep.pixelsWide, rep.pixelsHigh)
    let blue = try at(w / 4, h / 2), yellow = try at(3 * w / 4, h / 4), clear = try at(3 * w / 4, 3 * h / 4)
    for c in [blue, yellow] {
        #expect(abs(c.redComponent - c.greenComponent) < 0.02 && abs(c.greenComponent - c.blueComponent) < 0.02, "\(c)")
        #expect(c.alphaComponent > 0.99)
    }
    #expect(blue.redComponent < 0.4 && yellow.redComponent > 0.7)
    #expect(clear.alphaComponent < 0.01)
}
