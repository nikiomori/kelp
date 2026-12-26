import AppKit
import Core
import DesignKit
import TerminalKit
import WebKit
import WorkbenchKit

extension AppDelegate {
    static func menuItem(_ key: String, _ mods: NSEvent.ModifierFlags, in menu: NSMenu? = NSApp.mainMenu) -> NSMenuItem?
    {
        for i in menu?.items ?? [] {
            if let found = menuItem(key, mods, in: i.submenu) { return found }
            let modifiers = i.keyEquivalentModifierMask.union(
                i.keyEquivalent != i.keyEquivalent.lowercased() ? .shift : [])
            if i.keyEquivalent.lowercased() == key.lowercased(),
                modifiers.intersection([.command, .shift, .option, .control]) == mods
            {
                return i
            }
        }
        return nil
    }

    #if DEBUG
        /// Draws `window` as "<name>-001.png", "<name>-002.png"… `every` seconds apart, then calls `done`.
        func film(
            _ window: NSWindow, frames: Int, every: Double, path: String, frame: Int = 1,
            then done: @escaping @MainActor () -> Void
        ) {
            guard frame <= frames else { return done() }
            Self.snap(window, to: path.replacingOccurrences(of: ".png", with: String(format: "-%03d.png", frame)))
            RunLoop.main.add(
                Timer(timeInterval: every, repeats: false) { [self] _ in
                    // A Timer on the main run loop fires on the main thread.
                    MainActor.assumeIsolated {
                        film(window, frames: frames, every: every, path: path, frame: frame + 1, then: done)
                    }
                }, forMode: .common)
        }
    #endif

