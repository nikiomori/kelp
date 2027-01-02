import AppKit
import Core
import TestSupport
import Testing
import WebKit

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

// A space that opens only for the Mac's owner: what of it can be seen while it is shut, and when it shuts.

/// One space is always there to show: the last that doesn't lock can't go, and one that is shut is passed over.
@Test func oneSpaceIsAlwaysOpen() {
    var all = PlaceSpaces()
    let home = all.current
    all.add("Work")
    let work = all.current
    all.add("Play")
    let play = all.current
    all.change(work) { $0.locks = true }
    all.step(-1, past: [work])
    #expect(all.current == home)
    all.step(1, past: [work])
    #expect(all.current == play)
    all.step(-1)
    #expect(all.current == work)   // opened, it's one of them

    all.openPrivate()
    #expect(all.alwaysOpen == play && all.kept.current == play)
    all.current = play
    all.remove(play)
    #expect(all.current == home)   // not the one before it, which locks
    #expect(!all.canDoWithout(home))
    all.remove(home)
    #expect(all.space(home) != nil)
    all.remove(work)
    #expect(all.space(work) == nil)
}

/// A second without sound, as a WAV file.
private let silence: String = {
    func bytes(_ number: UInt32, _ count: Int) -> [UInt8] { (0..<count).map { UInt8(number >> (8 * $0) & 255) } }
    let head: [[UInt8]] = [
        Array("RIFF".utf8), bytes(36 + 8000, 4), Array("WAVEfmt ".utf8), bytes(16, 4), bytes(1, 2), bytes(1, 2),
        bytes(8000, 4), bytes(8000, 4), bytes(1, 2), bytes(8, 2), Array("data".utf8), bytes(8000, 4)
    ]
    return Data(head.flatMap { $0 } + [UInt8](repeating: 128, count: 8000)).base64EncodedString()
}()

extension OneAtATime {
    @MainActor @Suite(.serialized) struct BrowserSpaceLock {
        /// Home shows and Work locks, each with a page. `yes` is what the Mac's owner answers.
        @MainActor final class Rig {
            let ask: AskRig, home: String, work: String, page: String, bank: String   // the page of `bank` isn't loaded
            var yes = false, asked: [String] = []
            var place: BrowserPlace { ask.place }
            init() throws {
                ask = try AskRig()
                let place = ask.place
                home = place.all.current
                place.all.add("Work")
                work = place.all.current
                page = try #require(place.tabs.front)
                bank = place.tabs.open("https://bank.example/account", inFront: false)
                ask.app.part { PasswordBook() }.unlock = { [unowned self] in
                    asked.append($0)
                    return yes
                }
                place.setLock(of: work, to: true)
            }
            func end() { ask.window.orderOut(nil) }
        }

        /// Without an open space there is nothing to shut, and Kelp doesn't ask the Mac to say when it sleeps.
        @Test func theMacIsFollowedFromTheFirstOpenSpace() throws {
            let rig = try AskRig()
            defer { rig.window.orderOut(nil) }
            #expect(!rig.place.followsMac)
            rig.place.unlocked.insert(rig.place.all.current)
            #expect(rig.place.followsMac)
        }

        @Test(.timeLimit(minutes: 1)) func aShutSpaceShowsNothing() async throws {
            let rig = try Rig(), place = rig.place
            defer { rig.end() }
            #expect(place.isShut(rig.work) && place.all.current == rig.home)
            #expect(try await waitFor { place.side.spaces.buttons[1].toolTip == "Work, locked" })
            func finds(_ typed: String) -> Bool {
                place.commandRows(typed).contains { if case .tab(let page) = $0 { page.id == rig.bank } else { false } }
            }
            #expect(!finds("bank") && !finds(""))
            #expect(!place.recent.contains { $0.id == rig.page })
            #expect(place.side.menu(ofSpace: rig.work)?.items.map(\.title) == ["Unlock…"])
            if #available(macOS 15.4, *) {
                let live = try #require(place.live[rig.page])   // loaded still, and no extension's to see
                #expect(!WebExtensions.of(rig.ask.app).window.pages.contains { $0 === live })
            }
            place.run("workspace.next")
            #expect(rig.asked.isEmpty && place.all.current == rig.home)   // passed over

