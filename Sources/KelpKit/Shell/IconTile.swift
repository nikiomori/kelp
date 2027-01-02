import AppKit
import Core
import DesignKit
import SwiftUI

/// The small rounded tiles that agents and projects show as (sidebar, tabs, menus), so every row's icon has the same
/// size and shape. A tile is an app's icon filling it without the margin macOS draws around it, or the name's initial
/// on a colour.
@MainActor
package enum IconTile {
    nonisolated static let side: CGFloat = 32

    /// A tile's shape in `rect`: its corners continuous, as the system's app icons and Kelp's plates are, with the
    /// radius of an app icon's (7 on 32).
    nonisolated static func shape(_ rect: NSRect) -> NSBezierPath {
        NSBezierPath(
            cgPath: RoundedRectangle(cornerRadius: rect.width * 7 / 32, style: .continuous).path(in: rect).cgPath)
    }

    /// A Mac app's icon cropped to its body: on the Big Sur grid the body is 824 of the 1024-point canvas.
    static func app(_ icon: NSImage) -> NSImage {
        let img = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSGraphicsContext.saveGraphicsState()
            shape(rect).addClip()
            let grow = rect.width * (1024.0 / 824.0 - 1) / 2
            icon.draw(in: rect.insetBy(dx: -grow, dy: -grow))
            NSGraphicsContext.restoreGraphicsState()
            edge(rect)
            return true
        }
        img.cacheMode = .never   // the edge is drawn again for each appearance
        return img
    }

    /// Draws a hairline just inside each tile's edge. With it, a black logo on a dark row and a white logo on a light
    /// row read as tiles of the same shape, not as loose marks next to bright squares.
    static func edge(_ rect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.14).setStroke()
        let line = shape(rect.insetBy(dx: 0.25, dy: 0.25))
        line.lineWidth = 0.5
        line.stroke()
    }

    /// A tile for a name. With `color`, it shows the initial in white on that colour (an agent's brand). Otherwise it
    /// shows the initials ("AS" for AgroStorage) in a quiet hue on a tint of that hue, using `hue` or a hue picked from
    /// the name (the same name always gets the same hue). The hues leave out orange, red and green, because next to a
    /// row's status marks those mean asking, failed and done. With `glyph`, that template image stands in for the
    /// letters, in the hue (a Kelp profile's icon).
    static func letter(
        _ name: String, color: NSColor? = nil, hue chosen: Hue? = nil, glyph: NSImage? = nil, size: CGFloat = side
    ) -> NSImage {
        let text =
            color == nil
            ? initials(name) : name.first { $0.isLetter || $0.isNumber }.map { String($0).uppercased() } ?? "?"
        let hue = chosen ?? hue(name)
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let dark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            (color ?? hue.tint(dark)).setFill()
            shape(rect).fill()
            let ink = color == nil ? hue.ink(dark) : NSColor.white
            if let glyph, let context = NSGraphicsContext.current?.cgContext {
                let box = rect.insetBy(dx: rect.width * 0.2, dy: rect.height * 0.2)
                context.beginTransparencyLayer(in: box, auxiliaryInfo: nil)   // the template, painted in the ink
                glyph.draw(in: box)
                ink.set()
                box.fill(using: .sourceAtop)
                context.endTransparencyLayer()
                return true
            }
            let label = NSAttributedString(
                string: text,
                attributes: [
                    .font: NSFont.systemFont(ofSize: rect.height * (text.count > 1 ? 0.5 : 0.62), weight: .bold),
                    .foregroundColor: ink
                ])
            let extent = label.size()
            label.draw(at: NSPoint(x: rect.midX - extent.width / 2, y: rect.midY - extent.height / 2))
            return true
        }
        img.cacheMode = .never   // drawn again for each appearance, so one tile serves light and dark rows
        img.accessibilityDescription = name
        return img
    }

    /// A web site: its first letter in white on the hue its name always gets. "www." is no part of the name.
    package static func site(_ host: String, size: CGFloat) -> NSImage {
        let name = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        return letter(name, color: hue(name).ink(false), size: size)
    }

    /// A site's own icon as it is, but one that is a dark mark on nothing (GitHub's) stands on a light tile in a dark
    /// theme, which would hide it.
    package static func legible(_ icon: NSImage) -> NSImage {
        guard let tone = AgentIcons.luminance(icon), tone < 0.35 else { return icon }
        let img = NSImage(size: icon.size, flipped: false) { rect in
            let dark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            if dark {
                NSColor(white: 0.96, alpha: 1).setFill()
                shape(rect).fill()
            }
            icon.draw(in: dark ? rect.insetBy(dx: rect.width / 8, dy: rect.height / 8) : rect)
            return true
        }
        img.cacheMode = .never   // drawn again for each appearance
        return img
    }

    /// A person (a commit's author): their initial in the label's colour on a circle of the tile's hue for the name,
    /// because white letters on a bright colour were about 2:1.
    package static func person(_ name: String, size: CGFloat) -> NSImage {
        let hue = hue(name), initial = name.first.map { String($0).uppercased() } ?? "?"
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let dark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            hue.tint(dark).setFill()
            NSBezierPath(ovalIn: rect).fill()
            let letter = NSAttributedString(
                string: initial,
                attributes: [
                    .font: NSFont.systemFont(ofSize: rect.height * 0.5, weight: .semibold),
                    .foregroundColor: NSColor.labelColor
                ])
            let extent = letter.size()
            letter.draw(at: NSPoint(x: rect.midX - extent.width / 2, y: rect.midY - extent.height / 2))
            return true
        }
        img.cacheMode = .never   // drawn again for each appearance
        img.accessibilityDescription = name
        return img
    }

    /// The hue a name always gets.
    static func hue(_ name: String) -> Hue {
        hues[name.unicodeScalars.reduce(0) { $0 + Int($1.value) } % hues.count]
    }

    /// The first letters of the first two words: "AgroStorage" gives AS, "kelp-extensions" KE, "vangersert" V.
    static func initials(_ name: String) -> String {
        var words: [String] = [], word = ""
        for character in name {
            let starts = character.isUppercase && word.last?.isLowercase == true   // camelCase
            if !(character.isLetter || character.isNumber) || starts {
                if !word.isEmpty { words.append(word) }
                word = ""
            }
            if character.isLetter || character.isNumber { word.append(character) }
        }
        if !word.isEmpty { words.append(word) }
        let lettered = words.filter { $0.first?.isLetter == true }
        let out = (lettered.isEmpty ? words : lettered).prefix(2).compactMap(\.first).map { String($0).uppercased() }
            .joined()
        return out.isEmpty ? "?" : out
    }

    /// A tile's colours in both appearances: the letter (at least 4.5:1 against the tint) and the tint under it.
    @_spi(Window) public struct Hue {
        let dark: Int, light: Int, gray: Bool
        func ink(_ dark: Bool) -> NSColor {
            NSColor(hex: dark ? self.dark : light)
        }
        /// The letter's colour in whichever appearance it's drawn in.
        @_spi(Window) public var color: NSColor { .dynamic(light: ink(false), dark: ink(true)) }
        func tint(_ dark: Bool) -> NSColor {
            gray
                ? (dark ? NSColor.white.withAlphaComponent(0.1) : NSColor.black.withAlphaComponent(0.08))
                : ink(dark).withAlphaComponent(dark ? 0.18 : 0.14)
        }
    }
    private static let hues = [
        ProjectColor.blue.hue, ProjectColor.indigo.hue, ProjectColor.purple.hue, ProjectColor.teal.hue,
        ProjectColor.brown.hue, Hue(dark: 0xC7C7CC, light: 0x48484A, gray: true)
    ]
}

