import AppKit
import UniformTypeIdentifiers

/// Puts one string on the clipboard, in place of what was there.
@MainActor
public func copyText(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

/// Puts a picture on the clipboard as the bytes of its file (so a GIF keeps its frames), and also as PNG, for apps and
/// agents that only read PNG.
@MainActor
public func copyPicture(_ image: NSImage, bytes: Data?, type: UTType?) {
    let item = NSPasteboardItem()
    if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
        let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    {
        item.setData(png, forType: .png)
    }
    if let type, let bytes { item.setData(bytes, forType: NSPasteboard.PasteboardType(type.identifier)) }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.writeObjects([item])
}
