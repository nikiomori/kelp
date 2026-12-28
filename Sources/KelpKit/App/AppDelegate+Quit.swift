// Quitting: what would be lost is asked about first, and then, if the user wants it, whether they mean it.
import AppKit
import Core
import DesignKit

extension AppDelegate {
    /// Asks about unsaved files, and what web pages hold, before quitting, like any Mac app. The question is a sheet,
    /// and the app quits once it's answered and every remote file's save has come back (but not if one failed).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard losesByQuitting, !mayQuit else {
            mayQuit = false
            return confirmQuit()
        }
        let system = Self.systemQuit
        var answered: Bool?
        Task {
            answered = await askToQuit()
            if answered == true, !system { NSApp.terminate(nil) }
        }
        // When logging out or shutting down, a cancel here cancels the logout, so the answer is waited for in place,
        // serving events and the main actor's tasks meanwhile. `terminateLater` won't do, because until its reply
        // AppKit runs a modal mode in which the main actor's tasks don't run, so the question could never be asked.
        guard system else { return .terminateCancel }   // ⌘Q asks in a sheet, then quits again
        while answered == nil {
            if let event = NSApp.nextEvent(matching: .any, until: .now + 0.1, inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
        }
        return answered == true ? .terminateNow : .terminateCancel
    }
    /// Whether macOS asked to quit because the user logs out, restarts or shuts down (the quit's Apple event says
    /// why). A ⌘Q or a script's quit gives no reason.
    private static var systemQuit: Bool {
        NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: kAEQuitReason) != nil
    }
    var losesByQuitting: Bool {
        !app.workbench.editedFiles.isEmpty || app.workbench.place?.losesByQuitting == true
    }
    /// Asks about all that would be lost. Returns whether Kelp may quit.
    func askToQuit() async -> Bool {
        let edited = app.workbench.editedFiles
        // The pages first: a file not saved is gone once that is answered.
        let pages = await app.workbench.place?.mayQuit() ?? .notAsked
        guard pages != .stay else { return false }
        if !edited.isEmpty {
            let answer = await runSheet(UnsavedChanges.alert(edited, quitting: true))
            guard await UnsavedChanges.settle(edited, answer), await UnsavedChanges.written(edited) else {
                return false
            }
        }
        (mayQuit, unsavedAnswered) = (true, pages == .quit || !edited.isEmpty)
        return true
    }

    /// Asks before quitting when Settings › General › Ask before quitting is on, so ⌘Q and closing the window ask in a
    /// sheet. A relaunch, an update, a logout and an answered question about what would be lost are already a choice,
    /// so they don't ask.
    private func confirmQuit() -> NSApplication.TerminateReply {
        guard app.settings[SettingKeys.confirmQuit], !Self.quitChosen, !unsavedAnswered, !Self.systemQuit else {
            return .terminateNow
        }
        guard !askingToQuit else { return .terminateCancel }   // ignores a second ⌘Q while the sheet is up
        askingToQuit = true
        Task {
            let alert = NSAlert()
            alert.messageText = String(localized: "Quit Kelp?")   // as the setting that turns this off promises it
            alert.addButton(withTitle: String(localized: "Quit"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            alert.showsSuppressionButton = true
            let quit = await runSheet(alert) == .alertFirstButtonReturn
            askingToQuit = false
            if alert.suppressionButton?.state == .on { app.settings.set(SettingKeys.confirmQuit, false) }
            guard quit else { return }
            Self.quitChosen = true
            NSApp.terminate(nil)
        }
        return .terminateCancel
    }
    /// Set by quits the user chose some other way (Relaunch, Install Update), so those don't ask again.
    static var quitChosen = false
}