extension NSImage {
    /// The same picture without its colour, at the same size (for a paused agent's icon), as sharp as the context it is
    /// asked for in, when there is one (`ProjectIcon.greyed`). Drawn into a grey bitmap: a Core Image context did the
    /// same for 166 MB of Metal libraries, and the two differ by at most 4 of 255 in a channel.
    @MainActor var grayscale: NSImage {
        guard let cg = cgImage(forProposedRect: nil, context: .current, hints: nil),
            let grey = CGContext(
                data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return self }
        grey.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        return grey.makeImage().map { NSImage(cgImage: $0, size: size) } ?? self
    }
}

extension NSImage {
    /// A copy drawn at `side` points square.
    @_spi(Window) public func resized(_ side: CGFloat) -> NSImage {
        let img = copy() as? NSImage ?? self
        img.size = NSSize(width: side, height: side)
        return img
    }
}

extension FileChange {
    /// VS Code's status letter and colour, as Files and the diff's file list show it. The colours are text shades,
    /// because they colour names too.
    package var badge: (String, NSColor) {
        let letter =
            conflicted
            ? "!"
            : untracked ? "U" : (index == "D" || worktree == "D") ? "D" : index == "A" ? "A" : index == "R" ? "R" : "M"
        return (letter, .gitLetter(letter))
    }
}
