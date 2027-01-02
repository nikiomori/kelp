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
@testable import KelpWindow

// The field under the words selected on a page, to write to the chat beside it, and under what "Send to…" was chosen for.

struct Sent: Equatable { let typed: String, bit: PageBit, target: String }

extension OneAtATime {
    @MainActor @Suite(.serialized) struct SelectedWords {
        /// A page with one word to select, beside the first chat.
        @MainActor private struct Rig {
            let chats: ChatPagesRig, page: BrowserTab
            var field: WordsField? { page.words.field }
            var entry: NSTextField? { field?.allSubviews(of: NSTextField.self).first(where: \.isEditable) }

            init() async throws {
                chats = try ChatPagesRig()
                page = try #require(chats.place.frontPage)
                page.wakeForAgent()
                page.web.loadHTMLString(
                    "<body style='margin:0;font:40px Menlo'><div style='padding:100px'>halyard</div>"
                        + "<div style='height:4000px'></div>",
                    baseURL: URL(string: "https://boats.example/ropes"))
                #expect(try await waitFor(20) { page.page.url?.host == "boats.example" && !page.web.isLoading })
                chats.halves.lay()
            }
            func end() { chats.end() }
            /// A double click on the word, by the mouse.
            func select() {
                let at = page.web.convert(NSPoint(x: 150, y: 125), to: nil)
                for clicks in 1...2 {
                    page.web.mouseDown(with: chats.halves.hand.event(.leftMouseDown, at, clicks: clicks))
                    page.web.mouseUp(with: chats.halves.hand.event(.leftMouseUp, at, clicks: clicks))
                }
            }
            func type(_ text: String) { entry?.stringValue = text }
            func says(_ words: String) {
                page.words.heard(["words": words, "at": [100.0, 100.0, 80.0, 20.0]])
            }
        }

        /// It comes under the words with the chat's name in it, goes along with a scroll, and leaves with the selection.
        @Test(.timeLimit(minutes: 1)) func itStandsUnderTheWords() async throws {
            let rig = try await Rig()
            defer { rig.end() }
            let keys = rig.chats.halves.window.firstResponder
            rig.select()
            #expect(try await waitFor { rig.field != nil })
            let field = try #require(rig.field), web = rig.page.web
            let top = web.convert(field.bounds, from: field).minY
            #expect(top > 140 && top < 200)
            #expect(rig.chats.halves.window.firstResponder === keys || keys == nil)
            #expect(field.name.title == "Chat s1")
            #expect(rig.chats.halves.window.makeFirstResponder(rig.entry))   // the words stay selected meanwhile
            _ = try await web.evaluateJavaScript("scrollTo(0, 60)")
            #expect(try await waitFor { web.convert(field.bounds, from: field).minY == top - 60 })
            _ = try await web.evaluateJavaScript("getSelection().removeAllRanges()")
            #expect(try await waitFor { rig.field == nil })
        }

        /// Send gives the chat the words and what was typed, and it goes. Not sent, it stays with what was typed.
        @Test(.timeLimit(minutes: 1)) func itSendsTheWordsToItsChat() async throws {
            let rig = try await Rig()
            defer { rig.end() }
            var sent: [Sent] = [], arrives = false
            rig.page.words.send = {
                sent.append(Sent(typed: $0, bit: $1, target: $2.id))
                return arrives
            }
            rig.says("halyard")
            rig.type("  What is it? ")
            click(try #require(rig.field?.send))
            #expect(try await waitFor { sent.count == 1 && rig.field?.isSending == false })
            #expect(
                sent == [Sent(typed: "What is it?", bit: .words("halyard"), target: "chat:s1")]
                    && rig.field?.typed == "What is it?")
            rig.type("")
            arrives = true
            click(try #require(rig.field?.send))
            #expect(try await waitFor { rig.field == nil })
            #expect(sent.last == Sent(typed: "", bit: .words("halyard"), target: "chat:s1"))
        }

        /// While the words are on their way, others selected don't take their field.
        @Test(.timeLimit(minutes: 1)) func theFieldStaysWhileItSends() async throws {
            let rig = try await Rig()
            defer { rig.end() }
            var arrives = false
            rig.page.words.send = { _, _, _ in (try? await waitFor(20) { arrives }) == true }
            rig.says("halyard")
            let field = try #require(rig.field), stood = field.frame
            click(field.send)
            #expect(field.isSending)
            rig.page.words.heard(["words": "sheet", "at": [300.0, 300.0, 80.0, 20.0]])
            #expect(field.frame == stood)
            arrives = true
            #expect(try await waitFor { rig.field == nil })
        }

        /// What was typed isn't lost by a click in the page. An empty field goes with the selection.
        @Test(.timeLimit(minutes: 1)) func whatWasTypedStays() async throws {
            let rig = try await Rig()
            defer { rig.end() }
            rig.says("halyard")
            rig.type("Why")
            rig.page.words.heard([:])
            #expect(rig.field?.typed == "Why")
            rig.type("")
            rig.page.words.heard([:])
            #expect(rig.field == nil)
        }

        /// Only with a chat beside that can take words, and only for the one it names.
        @Test(.timeLimit(minutes: 1)) func itIsForTheChatInSight() async throws {
            let rig = try await Rig(), app = rig.chats.halves.delegate.app
            defer { rig.end() }
            let at = try #require(app.sessions.firstIndex { $0.id == "s1" })
            app.sessions[at].status = .waiting
            rig.says("halyard")
            #expect(rig.field == nil)
            app.sessions[at].status = .idle
            rig.says("halyard")
            #expect(rig.field != nil)
            rig.chats.halves.see(.web)
            #expect(try await waitFor { rig.field == nil })
            rig.says("halyard")
            #expect(rig.field == nil)
        }

        @Test(arguments: [
            (NSRect(x: 100, y: 100, width: 80, height: 20), NSPoint(x: 100, y: 126)),   // under
            (NSRect(x: 700, y: 100, width: 80, height: 20), NSPoint(x: 348, y: 126)),   // not past the edge
            (NSRect(x: 100, y: 560, width: 80, height: 20), NSPoint(x: 100, y: 514)),   // over
            (NSRect(x: 0, y: -300, width: 800, height: 1200), NSPoint(x: 12, y: 548))   // all of the page
        ])
        func itHasAPlace(words: NSRect, place: NSPoint) {
            #expect(
                WordsField.stand(under: words, in: NSSize(width: 800, height: 600), height: 40)
                    == NSRect(origin: place, size: NSSize(width: 440, height: 40)))
        }
    }
}

@Test func selectedWordsAloneAreAMessage() {
    let sent = BrowserTab.handover("", on: "Ropes https://x.example/", selection: "halyard", text: "all", file: nil)
    #expect(sent.hasPrefix("I’m on this page") && sent.contains("> halyard") && sent.contains("#:~:text="))
}
