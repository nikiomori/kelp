// A part of the page, or the page by its tab, dragged onto a chat. In Design Mode a press that moves picks up the part
// under it; let go in place, it is a click (BrowserTab+Design.swift).
import AppKit
import Core
import DesignKit
import KelpKit
import WebKit

/// The user's press on the page in Design Mode.
@MainActor
final class PartPress {
    let start: NSPoint
    var last: NSEvent
    var lifting = false
    init(_ event: NSEvent) { (start, last) = (event.locationInWindow, event) }
}

/// A part of a page on its way to a chat, which gets what a click on the part sends, and nothing of the page itself.
final class PagePart: ChatGift {
    let image: NSImage
    private let tab: BrowserTab, element: [String: Any], address: String
    init(_ tab: BrowserTab, _ element: [String: Any], _ image: NSImage) {
        (self.tab, self.element, self.image) = (tab, element, image)
        address = tab.web.url?.absoluteString ?? ""
    }

    func goes(to session: String) -> Bool {
        guard let workspace = tab.app.session(session)?.worktreeId else { return false }
        return FileActions(tab.app).agents(in: workspace).contains { $0.id == session }
    }

    func give(to session: String) {
        Task {
            let shot = await BrowserTab.savePNG(image, kind: "design") ?? ""
            tab.send(text(in: tab.app.session(session)?.worktreeId, shot: shot), to: session)
        }
    }

    func text(in workspace: String?, shot: String) -> String {
        tab.designText(element, shot: shot, address: address, in: workspace)
    }
}

/// The page by its tab: dropped on a chat's row, it is given as from the logo in its bar (BrowserGive.swift).
extension BrowserTab: ChatGift {
    func goes(to session: String) -> Bool {
        guard canGive, let screen = app.workbench.place(of: self)?.workspace,
            AgentCatalog.host(app.worktree(screen)) == nil
        else { return false }
        return FileActions(app).agents(in: screen).contains { $0.id == session }
    }
}

extension BrowserTab {
    /// Follows the mouse on the page in Design Mode. Returns nil for an event the page doesn't get: a move with the
    /// button down, which would select its text or drag what the page itself lets be dragged.
    func designMouse(_ event: NSEvent) -> NSEvent? {
        guard event.window === web.window else { return event }
        switch event.type {
        case .leftMouseDown:
            press = nil
            guard web.bounds.contains(web.convert(event.locationInWindow, from: nil)) else { break }
            clicks.note()
            press = PartPress(event)
        case .leftMouseDragged:
            guard let press else { break }
            press.last = event
            let moved = hypot(event.locationInWindow.x - press.start.x, event.locationInWindow.y - press.start.y)
            if !press.lifting, moved > Metrics.gapTight {
                press.lifting = true
                clicks = DesignClicks()   // no longer a click
                Task { await lift(press) }
            }
            return nil
        default: press = nil
        }
        return event
    }

    /// Starts the drag of the part under the press, once the page has said what it is, unless the button is up by then.
    private func lift(_ press: PartPress) async {
        var part: PagePart?
        do {
            let element = try await web.callAsyncJavaScript(
                "return window.__kelpLift ? window.__kelpLift() : null", contentWorld: .page)
            if let element = element as? [String: Any], let image = try await picture(of: element) {
                part = PagePart(self, element, image)
            }
        } catch { NSLog("Design Mode couldn't pick up a part: %@", "\(error)") }
        guard self.press === press, let part else { return lifted(false) }
        self.press = nil
        lifted(true)
        let ended = { [weak self] in
            guard let self else { return }
            lifted(false)
            letGo(press.last)
        }
        app.workbench.drag(part, picture: Self.card(part.image), from: web, with: press.last, ended: ended)
    }

    /// Fades the part in the page while it is dragged.
    private func lifted(_ on: Bool) { web.evaluateJavaScript("window.__kelpLifted && window.__kelpLifted(\(on))") }

    /// The drag took the mouse-up, and the page would think the button still down. It gets one outside its edges, where
    /// nothing is clicked.
    private func letGo(_ event: NSEvent) {
        let up = NSEvent.mouseEvent(
            with: .leftMouseUp, location: web.convert(NSPoint(x: -1, y: -1), to: nil), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: event.windowNumber, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 0)
        if let up { web.mouseUp(with: up) }
    }

    /// The part as it looks on the page, with a little of what is around it.
    func picture(of element: [String: Any]) async throws -> NSImage? {
        guard let frame = element["rect"] as? [String: Double] else { return nil }
        let shot = WKSnapshotConfiguration()
        shot.rect = Self.place(frame, zoom: web.pageZoom).intersection(web.bounds)
        guard !shot.rect.isEmpty else { return nil }
        return try await web.takeSnapshot(configuration: shot)
    }

    /// Where a part is in the tab, with room around it. The page counts in its own pixels, which a scaled page draws
    /// larger or smaller.
    nonisolated static func place(_ rect: [String: Double], zoom: CGFloat) -> CGRect {
        CGRect(
            x: (rect["x"] ?? 0) * zoom, y: (rect["y"] ?? 0) * zoom, width: max(1, rect["w"] ?? 1) * zoom,
            height: max(1, rect["h"] ?? 1) * zoom
        )
        .insetBy(dx: -Metrics.gapWide, dy: -Metrics.gapWide)
    }

    /// The part as a card under the pointer, a little askew, as paper picked up. A large part is drawn smaller, so the
    /// chats stay in sight.
    static func card(_ image: NSImage) -> NSImage {
        let scale = min(1, 320 / max(image.size.width, 1), 200 / max(image.size.height, 1))
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale), room = Metrics.inset
        let whole = NSSize(width: size.width + room * 2, height: size.height + room * 2)
        return NSImage(size: whole, flipped: false) { _ in
            let turn = NSAffineTransform()
            turn.translateX(by: whole.width / 2, yBy: whole.height / 2)
            turn.rotate(byDegrees: 1.5)
            turn.concat()
            let place = NSRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
            let shape = NSBezierPath(roundedRect: place, xRadius: Metrics.radiusMD, yRadius: Metrics.radiusMD)
            NSGraphicsContext.saveGraphicsState()
            NSShadow.floating.set()
            NSColor.white.setFill()
            shape.fill()
            NSGraphicsContext.restoreGraphicsState()
            shape.addClip()
            image.draw(in: place)
            return true
        }
    }
}
