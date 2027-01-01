// A space with logins of its own: its pages keep their cookies, storage and saved passwords apart from the other
// spaces', so one site can be open with two accounts.
import AppKit
import Core
import CorePasswords
import DesignKit
import KelpKit
import WebKit

extension PlaceSpaces {
    /// The browser store of a space that has one of its own.
    func logins(of space: String?) -> UUID? {
        spaces.first { $0.id == space && $0.ownLogins == true }.flatMap { UUID(uuidString: $0.id) }
    }
    /// The tabs that have other logins than they had: they went to another space, or theirs was changed.
    func signedOut(since old: PlaceSpaces) -> [String] {
        guard (spaces + old.spaces).contains(where: { $0.ownLogins == true }) else { return [] }
        return spaces.flatMap { space in
            space.tabs.pages.map(\.id).filter { id in
                old.space(of: id).map { old.logins(of: old.spaces[$0].id) != logins(of: space.id) } == true
            }
        }
    }
}

extension BrowserTab {
    /// The address of the tab with the passwords this page can use.
    var passwords: String {
        let store = web.configuration.websiteDataStore.identifier?.uuidString
        return "passwords:" + (store.flatMap { home?.all.space($0)?.id } ?? "")
    }
}

extension BrowserPlace {
    /// The browser stores of the spaces that have one of their own, also before the browser is open.
    static func ownStores(_ app: AppModel) -> [UUID] {
        let all = current(app).flatMap { $0.restored ? $0.all : nil } ?? kept(app)
        return all?.spaces.compactMap { all?.logins(of: $0.id) } ?? []
    }

    /// Gives a space logins of its own, or those the other spaces share. Its open pages load again with them.
    func changeLogins(of id: String) {
        guard let space = all.spaces.first(where: { $0.id == id }) else { return }
        let own = space.ownLogins != true
        Task {
            let sure = await confirm(
                own
                    ? String(localized: "Give “\(space.name)” its own logins?")
                    : String(localized: "Use the shared logins in “\(space.name)”?"),
                detail: own
                    ? String(
                        localized:
                            "Its tabs load again, signed out. Sign in there with other accounts: your other spaces stay as they are."
                    )
                    : String(
                        localized:
                            "Its tabs load again with the accounts of your other spaces. Its own logins are kept, should you turn them back on."
                    ),
                action: own ? String(localized: "Use Own Logins") : String(localized: "Use Shared Logins"))
            if sure { all.change(id) { $0.ownLogins = own ? true : nil } }
        }
    }

    func askToDelete(space id: String) {
        guard let space = all.spaces.first(where: { $0.id == id }) else { return }
        Task {
            let sure = await confirm(
                String(localized: "Delete the space “\(space.name)”?"),
                detail: space.ownLogins == true
                    ? String(localized: "Its tabs, pinned sites and folders go with it, and so do its logins.")
                    : String(localized: "Its tabs, pinned sites and folders go with it."),
                action: String(localized: "Delete"), destructive: true)
            if sure { await delete(space: id) }
        }
    }
    /// Deletes a space, with the logins it has or had.
    func delete(space id: String) async {
        all.remove(id)
        guard all.space(id) == nil, let store = UUID(uuidString: id),
            await WKWebsiteDataStore.allDataStoreIdentifiers.contains(store)
        else { return }
        do { try await BrowserPasswords.removeStore(store) } catch {
            Banner.show(String(localized: "Couldn’t delete the space’s logins: \(error.localizedDescription)"))
        }
    }
}
