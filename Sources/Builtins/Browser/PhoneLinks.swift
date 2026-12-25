// A link sent from the user's phone opens as a tab behind the one in front, without bringing Kelp forward.
import Core
import DesignKit
import KelpKit
import os

extension PlaceSpaces {
    /// Where it opens: the space its site has a rule for, else the one that shows. Never a private or a locked one,
    /// whose tabs the phone doesn't see.
    func spaceForPhone(_ address: String) -> String {
        [rule(for: address), current].compactMap { $0.flatMap(space) }
            .first { $0.isPrivate != true && $0.locks != true }?.id ?? alwaysOpen
    }
}

extension BrowserPlace {
    static func opened(onPhone event: PhoneLinkEvent, _ app: AppModel) {
        guard let address = PhoneTabs.web(event.url)?.absoluteString else { return }
        guard app.uiState.loaded else {   // Kelp just started, and doesn't know its tabs yet
            return track(owner: app, now: false) {
                app.uiState.loaded
            } changed: { _ in
                opened(onPhone: event, app)
            }
        }
        if let place = current(app) {
            place.open(address, in: place.all.spaceForPhone(address), inFront: false)
        } else {   // not opened since Kelp started: it is there when it opens
            var all = kept(app) ?? PlaceSpaces()
            guard let space = all.spaces.firstIndex(where: { $0.id == all.spaceForPhone(address) }) else { return }
            all.spaces[space].tabs.open(address, inFront: false)
            app.uiState[key] = Logger.kelp("browser").attempt("keeping a phone's link") { try JSONValue.from(all) }
            OtherMacs.of(app).changed()
        }
    }
}
