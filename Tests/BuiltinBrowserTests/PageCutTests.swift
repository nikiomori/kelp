import AppKit
import Core
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

// "Send Part of This Page…": the frame the user drags, the field under it, and the picture the agent gets.

extension OneAtATime {
    @MainActor @Suite(.serialized) struct APartOfAPage {
        /// A white page with a red square, beside the first chat, and the frame asked for over it.
        @MainActor private struct Rig {
            let chats: ChatPagesRig, page: BrowserTab
            var app: AppModel { chats.halves.app }
            var hand: Hand { chats.halves.hand }
            var words: PageWords { page.words }

            init() async throws {
                chats = try ChatPagesRig()
                page = try #require(chats.place.frontPage)
                page.web.loadHTMLString(
                    """
                    <title>Dials</title><body style='margin:0;height:4000px;background:#fff'>
                    <div style='position:absolute;left:100px;top:100px;width:120px;height:80px;background:#f00'></div>
                    """, baseURL: URL(string: "https://dials.example/"))
                #expect(try await waitFor(40) { page.page.title == "Dials" && !page.web.isLoading })
                chats.halves.lay()
                ask()
            }
            func ask() {
                page.sendPart()
                chats.halves.lay()
            }
            /// A place on the page, from its top left corner, in the window.
            func at(_ x: CGFloat, _ y: CGFloat) -> NSPoint { page.web.convert(NSPoint(x: x, y: y), to: nil) }
            func end() { chats.end() }
        }

