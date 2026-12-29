import AppKit
import Foundation
import TestSupport
import Testing
import WebKit

@testable import BuiltinBrowser
@testable import KelpApp

extension OneAtATime {
    /// Where what was typed leads once the address made of it failed.
    @MainActor @Suite(.serialized) struct TypedAddressTests {
        /// A server without https opens without it, if the user didn't ask for https.
        @Test(.timeLimit(minutes: 1)) func aServerWithoutHTTPSOpens() async throws {
            let (server, address) = try await serving { _ in http("<title>Nas</title>") }
            let rig = try AskRig(), tab = rig.tab, port = try #require(URL(string: address)?.port)
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                BrowserHistory.forget("http://me@localhost:\(port)/")
            }
            // With a name before it Kelp doesn't take it for this Mac's own, and tries https as for any other host.
            tab.load("me@localhost:\(port)/")
            #expect(try await waitFor { tab.page.title == "Nas" && tab.page.url?.scheme == "http" })
            #expect(tab.loadError == nil)

            tab.load("https://localhost:\(port)/")
            #expect(try await waitFor { tab.loadError != nil })
            #expect(tab.failed?.scheme == "https")
        }

        /// Line breaks that came along with a pasted address aren't a part of it.
        @Test(arguments: ["http://127.0.0.1:9/tide\n", "http://127.0.0.1:9/\r\ntide"])
        func aPastedAddressOpensWithoutItsLineBreaks(pasted: String) throws {
            let rig = try AskRig(), field = rig.tab.address
            defer { rig.window.orderOut(nil) }
            field.stringValue = pasted
            rig.tab.go()
            #expect(field.stringValue == "http://127.0.0.1:9/tide")
        }

        /// An address is completed as its letters are typed, again after a deletion too. What was pasted, and what a
        /// deletion left, stays as it is.
        @Test func onlyTypingIsCompleted() throws {
            let rig = try AskRig(), known = KnownPages(["claude"])
            defer {
                rig.place.closeSuggestions()
                rig.window.orderOut(nil)
                known.end()
            }
            known.visited(["https://tides.example/harbour/57"])
            let tab = try #require(rig.place.open("http://127.0.0.1:9/"))
            #expect(rig.window.makeFirstResponder(tab.address))
            let editor = try #require(tab.address.currentEditor() as? NSTextView)
            let there = NSRange(location: NSNotFound, length: 0)   // where the caret is
            func type(_ letters: String) {
                for letter in letters { editor.insertText(String(letter), replacementRange: there) }
            }
            for pasted in ["https://tides.example/harbour/5", "tides.example/harbour"] {
                BrowserTab.copy(pasted)
                editor.selectAll(nil)
                editor.paste(nil)
                #expect(editor.string == pasted)
            }

            editor.selectAll(nil)
            type("tid")
            #expect(editor.string == "tides.example" && editor.selectedRange() == NSRange(location: 3, length: 10))
            for left in ["tid", "ti"] {
                editor.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
                #expect(editor.string == left)
            }
            type("d")
            #expect(editor.string == "tides.example")
            editor.doCommand(by: #selector(NSResponder.moveRight(_:)))   // takes what was completed
            type("/")
            #expect(editor.string == "tides.example/harbour/57")
        }

        /// What the user types while a page fails stays as they typed it, also when Kelp tries another address by itself.
        @Test(.timeLimit(minutes: 1), arguments: [true, false]) func whatIsTypedMeanwhileStays(opens: Bool) async throws
        {
            let (server, address) = try await serving { _ in http("<title>Nas</title>") }
            let rig = try AskRig(), port = try #require(URL(string: address)?.port)
            let tab = try #require(rig.place.open("http://127.0.0.1:9/"))
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                BrowserHistory.forget("http://me@localhost:\(port)/")
            }
            #expect(try await waitFor { tab.failed != nil && !tab.web.isLoading })
            tab.load(opens ? "me@localhost:\(port)/" : "http://localhost:9/")
            #expect(rig.window.makeFirstResponder(tab.address))
            let editor = try #require(tab.address.currentEditor())
            editor.string = "tidal"
            #expect(try await waitFor { opens ? tab.page.title == "Nas" : tab.failed?.host == "localhost" })
            #expect(tab.address.currentEditor() === editor && editor.string == "tidal")
        }

        @Test func onlyWhatWasTypedLeadsElsewhere() throws {
            let rig = try AskRig(), tab = rig.tab
            defer { rig.window.orderOut(nil) }
            func leads(_ typed: String?, _ code: Int, at failed: String) -> String? {
                (tab.asked.typed, tab.failed) = (typed, URL(string: failed))
                defer { #expect(tab.asked.typed == nil) }   // once: what it leads to can fail as well
                return tab.meant(NSError(domain: NSURLErrorDomain, code: code))
            }
            let tls = NSURLErrorSecureConnectionFailed, name = NSURLErrorCannotFindHost
            #expect(leads("tide.example/a", tls, at: "https://tide.example/a") == "http://tide.example/a")
            #expect(leads("NAS.local:8123", tls, at: "https://nas.local:8123/") == "http://NAS.local:8123")
            #expect(leads("tide.example", tls, at: "https://www.tide.example/") == nil)   // it was sent on
            #expect(leads("tide.example", NSURLErrorServerCertificateUntrusted, at: "https://tide.example/") == nil)
            #expect(leads(nil, tls, at: "https://tide.example/") == nil)
            #expect(leads("node.js", name, at: "https://node.js/")?.hasSuffix("=node.js") == true)
            #expect(leads("jira.corp", name, at: "https://jira.corp/") == nil)
            #expect(leads("nosuchsite.com", name, at: "https://nosuchsite.com/") == nil)
        }
    }
}
