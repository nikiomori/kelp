import AppKit
import Core
import DesignKit
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

// The chat for who doesn't see it or doesn't point: what an assistive app reads, and what a right click offers.

extension OneAtATime {
    @MainActor @Suite(.serialized) struct SpokenChat {
        private func chat(_ change: (inout Session) -> Void = { _ in }) -> ChatModel {
            let app = BareApp().app
            var session = Session(
                id: "a", worktreeId: "w", cwd: "/p", command: "claude", agent: "claude", status: .idle)
            change(&session)
            app.sessions = [session]
            return ChatModel(id: "a", app: app)
        }
        /// `view` in a window that isn't shown.
        private func window(_ view: some View) -> NSWindow {
            let host = NSHostingView(rootView: view.frame(width: 420))
            host.frame.size = host.fittingSize
            let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            return window
        }
        private func read(_ window: NSWindow) -> [NSObject] { window.contentView.map(spoken(in:)) ?? [] }

        /// The user's own message says whose it is, and is a heading, so one can be gone to after another.
        @Test func aMessageIsReadAsTheUsersOwn() throws {
            let window = window(PromptBand(text: "Free the slot", model: chat()))
            let message = try #require(read(window).first { $0.spokenWords == "You: Free the slot" })
            // Inside the app only the role's description tells: the role itself says text.
            let heading = NSAccessibility.Role(rawValue: "AXHeading").description(with: nil)
            #expect(message.value(forKey: "accessibilityRoleDescription") as? String == heading)
        }

        /// The pie by the field is read as how full the context is.
        @Test func theContextIsReadAsItsShare() {
            let model = chat()
            let setup = ChatSetup(model: "claude-opus-5-6", context: .init(used: 20_000, window: 200_000))
            model.show(.init(turns: [], more: false, known: true, setup: setup))
            let window = window(ChatFoot(model: model, field: ChatField.Handle()))
            #expect(read(window).contains { $0.spokenWords == "Context 10% full: 20k of 200k tokens" })
        }

        /// Nothing without words stands by the field, until a command's hint follows what is typed.
        @Test func theHintIsReadOnceThereIsOne() {
            let prompt = StartPrompt(placeholder: "Message", accessibilityLabel: "Message")
            func texts() -> Int { prompt.subviews.count { $0 is NSTextField && !$0.isHidden } }
            #expect(texts() == 1)
            (prompt.value, prompt.tail) = ("/review ", "[branch]")
            #expect(texts() == 1 && prompt.subviews.contains { ($0 as? NSTextField)?.stringValue == "[branch]" })
            (prompt.value, prompt.tail) = ("/review main", "")
            #expect(texts() == 0)
        }

        /// What shows beside a message only while it is pointed at is in its menu too.
        @Test(arguments: [
            (SessionConversation.Role.user, "Edit"), (.agent, "Undo Turn…"), (.agent, "Copy Answer")
        ])
        func whatPointingShowsIsInTheMenu(role: SessionConversation.Role, title: String) throws {
            var turn = ChatModel.Turn(
                id: "1", role: role, text: "The queue gives up too early.", at: Date(timeIntervalSince1970: 0))
            turn.ended = Date(timeIntervalSince1970: 60)
            let answer = role == .agent ? ChatAnswer(ended: Date(timeIntervalSince1970: 60), began: nil) : nil
            let model = chat()
            model.turnsKept = [
                .init(session: "a", tree: "t", head: nil, folder: "/p", prompt: "", at: Date(timeIntervalSince1970: 1))
            ]
            let window = window(
                TurnView(
                    turn: turn, model: model, code: .labelColor, answer: answer, place: role == .user ? .start : nil))
            // The chat's own view is asked, as `ChatHost` does: the text under a click has a menu of its own.
            let view = try #require(window.contentView), hand = Hand(window: window)
            let menus = stride(from: 1, to: window.frame.height, by: 4).lazy.compactMap {
                view.menu(for: hand.event(.rightMouseDown, NSPoint(x: 100, y: $0)))
            }
            #expect(menus.contains { $0.items.contains { $0.title == title } })
        }

        /// Quick Look has all pictures of an answer, and all files that wait to be sent, whichever was pressed: its arrow
        /// keys go on from there. One in a quote or a list is one of them.
        @Test func aPictureOpensAmongTheOthers() async throws {
            let folder = tmp(), names = ["one.png", "two.png", "three.png"]
            let picture = try #require(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 30, bitsPerSample: 8, samplesPerPixel: 4,
                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?
                    .representation(using: .png, properties: [:]))
            for name in names { try picture.write(to: folder.appendingPathComponent(name)) }
            let model = chat { $0.cwd = folder.path }
            var row: [String] = [], first: Int?
            model.quickLook = { (row, first) = ($0.map(\.lastPathComponent), $1) }
            let words = "![one.png](one.png)\n\n> ![two.png](two.png)\n\n- ![three.png](three.png)\n\n![Gone](gone.png)"
            let answer = AnswerText(
                turn: "1", blocks: ChatMarkdown.blocks(words), code: .primary, needle: "", model: model)
            let files = ChatFiles(
                files: .constant(names.map { folder.path + "/" + $0 }), model: model, field: ChatField.Handle())
            for window in [window(answer), window(files)] {
                for (index, name) in names.enumerated() {
                    first = nil
                    // Pressed again while it isn't there yet, so one of the picture before may still come.
                    let opened = try await waitFor {
                        read(window).filter { $0.spokenWords == name }.forEach { $0.spokenPress() }
                        return first == index
                    }
                    #expect(opened && row == names && first == index, "\(name): \(row) \(first ?? -1)")
                }
            }
        }

        /// A right click on a picture that waits to be sent offers what it does on every other. A document has no menu.
        @Test(
            arguments: [("a.png", ["Copy Picture", "Save As…", "Open in Preview"]), ("a.pdf", nil)]
                as [(String, [String]?)])
        func aPictureInTheFieldHasItsMenu(name: String, titles: [String]?) throws {
            let window = window(ChatFiles(files: .constant(["/p/" + name]), model: chat(), field: ChatField.Handle()))
            let tile = try #require(read(window).first { $0.spokenWords == name })
            let menu = Hand(window: window).menu(window.convertFromScreen(tile.spokenFrame).spot)
            #expect(menu?.items.map(\.title) == titles)
        }
    }
}
