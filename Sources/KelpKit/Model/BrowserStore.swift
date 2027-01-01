// The browser stores a profile or a space of the browser has to itself: cookies, storage and saved passwords.
import Core
import CorePasswords
import WebKit
import os

extension BrowserPasswords {
    /// Deletes a store. Its data goes first, so a tab still open on it is signed out too.
    /// Limit: WebKit keeps a store a tab still has open, so its emptied folder stays (and the failure is logged).
    @MainActor package static func removeStore(_ id: UUID) async throws {
        try await BrowserPasswords(store: id).removeAll()
        await WKWebsiteDataStore(forIdentifier: id).removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        do { try await WKWebsiteDataStore.remove(forIdentifier: id) } catch {
            Logger.kelp("profiles").error("removing a browser store: \(error)")
        }
    }
}
