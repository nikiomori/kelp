import Core
import KelpKit
import os

// The browser's tabs as the daemon keeps them.

extension BrowserPlace {
    static let key = StateKeys.browserSpaces
    private static let unread = key + ".unread"

    /// The tabs as kept, also when the browser wasn't opened yet.
    static func kept(_ app: AppModel) -> PlaceSpaces? { read(key, app) }

    /// Writes the tabs down. A list that can't be written leaves the one that is there.
    static func keep(_ all: PlaceSpaces, _ app: AppModel) {
        Logger.kelp("browser").attempt("keeping the browser's tabs") { app.uiState[key] = try .from(all.kept) }
    }

    private static func read(_ key: String, _ app: AppModel) -> PlaceSpaces? {
        app.uiState[key].flatMap { value in
            Logger.kelp("browser").attempt("reading the browser's tabs") { try value.decode(PlaceSpaces.self) }
        }
    }

    /// The tabs to go on with. A list this Kelp can't read, as a newer one wrote it, is put aside and never saved over.
    /// It is back once it can be read, with the tabs opened since in spaces after it.
    static func taken(_ app: AppModel) -> PlaceSpaces? {
        let now = kept(app)
        if now == nil, let list = app.uiState[key] {
            app.uiState[unread] = list
            Banner.show(
                String(localized: "They’re kept, and come back with a version of Kelp that can read them."),
                style: .error, title: String(localized: "Your tabs couldn’t be read"), stays: true)
        }
        guard var back = read(unread, app) else { return now }
        back.spaces += (now?.spaces ?? []).filter { one in
            back.space(one.id) == nil && one.tabs.pages.contains { $0.address != PlaceTabs.blank }
        }
        app.uiState[unread] = nil
        return back
    }
}