            // Whatever way leads there, the Mac asks, and a no leaves everything as it is.
            for go in [
                { place.all.current = rig.work }, { place.all.show(rig.page) }, { place.run("workspace.select.2") },
                { _ = place.open("about:blank#more", in: rig.work) }
            ] {
                let count = rig.asked.count
                go()
                #expect(place.all.current == rig.home && place.frontPage === place.live[place.tabs.front ?? ""])
                #expect(try await waitFor { rig.asked.count == count + 1 && !place.unlocking })
                #expect(place.all.current == rig.home && place.isShut(rig.work))
            }
            #expect(rig.asked.allSatisfy { $0 == "show the space “Work”" })
            #expect(try #require(place.all.space(rig.work)).tabs.pages.count == 3)   // what was opened there waits
            rig.yes = true
            place.all.show(rig.page)
            #expect(try await waitFor { place.all.current == rig.work })
            #expect(place.tabs.front == rig.page && !place.isShut(rig.work))
            #expect(try await waitFor { place.side.spaces.buttons[1].toolTip == "Work" })
            place.all.current = rig.home
            #expect(finds("bank"))   // open, it's found from the other spaces too
        }

        /// It shuts with the Mac, and by its menu. A page of it in a small window is a tab there again.
        @Test(.timeLimit(minutes: 1)) func aSpaceShutsWithTheMac() async throws {
            let rig = try Rig(), place = rig.place
            defer { rig.end() }
            rig.yes = true
            place.unlock(rig.work)
            #expect(try await waitFor { place.all.current == rig.work })
            rig.ask.app.settings.set(SettingKeys.smallWindow, true)
            defer { rig.ask.app.settings.set(SettingKeys.smallWindow, false) }
            #expect(place.openAlone("about:blank#small"))
            let page = try #require(place.small.last?.page)
            NSWorkspace.shared.notificationCenter.post(
                name: NSWorkspace.willSleepNotification, object: NSWorkspace.shared)
            #expect(try await waitFor { place.isShut(rig.work) })
            #expect(place.all.current == rig.home && place.small.isEmpty)
            #expect(place.id(of: page).flatMap(place.all.space(of:)) == 1)
            #expect(rig.asked.count == 1)   // shutting asks nothing

            place.unlock(rig.work)
            #expect(try await waitFor { place.all.current == rig.work })
            let now = try #require(place.side.menu(ofSpace: rig.work)?.items.first { $0.title == "Lock Now" })
            #expect(NSApp.sendAction(try #require(now.action), to: now.target, from: now))
            #expect(place.isShut(rig.work) && place.all.current == rig.home)
        }

        /// Shut, its pages stay loaded, but no agent has one, nothing of theirs is on screen over another space, and
        /// none plays or tells anything.
        @Test(.timeLimit(minutes: 1)) func itsPagesAreOutOfReach() async throws {
            let rig = try Rig(), place = rig.place, app = rig.ask.app
            defer { rig.end() }
            rig.yes = true
            place.unlock(rig.work)
            #expect(try await waitFor { place.all.current == rig.work })
            let page = try #require(place.live[rig.page]), url = try #require(URL(string: "https://bank.example/"))
            page.web.loadHTMLString(
                "<title>Radio</title><audio loop src='data:audio/wav;base64,\(silence)'></audio>", baseURL: url)
            #expect(try await waitFor(40) { page.page.title == "Radio" && !page.web.isLoading })
            func plays() async throws -> Bool {   // as one who presses its button
                try await BrowserWeb.$actsForUser.withValue(true) {
                    try await page.web.callAsyncJavaScript(
                        """
                        const radio = document.querySelector('audio');
                        radio.play().catch(() => {});
                        const before = radio.currentTime;
                        await new Promise(done => setTimeout(done, 300));
                        return radio.currentTime != before;
                        """, contentWorld: .page) as? Bool == true
                }
            }
            #expect(try await waitFor { try await plays() })
            page.giving.grant = PageGrant(session: "c1", address: url, sites: ["bank.example"])
            let downloads = Downloads.of(app)
            downloads.began(ObjectIdentifier(rig), Progress(), to: URL(fileURLWithPath: "/tmp/statement.pdf")) {}
            downloads.place(downloads.items[0], in: rig.work)
            #expect(downloads.shown(place.shut).count == 1)
            #expect(!BrowserPlace.isShut(rig.work, app))

            place.all.current = rig.home
            place.showCommand()
            #expect(place.command != nil)
            place.shut([rig.work])
            #expect(place.command == nil && page.giving.grant == nil && place.live[rig.page] === page)
            #expect(downloads.shown(place.shut).isEmpty && downloads.glance(place.shut) == .none)
            #expect(place.isShut(page) && BrowserPlace.isShut(rig.work, app))   // its Passwords tab asks this
            #expect(try await waitFor { try await !plays() })
            #expect(try await !plays())   // nor when its script asks again
            // What it asks is refused unseen: the question would say what is open there.
            let answers = try await page.web.evaluateJavaScript(
                "alert('In'); String([confirm('Pay?'), prompt('Who?')])")
            #expect(answers as? String == "false," && rig.ask.window.attachedSheet == nil)

            place.unlock(rig.work)
            #expect(try await waitFor { place.all.current == rig.work })
            #expect(try await waitFor { try await plays() })
        }

