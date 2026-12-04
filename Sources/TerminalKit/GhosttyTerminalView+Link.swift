import AppKit
import GhosttyKit

/// What ⌘-click would open under the pointer, said while ⌘ is held (`onLinkHover`).
extension GhosttyTerminalView {
    /// Ghostty's link under the pointer changed ("" off one). Ghostty says so from inside `ghostty_surface_mouse_pos`,
    /// with the surface locked, and `refreshLink` reads the screen's text (`word(at:)`), which waits for that lock: so
    /// it runs after the call returns, or ⌘ held over the terminal froze the app.
    func overLink(_ url: String) {
        ghosttyLink = url
        Task { @MainActor [weak self] in self?.refreshLink() }
    }
    /// While ⌘ is held, says what ⌘-click would open under the pointer (`onLinkHover`), and over a path the app opens
    /// gives it the hand and the underline Ghostty shows on its own links.
    func refreshLink() {
        var shown = "", under = NSRect.zero
        if NSEvent.modifierFlags.contains(.command), let window {
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            if !ghosttyLink.isEmpty {
                shown = ghosttyLink
            } else if bounds.contains(point), let hit = word(at: point) {
                if lastWord?.texts != hit.texts { lookUp(hit.texts) }
                shown = lastWord?.path ?? ""
                under = NSRect(x: hit.rect.minX, y: hit.rect.minY + 1, width: hit.rect.width, height: 1)
            }
        } else {
            lastWord = nil   // a file made since is found at the next ⌘
        }
        let onPath = !shown.isEmpty && shown != ghosttyLink
        underline.isHidden = !onPath
        if onPath {
            underline.frame = under
            effectiveAppearance.performAsCurrentDrawingAppearance {
                underline.layer?.backgroundColor = NSColor.labelColor.cgColor
            }
        }
        if onPath != overPath {
            overPath = onPath
            window?.invalidateCursorRects(for: self)
        }
        guard shown != shownLink else { return }
        shownLink = shown
        onLinkHover?(shown)
    }
    /// Asks the app once a word for its path, which may take a while (it stats files): the pill and underline show when
    /// the answer comes, if ⌘ is still held over that word. `refreshLink` then runs in its own task, not inside a
    /// Ghostty callback.
    private func lookUp(_ texts: [String]) {
        lastWord = (texts, nil)
        Task { @MainActor [weak self] in
            guard let path = await self?.onPathAt?(texts), let self, lastWord?.texts == texts else { return }
            lastWord = (texts, path)   // not after the pointer moved on or ⌘ was let go (that clears lastWord)
            refreshLink()
        }
    }
    /// A click does what the pill said, so it goes until the pointer moves again: what opens may take the focus, and
    /// ⌘'s release would go to another view.
    func endLink() {
        underline.isHidden = true
        if overPath {
            overPath = false
            window?.invalidateCursorRects(for: self)
        }
        guard !shownLink.isEmpty else { return }
        shownLink = ""
        onLinkHover?("")
    }

    /// The run of characters under `point` up to blanks and brackets, with its parts on the rows it wraps onto — so
    /// "App.swift:12:5" stays whole (Ghostty's own words stop at ":"), and so does a path Claude Code broke in two.
    /// `texts`: the joined word first, then the row's own part (see `TerminalCopy.wrappedWord`); `rect`: that part.
    public func word(at point: NSPoint) -> (texts: [String], rect: NSRect)? {
        guard let surface else { return nil }
        let size = ghostty_surface_size(surface), scale = window?.backingScaleFactor ?? 2
        let cw = Double(size.cell_width_px) / scale, ch = Double(size.cell_height_px) / scale
        guard cw > 0, ch > 0, size.columns > 0 else { return nil }
        let padX = Self.padX, padY = Self.padY
        let col = Int((point.x - padX) / cw), row = Int((bounds.height - point.y - padY) / ch)
        guard row >= 0, row < Int(size.rows), col >= 0, col < Int(size.columns) else { return nil }
        let rowText = { (index: Int) -> String? in
            guard index >= 0, index < Int(size.rows) else { return nil }
            var text = ghostty_text_s()
            let left = ghostty_point_s(
                tag: GHOSTTY_POINT_VIEWPORT, coord: GHOSTTY_POINT_COORD_EXACT, x: 0, y: UInt32(index))
            let right = ghostty_point_s(
                tag: GHOSTTY_POINT_VIEWPORT, coord: GHOSTTY_POINT_COORD_EXACT, x: UInt32(size.columns - 1),
                y: UInt32(index))
            let sel = ghostty_selection_s(top_left: left, bottom_right: right, rectangle: false)
            guard ghostty_surface_read_text(surface, sel, &text) else { return nil }
            defer { ghostty_surface_free_text(surface, &text) }
            return String(cString: text.text)
        }
        guard let wrapped = TerminalCopy.wrappedWord(rows: rowText, row: row, at: col, columns: Int(size.columns))
        else {
            return nil
        }
        let rect = NSRect(
            x: padX + Double(wrapped.start) * cw, y: bounds.height - padY - Double(row + 1) * ch,
            width: Double(wrapped.width) * cw,
            height: ch)
        return (wrapped.texts, rect)
    }
}
