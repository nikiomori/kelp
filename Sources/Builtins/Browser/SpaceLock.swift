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
            all.current = id
            focus()
        }
    }
    private func isOwner(_ reason: String) async -> Bool { await app.part { PasswordBook() }.unlock(reason) }

    /// Shuts spaces that lock, of which another shows then. What of theirs is in a small window is a tab there again.
    func shut(_ ids: Set<String>) {
        let ids = ids.filter { all.space($0)?.locks == true }
        for window in small where ids.contains(window.space) { adopt(window, in: [window.space]) }
        if ids.contains(all.current) {
            if command != nil { closeCommand() }
            all.current = all.alwaysOpen
        }
        unlocked.subtract(ids)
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
                            there from now on stay out of history. The tabs are hidden, not encrypted.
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
        if lock { shut([id]) }
    }

    /// The spaces are shut with the Mac: as its screen locks, it sleeps, or another user comes.
    func followMac() {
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
