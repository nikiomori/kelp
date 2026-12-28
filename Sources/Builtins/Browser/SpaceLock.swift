// A space that opens only for the Mac's owner. Shut, it is never the one that shows, so its tabs are in no list, page
// or command; what goes over every space (search, extensions) leaves it out, and its pages are never in the history.
// Limit: it hides the tabs in Kelp. They are kept on this Mac as those of every other space, not encrypted.
import AppKit
import Core
import DesignKit
import KelpKit

extension PlaceSpaces {
    /// The space to show when the one that did is shut or gone. There is always one that isn't locked.
    var alwaysOpen: String { (spaces.last { $0.isPrivate != true && $0.locks != true } ?? spaces[0]).id }
    /// Whether another space can show while this one is shut.
    func canDoWithout(_ id: String) -> Bool {
        spaces.contains { $0.id != id && $0.isPrivate != true && $0.locks != true }
    }
}

extension BrowserPlace {
    func isShut(_ id: String) -> Bool { all.space(id)?.locks == true && !unlocked.contains(id) }
    func isShut(_ page: BrowserTab) -> Bool { space(of: page).map { isShut(all.spaces[$0].id) } == true }
    /// Whether a space is shut, for what stands outside the browser, which may not have been opened yet.
    static func isShut(_ id: String, _ app: AppModel) -> Bool {
        if let place = current(app), place.restored { return place.isShut(id) }
        return kept(app)?.space(id)?.locks == true
    }
    var shut: Set<String> { Set(all.spaces.map(\.id).filter(isShut)) }
    /// The tabs of the spaces that aren't shut, nor private.
    var openPages: [PlaceTabs.Page] { all.kept.spaces.filter { !isShut($0.id) }.flatMap(\.tabs.pages) }
    /// Whether a page's visits are written down. One looked at over another is where that one is.
    func remembers(_ page: BrowserTab) -> Bool {
        (space(of: page).map { all.spaces[$0] } ?? all.space(all.current))?.locks != true
    }

    /// Shows a shut space, once the owner said it's them.
    func unlock(_ id: String) {
        guard let space = all.space(id), !unlocking else { return }   // the Mac asks once at a time
        unlocking = true
        Task {
            defer { unlocking = false }
            guard await isOwner(String(localized: "show the space “\(space.name)”")), all.space(id) != nil else {
                return
            }
            unlocked.insert(id)
            pages(in: [id]).forEach { $0.web.setAllMediaPlaybackSuspended(false) }
            all.current = id
            focus()
        }
    }
    private func isOwner(_ reason: String) async -> Bool { await app.part { PasswordBook() }.unlock(reason) }

    private func pages(in ids: Set<String>) -> [BrowserTab] {
        live.values.filter { page in space(of: page).map { ids.contains(all.spaces[$0].id) } == true }
    }

    /// Shuts spaces that lock, of which another shows then. What of theirs is in a small window is a tab there again,
    /// and their pages stay loaded but can't be seen, heard or used: no agent has one, and no video floats.
    func shut(_ ids: Set<String>) {
        let ids = ids.filter { all.space($0)?.locks == true }
        for window in small where ids.contains(window.space) { adopt(window, in: [window.space]) }
        if !ids.isEmpty {   // either may show a tab of theirs
            if command != nil { closeCommand() }
            lookIn.card.close()
        }
        if ids.contains(all.current) { all.current = all.alwaysOpen }
        unlocked.subtract(ids)
        for page in pages(in: ids) {
            page.takeBack()
            page.takeBackNews()
            page.web.closeAllMediaPresentations()
            page.web.setAllMediaPlaybackSuspended(true)
        }
    }

    /// Makes a space ask for its owner, or lets it be as the others. Locked, it is shut at once: the user sees that it
    /// works, and that they can open it.
    func changeLock(of id: String) {
        guard let space = all.space(id) else { return }
        let lock = space.locks != true
        Task {
            if lock {
                let sure = await confirm(
                    String(localized: "Lock “\(space.name)”?"),
                    detail: String(
                        localized: """
                            Kelp asks for Touch ID or your password before it shows this space, and locks it \
                            again when your Mac locks or sleeps. Its tabs stay out of search. Pages you visit \
                            there from now on stay out of history. Locked, its pages make no sound and send no \
                            notifications. The tabs are hidden, not encrypted.
                            """),
                    action: String(localized: "Lock"))
                guard sure else { return }
            }
            let reason =
                lock
                ? String(localized: "lock the space “\(space.name)”")
                : String(localized: "stop locking the space “\(space.name)”")
            guard await isOwner(reason) else { return }
            setLock(of: id, to: lock)
        }
    }
    func setLock(of id: String, to lock: Bool) {
        guard !lock || all.canDoWithout(id) else { return NSSound.beep() }   // the others were locked meanwhile
        unlocked.insert(id)
        all.change(id) { $0.locks = lock ? true : nil }
        if lock { all.change(id) { $0.times = nil } }   // a locked one is on this Mac only
        if lock { shut([id]) }
        Task { await OtherMacs.of(app).write() }   // it leaves the list there at once
    }

    /// The spaces are shut with the Mac: as its screen locks, it sleeps, or another user comes. Heard from the first
    /// one opened: AppKit registers with the Mac's power management for it, which can hold the main thread for seconds,
    /// and it did as Kelp started.
    func followMac() {
        guard !followsMac else { return }
        followsMac = true
        let mac = NSWorkspace.shared.notificationCenter
        for (center, name) in [
            (DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked")),
            (mac, NSWorkspace.willSleepNotification), (mac, NSWorkspace.sessionDidResignActiveNotification)
        ] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {   // AppKit calls it on the main queue it was given
                    if let self { self.shut(self.unlocked) }
                }
            }
        }
    }

    func addLock(to menu: NSMenu, of space: PlaceSpaces.Space) {
        let lock = menu.add(String(localized: "Lock This Space")) { [weak self] in self?.changeLock(of: space.id) }
        lock.state = space.locks == true ? .on : .off
        if space.locks == true {
            menu.add(String(localized: "Lock Now")) { [weak self] in self?.shut([space.id]) }
        } else if !all.canDoWithout(space.id) {
            menu.autoenablesItems = false
            lock.isEnabled = false
            lock.toolTip = String(localized: "Another space has to stay open.")
        }
    }
}
