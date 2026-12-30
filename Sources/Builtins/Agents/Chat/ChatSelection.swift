import AppKit
import DesignKit
import KelpKit
import SwiftUI

/// Selecting across the texts of an answer. SwiftUI selects within one text only, so a drag that leaves the one it
/// began in is followed here: the texts are laid out again, only then, to tell which words are between.
/// Limit: SwiftUI selects in text fields in a program linked with macOS 26's SDK, as Kelp says it is (Package.swift).
/// With a later one it has a view of its own, and until this knows that view a drag stays in its text.
struct ChatSelection: NSViewRepresentable {
    let blocks: [ChatMarkdown.Block], pictures: Set<String>

    func makeNSView(context: Context) -> ChatSelectionView { ChatSelectionView() }
    func updateNSView(_ view: ChatSelectionView, context: Context) { view.show(blocks, pictures) }
}

/// Behind an answer, as large as it: draws what is selected and copies it.
final class ChatSelectionView: NSView {
    /// A text, laid out as the field SwiftUI puts over it to select in does.
    @MainActor private struct Laid {
        let field: NSTextField, storage: NSTextStorage, layout = NSLayoutManager(), box: NSTextContainer
        init(_ field: NSTextField) {
            (self.field, storage) = (field, NSTextStorage(attributedString: field.attributedStringValue))
            box = NSTextContainer(size: NSSize(width: field.bounds.width, height: .greatestFiniteMagnitude))
            box.lineFragmentPadding = 2   // a text field's own
            layout.addTextContainer(box)
            storage.addLayoutManager(layout)
            layout.ensureLayout(for: box)
        }
    }
    private var blocks: [ChatMarkdown.Block] = [], pictures: Set<String> = []
    private var laid: [Laid] = []
    private var selected: (from: ChatTextSpot, to: ChatTextSpot)?
    /// The view all the texts are in.
    fileprivate(set) weak var host: NSView?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    /// Clicks are for what is over it.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ blocks: [ChatMarkdown.Block], _ pictures: Set<String>) {
        guard blocks != self.blocks || pictures != self.pictures else { return }
        // Words that come under the selection leave it.
        if !blocks.starts(with: self.blocks.dropLast()) || pictures != self.pictures { clear() }
        (self.blocks, self.pictures) = (blocks, pictures)
        laid = []
    }

    func clear() {
        (selected, laid) = (nil, [])
        needsDisplay = true
    }

    // MARK: The texts

    /// The field of the text that a view takes clicks for: itself, or the one it is the editor of.
    static func field(of view: NSView) -> NSTextField? {
        var view: NSView? = view
        while let now = view, !(now is NSTextField) {
            guard now is NSText || now is NSClipView || now.subviews.contains(where: { $0 is NSText }) else {
                return nil
            }
            view = now.superview
        }
        return (view as? NSTextField).flatMap { $0.isSelectable && !$0.isEditable ? $0 : nil }
    }

    /// Lays the texts out. None if the fields aren't those of its words: then each selects its own words, as SwiftUI
    /// has it.
    private func layTexts() -> [Laid] {
        if !laid.isEmpty, laid.allSatisfy({ $0.field.window != nil && $0.box.size.width == $0.field.bounds.width }) {
            return laid
        }
        var fields: [NSTextField] = []
        func look(in view: NSView) {
            for view in view.subviews {
                if let field = view as? NSTextField, field.isSelectable, !field.isEditable {
                    let middle = convert(NSPoint(x: field.bounds.midX, y: field.bounds.midY), from: field)
                    if middle.y > bounds.minY, middle.y < bounds.maxY { fields.append(field) }
                } else {
                    look(in: view)
                }
            }
        }
        if let host { look(in: host) }
        let texts = ChatMarkdown.texts(blocks) { pictures.contains($0) }
        guard fields.map(\.stringValue) == texts else { return [] }
        laid = fields.map { Laid($0) }
        return laid
    }

    /// The link that `field` has at a point in the window.
    static func link(in field: NSTextField, at point: NSPoint) -> URL? {
        let text = Laid(field), point = field.convert(point, from: nil)
        guard text.storage.length > 0 else { return nil }
        let glyph = text.layout.glyphIndex(for: point, in: text.box)
        let letter = text.layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: text.box)
        guard letter.contains(point) else { return nil }
        let place = text.layout.characterIndexForGlyph(at: glyph)
        return text.storage.attribute(.link, at: place, effectiveRange: nil) as? URL
    }

    /// The place in the texts that is nearest to a point in the window.
    func spot(at point: NSPoint) -> ChatTextSpot? {
        let texts = layTexts(), point = convert(point, from: nil)
        let frames = texts.map { convert($0.field.bounds, from: $0.field) }
        guard let near = frames.indices.min(by: { far(point, frames[$0]) < far(point, frames[$1]) }) else { return nil }
        let text = texts[near], frame = frames[near], length = text.storage.length
        if point.y < frame.minY { return ChatTextSpot(text: near, offset: 0) }
        if point.y > frame.maxY { return ChatTextSpot(text: near, offset: length) }
        var part: CGFloat = 0
        let index = text.layout.characterIndex(
            for: NSPoint(x: point.x - frame.minX, y: point.y - frame.minY), in: text.box,
            fractionOfDistanceBetweenInsertionPoints: &part)
        guard index < length else { return ChatTextSpot(text: near, offset: length) }
        let letter = (text.storage.string as NSString).rangeOfComposedCharacterSequence(at: index)
        return ChatTextSpot(text: near, offset: part > 0.5 ? NSMaxRange(letter) : letter.location)
    }
    /// A text beside the point, however far, is nearer than one over or under it.
    private func far(_ point: NSPoint, _ frame: NSRect) -> CGFloat {
        let across = max(frame.minX - point.x, 0, point.x - frame.maxX)
        let down = max(frame.minY - point.y, 0, point.y - frame.maxY)
        return down * 10_000 + across
    }

    // MARK: Selecting

    func select(from start: ChatTextSpot, to end: ChatTextSpot) {
        selected = start < end ? (start, end) : (end, start)
        needsDisplay = true
    }

    override func resignFirstResponder() -> Bool {
        clear()
        return super.resignFirstResponder()
    }

    /// What is selected, as plain text.
    var text: String {
        guard let selected else { return "" }
        return ChatMarkdown.plain(blocks, from: selected.from, to: selected.to) { pictures.contains($0) }
    }
    @objc func copy(_ sender: Any?) { copyText(text) }

    /// Where the selected words are, in the view.
    private var marks: [NSRect] {
        guard let selected else { return [] }
        return layTexts().enumerated().flatMap { index, text -> [NSRect] in
            guard index >= selected.from.text, index <= selected.to.text else { return [] }
            let start = index == selected.from.text ? selected.from.offset : 0
            let end = index == selected.to.text ? selected.to.offset : text.storage.length
            guard start < end, end <= text.storage.length else { return [] }
            let glyphs = text.layout.glyphRange(
                forCharacterRange: NSRange(start..<end), actualCharacterRange: nil)
            let seen = text.field.visibleRect   // code scrolls sideways
            var rects: [NSRect] = []
            text.layout.enumerateEnclosingRects(
                forGlyphRange: glyphs, withinSelectedGlyphRange: glyphs, in: text.box
            ) { rect, _ in rects.append(rect) }
            return rects.map { convert($0.intersection(seen), from: text.field) }.filter { !$0.isEmpty }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.selectedTextBackgroundColor.setFill()
        for rect in marks { rect.fill(using: .sourceOver) }
    }

    func isSelected(at point: NSPoint) -> Bool {
        let point = convert(point, from: nil)
        return marks.contains { $0.contains(point) }
    }
}

