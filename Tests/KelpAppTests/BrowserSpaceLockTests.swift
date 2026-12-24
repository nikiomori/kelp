import AppKit
import Core
import TestSupport
import Testing
import WebKit

@testable import BuiltinBrowser
@testable import KelpApp
@testable import KelpKit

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

        /// Kelp starts with it shut, though it showed last, and asks nothing before the user goes there.
        @Test(.timeLimit(minutes: 1)) func kelpStartsWithItShut() async throws {
            let rig = try Rig(), place = rig.place
            defer { rig.end() }
            rig.yes = true
            place.unlock(rig.work)
            #expect(try await waitFor { place.all.current == rig.work })
            let next = BrowserPlace(rig.ask.app)
            next.restore()
            #expect(next.all.current == rig.home && next.isShut(rig.work) && rig.asked.count == 1)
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