        /// A frame dragged from any corner opens the field under it, with the keys in it. The agent gets a picture of
        /// what is in the frame, and the page is free again once it is sent.
        @Test(.timeLimit(minutes: 1), arguments: [false, true]) func theFrameIsWhatTheAgentGets(up: Bool) async throws {
            let rig = try await Rig()
            defer { rig.end() }
            let cut = try #require(rig.words.cut), corners = [rig.at(110, 110), rig.at(210, 170)]
            #expect(rig.hand.hit(rig.at(150, 140)) === cut && rig.words.field == nil)
            rig.hand.drag(corners[up ? 1 : 0], corners[up ? 0 : 1])
            #expect(cut.part == NSRect(x: 110, y: 110, width: 100, height: 60))
            let field = try #require(rig.words.field), stands = rig.page.web.convert(field.bounds, from: field)
            #expect(field.name.title == "Chat s1" && stands.minY > 170 && stands.minY < 190)
            #expect((rig.chats.halves.window.firstResponder as? NSView)?.isDescendant(of: field) == true)
            var got: PageBit?
            rig.words.send = { _, bit, _ in
                got = bit
                return true
            }
            click(field.send)
            #expect(try await waitFor { rig.words.field == nil && rig.words.cut == nil } && got == .part)

            let look = try #require(await rig.page.look(at: NSRect(x: 110, y: 110, width: 100, height: 60)))
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cut-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: folder) }
            let file = try #require(await look.save(in: folder))
            let picture = try #require(NSBitmapImageRep(data: Data(contentsOf: URL(fileURLWithPath: file))))
            #expect(abs(CGFloat(picture.pixelsWide) / CGFloat(picture.pixelsHigh) - 100 / 60) < 0.05)
            for x in [2, picture.pixelsWide - 3] {   // the square alone: no white, no line, no dimming
                let color = try #require(picture.colorAt(x: x, y: 2)?.usingColorSpace(.sRGB))
                #expect(color.redComponent > 0.9 && color.greenComponent < 0.2, "\(color)")
            }
        }

        /// Another frame takes the first one's place with what was typed and the chat chosen. A slip leaves the first.
        @Test(.timeLimit(minutes: 1)) func anotherFrameKeepsWhatIsTyped() async throws {
            let rig = try await Rig()
            defer { rig.end() }
            let cut = try #require(rig.words.cut)
            rig.hand.drag(rig.at(110, 110), rig.at(210, 170))
            let field = try #require(rig.words.field), first = cut.part
            field.typed = "Like this"
            let others = rig.words.others()
            try others.choose(try #require(others.words.first { $0.hasPrefix("Chat s2") }))
            rig.hand.drag(rig.at(300, 20), rig.at(304, 24))
            #expect(cut.part == first)
            rig.hand.drag(rig.at(300, 20), rig.at(400, 90))
            #expect(cut.part == NSRect(x: 300, y: 20, width: 100, height: 70))
            #expect(rig.words.field === field && field.typed == "Like this" && field.name.title == "Chat s2")
        }

        /// While the part is on its way the frame stays round what was sent.
        @Test(.timeLimit(minutes: 1)) func theFrameStandsWhileItIsSent() async throws {
            let rig = try await Rig()
            defer { rig.end() }
            let cut = try #require(rig.words.cut)
            rig.hand.drag(rig.at(110, 110), rig.at(210, 170))
            let field = try #require(rig.words.field), first = cut.part
            var isOver = false
            rig.words.send = { _, _, _ in
                #expect(await (try? waitFor(20) { isOver }) == true)
                return false
            }
            click(field.send)
            rig.hand.drag(rig.at(300, 20), rig.at(400, 90))
            #expect(field.isSending && cut.part == first)
            isOver = true
            #expect(try await waitFor { !field.isSending })
            rig.hand.drag(rig.at(300, 20), rig.at(400, 90))
            #expect(cut.part != first && rig.words.field === field)
        }

        /// Esc, the key again, and another page put it away. A slip of the hand doesn't open the field.
        @Test(.timeLimit(minutes: 1), arguments: ["esc", "again", "page"]) func itGoesAway(how: String) async throws {
            let rig = try await Rig()
            defer { rig.end() }
            let cut = try #require(rig.words.cut)
            rig.hand.drag(rig.at(110, 110), rig.at(114, 113))
            #expect(rig.words.field == nil && cut.part == nil)
            switch how {
            case "esc":
                let esc = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                    characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53)
                cut.keyDown(with: try #require(esc))
            case "again": rig.ask()
            default: rig.page.web.loadHTMLString("<title>Other</title>", baseURL: URL(string: "https://other.example/"))
            }
            #expect(try await waitFor(40) { rig.words.cut == nil && cut.superview == nil })
        }

        /// While its agent asks something the part goes to a new chat: the words would be typed into its question.
        @Test(.timeLimit(minutes: 1)) func anAgentThatAsksIsntWrittenTo() async throws {
            let rig = try await Rig()
            defer { rig.end() }
            rig.ask()
            rig.chats.halves.app.sessions[0].status = .waiting
            rig.ask()
            rig.hand.drag(rig.at(110, 110), rig.at(210, 170))
            #expect(rig.words.target?.id.hasPrefix("new:") == true)
        }

        /// A click on the dimmed page, and the ways back to the page, leave the keys with the field, or with the frame.
        @Test(.timeLimit(minutes: 1)) func theKeysStayWithIt() async throws {
            let rig = try await Rig()
            defer { rig.end() }
            let window = rig.chats.halves.window, cut = try #require(rig.words.cut)
            #expect(window.firstResponder === cut)
            window.makeFirstResponder(nil)
            rig.page.focus()
            #expect(window.firstResponder === cut)
            rig.hand.drag(rig.at(110, 110), rig.at(210, 170))
            let field = try #require(rig.words.field), first = cut.part
            var hasKeys: Bool { (window.firstResponder as? NSView)?.isDescendant(of: field) == true }
            for slip in [NSPoint(x: 300, y: 20), NSPoint(x: 303, y: 22)] {
                rig.hand.drag(rig.at(300, 20), rig.at(slip.x, slip.y))
                #expect(hasKeys && cut.part == first)
            }
            window.makeFirstResponder(nil)
            _ = rig.page.control(
                rig.page.address, textView: NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:)))
            #expect(hasKeys)
        }

        /// A page an agent works in is held out of view and put back. The frame is over it again, and drawing one isn't
        /// taking the page from the agent.
        @Test(.timeLimit(minutes: 1)) func anAgentsPageKeepsIt() async throws {
            let rig = try await Rig()
            defer { rig.end() }
            let cut = try #require(rig.words.cut), wide = cut.frame.width, drive = rig.page.watch()
            rig.page.park = try #require(PagePark(rig.page.web))
            rig.page.leavePark()
            let window = rig.chats.halves.window
            window.setContentSize(NSSize(width: window.frame.width + 600, height: window.frame.height))
            rig.chats.halves.lay()
            #expect(cut.frame == rig.page.web.frame && cut.frame.width > wide)
            #expect(rig.hand.hit(rig.at(150, 140)) === cut)
            rig.page.userActed(rig.hand.event(.leftMouseDown, rig.at(150, 140)))
            #expect(!drive.takenOver)
            rig.words.close()
            rig.page.userActed(rig.hand.event(.leftMouseDown, rig.at(150, 140)))
            #expect(drive.takenOver)
        }

        /// The key is for the page looked at over another one, and puts Design Mode away, which takes every drag.
        @Test(.timeLimit(minutes: 1)) func theKeyIsForThePageInSight() async throws {
            let rig = try await Rig()
            defer { rig.end() }
            rig.ask()
            rig.page.toggleDesign()
            rig.app.extensions.run("browser.sendPart")
            #expect(rig.words.cut != nil && !rig.page.designOn)
            rig.app.extensions.run("browser.sendPart")
            #expect(rig.words.cut == nil)
            rig.chats.place.look(at: "https://look.example/")
            let over = try #require(rig.chats.place.glance?.page)
            #expect(try await waitFor { over.page.url != nil })
            rig.app.extensions.run("browser.sendPart")
            #expect(over.words.cut != nil && rig.words.cut == nil)
        }

        /// The chat chosen for something else on the page is kept for a part of it, with what was typed.
        @Test(.timeLimit(minutes: 1)) func theChosenChatIsKept() async throws {
            let rig = try await Rig()
            defer { rig.end() }
            rig.ask()
            rig.words.write(about: .page, to: .chat("s2", title: "Chat s2"), at: .zero)
            #expect(try await waitFor { rig.words.field != nil })
            rig.words.field?.typed = "Like this"
            rig.ask()
            rig.hand.drag(rig.at(110, 110), rig.at(210, 170))
            #expect(rig.words.field?.name.title == "Chat s2" && rig.words.field?.typed == "Like this")
        }

        /// The agent is told where the picture is: Claude Code looks at the file behind "@". Without a picture there is
        /// nothing to tell, and the frame stays for another try.
        @Test(.timeLimit(minutes: 1)) func withoutAPictureNothingIsSent() async throws {
            let rig = try await Rig()
            defer { rig.end() }
            let look = await rig.page.look(at: NSRect(x: 110, y: 110, width: 100, height: 60))
            let target = AskChoices.Target.chat("s1", title: "Chat s1"), page = (name: "Dials", selection: "", text: "")
            let said = await rig.page.handover("Like this", about: .part, on: page, picture: look, to: target)
            #expect(said?.contains("as it looks there: @/") == true && said?.hasPrefix("Like this") == true)
            let cut = try #require(rig.words.cut)
            cut.onPart(NSRect(x: -90, y: -90, width: 50, height: 50))   // nothing of the page is there
            let field = try #require(rig.words.field)
            field.typed = "Like this"
            click(field.send)
            #expect(field.isSending)
            #expect(try await waitFor { !field.isSending })
            #expect(rig.words.field === field && field.typed == "Like this" && rig.words.cut === cut)
        }
    }
}