/// A press on an answer's words, watched while the button is down. The text's field follows it too, and selects its own
/// words: those of the others are drawn here. Let go, the whole selection is the answer's.
@MainActor final class ChatDrag {
    private let field: NSTextField, area: ChatSelectionView, start: NSPoint
    private var from: ChatTextSpot?, across = false
    private var monitor: Any?

    /// nil when the press isn't on words of an answer.
    init?(on view: NSView, at point: NSPoint, in host: NSView) {
        guard let field = ChatSelectionView.field(of: view), let area = Self.area(at: point, in: host) else {
            return nil
        }
        area.host = host
        (self.field, self.area, start) = (field, area, point)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated { self?.follow(event) }   // local monitors run on the main thread
            return event
        }
    }

    /// The answer's under a point in the window.
    static func area(at point: NSPoint, in host: NSView) -> ChatSelectionView? {
        areas(in: host).first { $0.bounds.contains($0.convert(point, from: nil)) }
    }

    static func areas(in view: NSView) -> [ChatSelectionView] {
        view.subviews.flatMap { ($0 as? ChatSelectionView).map { [$0] } ?? areas(in: $0) }
    }

    private func follow(_ event: NSEvent) {
        if event.type == .leftMouseUp { return finish() }
        let point = event.locationInWindow
        guard across || !field.bounds.contains(field.convert(point, from: nil)) else { return }
        if from == nil { from = area.spot(at: start) }
        guard let from, let to = area.spot(at: point) else { return }
        across = to.text != from.text
        if across { area.select(from: from, to: to) } else { area.clear() }
    }

    private func finish() {
        end()
        guard across else { return }
        // Once the field has let go of the button.
        Task { [area] in area.window?.makeFirstResponder(area) }
    }

    func end() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
