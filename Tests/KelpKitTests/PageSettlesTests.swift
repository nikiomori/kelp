import AppKit
import Foundation
import Markdown
import Testing

@testable import AppTestKit
@testable import EditorKit

/// A long page with a lot of Markdown hidden behind what's drawn, as a README with a big table: it comes to rest after
/// every click. One that didn't kept Kelp from ever answering again.
extension PageEditingTests {
    private static let long = 30, short = 32, html = 34, count = 40

    private func longPage() async throws -> CodeEditor {
        let line = "|" + String(repeating: " Any CLI agent, and more |", count: 10) + "\n"
        let long = line + "|" + String(repeating: "---|", count: 10) + "\n" + String(repeating: line, count: 24)
        let words = String(repeating: "Some words that go on over a few lines of the page. ", count: 6)
        let parts = (0..<Self.count).map { part in
            let drawn =
                switch part {
                case Self.long: long
                case Self.short: "| Part | Who |\n|---|---|\n| Copy | Anna |\n"
                case Self.html: "<table>\n" + String(repeating: "<tr><td>A part</td></tr>\n", count: 240) + "</table>\n"
                default: "<p>One \(part)</p>\n"
                }
            return "## Part \(part)\n\n\(words)\n\n\(drawn)\n\(words)\n"
        }
        let editor = page(parts.joined(separator: "\n"), width: 1523, height: 1075)
        editor.textView.window?.orderFront(nil)   // only there a page is scrolled and laid out as it changes
        editor.drawObjects = { objects in
            objects.reduce(into: [:]) { made, object in
                let size = NSSize(width: 700, height: object.source.count > 2500 ? 900 : 30)
                made[object] = PagePicture(image: NSImage(), size: size)
            }
        }
        try await editor.textView.page.pictures.task?.value
        return editor
    }

    /// Clicks each drawn row in turn, which closes the one before.
    @Test func everyDrawnRowOpensAtOnce() async throws {
        let editor = try await longPage(), tv = editor.textView
        // A page that never comes to rest holds the main thread: the run ends here instead of hanging.
        nonisolated(unsafe) var changes = 0
        let watch = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification, object: tv, queue: nil
        ) { _ in
            changes += 1
            if changes > 2000 { fatalError("The page doesn't come to rest: its height changed 2000 times") }
        }
        defer { NotificationCenter.default.removeObserver(watch) }
        let places = tv.page.pictures.shown.map(\.at)
        #expect(places.count == Self.count)
        for (part, at) in places.enumerated() {
            let row = tv.page.map.rows[tv.page.map.row(at: at)]
            let picture = tv.page.pictures.shown.first { $0.at == at }?.picture
            tv.scroll(NSPoint(x: 0, y: max(0, editor.pictureFrame(row, picture).minY - 300)))
            tv.displayIfNeeded()
            let frame = editor.pictureFrame(row, picture), onScreen = frame.minY - tv.visibleRect.minY
            let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            #expect(try click(editor, at: NSPoint(x: frame.minX + 20, y: frame.minY + 10)))
            tv.displayIfNeeded()
            let took = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e9
            #expect(took < 0.3, "part \(part)")   // under 0.1 here; guessing the height took seconds or for ever
            #expect(tv.page.opened?.location == at, "part \(part)")
            // What's clicked stays under the pointer, also when a long table closes above it.
            let top = (tv.gridFrame ?? tv.lineRect(at: at)).minY - tv.visibleRect.minY
            #expect(abs(top - onScreen) <= tv.page.look.sizes.line, "part \(part)")
        }
        #expect(changes < 200)
    }
}