        /// The menus say how it is: the one of a space whose lock was taken off, and of the last one always open.
        @Test(.timeLimit(minutes: 1)) func theMenusFollowTheLock() async throws {
            let rig = try Rig(), place = rig.place
            defer { rig.end() }
            func item(_ title: String, _ space: Int) -> NSMenuItem? {
                place.side.spaces.buttons[space].menu?.items.first { $0.title == title }
            }
            #expect(try await waitFor { item("Delete Space…", 0)?.isEnabled == false })
            rig.yes = true
            place.unlock(rig.work)
            #expect(try await waitFor { item("Lock This Space", 1)?.state == .on })
            place.changeLock(of: rig.work)
            #expect(try await waitFor { item("Lock This Space", 1)?.state == .off })
            #expect(item("Lock Now", 1) == nil && item("Lock This Space", 0)?.isEnabled == true)
            #expect(item("Delete Space…", 0)?.isEnabled == true)
        }

        /// Kelp starts with it shut, though it showed last, and asks nothing before the user goes there.
        @Test(.timeLimit(minutes: 1)) func kelpStartsWithItShut() async throws {
            let rig = try Rig(), place = rig.place
            defer { rig.end() }
            rig.yes = true
            place.unlock(rig.work)
            #expect(try await waitFor { place.all.current == rig.work })
            // A tab opened before the kept ones were read is with those the user sees.
            let next = BrowserPlace(rig.ask.app), early = next.tabs.open("https://early.example/")
            next.restore()
            #expect(next.all.current == rig.home && next.isShut(rig.work) && rig.asked.count == 1)
            #expect(next.all.space(of: early) == 0)
        }

        /// Visits there aren't written down, looked at over a page or not; those elsewhere are.
        @Test(.timeLimit(minutes: 1)) func itsVisitsAreNotKept() async throws {
            let rig = try Rig(), place = rig.place
            defer { rig.end() }
            let usual = try #require(place.front as? BrowserTab)
            #expect(place.remembers(usual))
            rig.yes = true
            place.unlock(rig.work)
            #expect(try await waitFor { place.all.current == rig.work })
            #expect(!place.remembers(try #require(place.live[rig.page])))
            place.look(at: "about:blank#look")
            #expect(!place.remembers(try #require(place.glance?.page)))
            place.closeGlance()
            #expect(place.remembers(usual))
        }

        /// Only the owner can take the lock off, and the last space that is always open can't be locked.
        @Test(.timeLimit(minutes: 1)) func theLockIsTheOwners() async throws {
            let rig = try Rig(), place = rig.place
            defer { rig.end() }
            let menu = try #require(place.side.menu(ofSpace: rig.home))
            #expect(menu.items.first { $0.title == "Lock This Space" }?.isEnabled == false)
            #expect(menu.items.first { $0.title == "Rename Space…" }?.isEnabled == true)
            rig.yes = true
            place.unlock(rig.work)
            #expect(try await waitFor { place.all.current == rig.work })
            rig.yes = false
            place.changeLock(of: rig.work)
            #expect(try await waitFor { rig.asked.last == "stop locking the space “Work”" })
            #expect(place.all.space(rig.work)?.locks == true)
            rig.yes = true
            place.changeLock(of: rig.work)
            #expect(try await waitFor { place.all.space(rig.work)?.locks == nil })
            place.shut([rig.work])
            #expect(!place.isShut(rig.work) && place.all.current == rig.work)
        }
    }
}