    /// Saves the window as the window server composites it (`serverPicture`), including the macOS 26 materials
    /// (sidebar, inspector, glass) and web content, which the layer render draws white or not at all. The layer render
    /// stays as the fallback. `covering` are the places painted over (`PrivateView.places`).
    static func snap(_ window: NSWindow, to path: String, covering places: [NSRect] = []) {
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
    static func render(_ view: NSView, scale: CGFloat, to path: String, covering places: [NSRect] = []) {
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

    #if DEBUG
        /// Clicks a visible label's text or a button's title or tooltip (looking in a sheet over the window first), or
        /// "@x,y", a point in the window from its top-left corner (SwiftUI content has no labels). A "2:" prefix
        /// double-clicks (to rename a row in place).
        func click(text spec: String) {
            // With KELP_SNAPSHOT_WINDOW=settings the clicks go to that window, and "@x,y" counts from its top left.
            let inSettings = ProcessInfo.processInfo.environment["KELP_SNAPSHOT_WINDOW"] == "settings"
            guard let main = (inSettings ? SettingsWindow.window : nil) ?? main.window else { return }
            let label = spec.hasPrefix("2:") ? String(spec.dropFirst(2)) : spec
            let window =
                main.attachedSheet.flatMap { sheet in
                    let inside = sheet.contentView
                    let named =
                        inside?.allSubviews(of: NSButton.self).contains { $0.title == label } == true
                        || inside?.allSubviews(of: NSTextField.self).contains { $0.stringValue == label } == true
                    return named ? sheet : nil
                } ?? main
            guard let root = window.contentView?.superview else { return }
            // In an app in the background, the sheet's first click would only make it key, so make it key first.
            if window !== main { window.makeKey() }
            let point: NSPoint
            var queued = false   // a button tracks the mouse until its mouse-up, which has to be in the queue already
            let double = spec.hasPrefix("2:")
            var text = double ? String(spec.dropFirst(2)) : spec
            // "r@x,y" and "r:label" are right clicks (for context menus); "c@x,y" and "c:label" hold ⌘ (a terminal's
            // ⌘-click opens the path or link under it)
            let right = text.hasPrefix("r@") || text.hasPrefix("r:")
            let command = text.hasPrefix("c@") || text.hasPrefix("c:")
            if right || command { text = String(text.dropFirst(text.dropFirst().hasPrefix(":") ? 2 : 1)) }
            if text.hasPrefix("@"), case let xy = text.dropFirst().split(separator: ",").compactMap({ Double($0) }),
                xy.count == 2
            {
                point = NSPoint(x: xy[0], y: window.frame.height - xy[1])
                // The Settings list is a table, which waits for its mouse-up, and so does a button.
                queued = inSettings || root.hitTest(root.convert(point, from: nil)) is NSButton
            } else if let field = root.allSubviews(of: NSTextField.self)
                .first(where: { $0.stringValue == text && $0.window != nil && !$0.isHiddenOrHasHiddenAncestor })
            {
                point = field.convert(NSPoint(x: field.bounds.midX, y: field.bounds.midY), to: nil)
            } else if let button = root.allSubviews(of: NSButton.self).first(where: {
                ($0.title == text || $0.toolTip == text) && $0.window != nil && !$0.isHiddenOrHasHiddenAncestor
            }) {
                // Click near the button's left edge, because a checkbox stretched over a form has only its box and
                // title there.
                let left = button.bounds.minX + min(10, button.bounds.width / 2)
                point = button.convert(NSPoint(x: left, y: button.bounds.midY), to: nil)
                queued = true
            } else {
                print("CLICK no \(text)")
                return
            }
            // A real click makes what it hits the first responder, but a window in the background (launched from a
            // shell) doesn't, so do it here.
            var hit = root.hitTest(root.convert(point, from: nil))
            while let view = hit, !view.acceptsFirstResponder { hit = view.superview }
            if let hit { window.makeFirstResponder(hit) }
            // KELP_MENU with a right click asks the view under the point for its menu (a table notes the row), or the
            // nearest view around it that has one, lets the menu's delegate build it, and chooses the item. A
            // synthesized right click shows no menu in an app in the background.
            if right, let title = ProcessInfo.processInfo.environment["KELP_MENU"], let view = hit,
                let event = NSEvent.mouseEvent(
                    with: .rightMouseDown, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: 1),
                let menu = view.rightClickMenu(for: event)
            {
                menu.delegate?.menuNeedsUpdate?(menu)
                let index = menu.items.firstIndex { $0.title == title }
                print("MENU \(title): \(index.map { _ in "chosen" } ?? "not in \(menu.items.map(\.title))")")
                if let index { menu.performActionForItem(at: index) }
                return
            }
            for count in double ? [1, 2] : [1] {
                for type in right ? [NSEvent.EventType.rightMouseDown, .rightMouseUp] : [.leftMouseDown, .leftMouseUp] {
                    guard
                        let event = NSEvent.mouseEvent(
                            with: type, location: point, modifierFlags: command ? [.command] : [],
                            timestamp: ProcessInfo.processInfo.systemUptime,
                            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count,
                            pressure: 1)
                    else { continue }
                    // Queued, so a table's mouse-down tracking finds its mouse-up instead of waiting for a real one.
                    if double || queued { NSApp.postEvent(event, atStart: false) } else { NSApp.sendEvent(event) }
                }
            }
            print("CLICK \(text) → workspace \(app.worktree(app.workbench.workspaceId)?.displayName ?? "-")")
        }
    #endif
}

extension NSView {
    func allSubviews<T: NSView>(of type: T.Type) -> [T] {
        subviews.flatMap { ($0 as? T).map { [$0] } ?? [] + $0.allSubviews(of: type) }
    }
}

#if DEBUG
    extension NSView {
        /// The menu a right click here shows: this view's own, or the nearest superview's, since a view without one
        /// passes the click up (a terminal's text has its pane's menu).
        func rightClickMenu(for event: NSEvent) -> NSMenu? {
            sequence(first: self, next: \.superview).lazy.compactMap { $0.menu(for: event) }.first
        }
    }

    extension NSWindow {
        /// KELP_SNAPSHOT_KEY: every window but a panel answers `isKeyWindow` with yes, so what Kelp draws differently
        /// in the window in front (the sidebar's chosen row, the shown profile's plate) shows as the user sees it. A
        /// snapshot's app stays in the background, where no window is key, and making it active would take the keys.
        static func drawnAsKey() {
            guard let real = class_getInstanceMethod(NSWindow.self, #selector(getter: NSWindow.isKeyWindow)),
                let stand = class_getInstanceMethod(NSWindow.self, #selector(getter: NSWindow.snapshotKey))
            else { return }
            method_exchangeImplementations(real, stand)
        }
        @objc private var snapshotKey: Bool { !(self is NSPanel) }
    }
#endif
