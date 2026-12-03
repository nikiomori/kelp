import AppKit

/// The window a sheet goes on. Key and main are nil while Kelp isn't the active app, but the sheet still belongs on
/// its window. A window that already shows a sheet queues the next.
@MainActor
private var sheetWindow: NSWindow? {
    NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first { $0.isVisible && $0.canBecomeMain }
}

/// Runs an alert as a sheet on the front window, or on `window` when the question is about what that window shows,
/// and waits (native, with no nested modal loop). Every question in the app goes here, and none has a destructive
/// default (`noDestructiveDefault`).
@MainActor
public func runSheet(_ alert: NSAlert, on window: NSWindow? = nil) async -> NSApplication.ModalResponse {
    alert.noDestructiveDefault()
    guard let window = window ?? sheetWindow else { return alert.runModal() }
    return await withCheckedContinuation { c in alert.beginSheetModal(for: window) { c.resume(returning: $0) } }
}

/// Runs a window of our own (a form) as a sheet on the front window and waits. Its buttons end it with
/// `sheetParent?.endSheet(_:returnCode:)`. Returns `.abort` when there's no window to put it on.
@MainActor
public func runSheet(_ sheet: NSWindow) async -> NSApplication.ModalResponse {
    // `runSheet(panel)` comes here, not to the save panel's runSheet, because Swift picks the overload that needs no
    // default argument. A save or open panel put up as a plain sheet is never started: it shows, but takes no click
    // and never ends.
    if let panel = sheet as? NSSavePanel { return await runSheet(panel, on: nil) }
    guard let window = sheetWindow else { return .abort }
    return await withCheckedContinuation { c in window.beginSheet(sheet) { c.resume(returning: $0) } }
}

/// Runs a save panel as a sheet on the front window, or on `window`, and waits.
@MainActor
public func runSheet(_ savePanel: NSSavePanel, on window: NSWindow? = nil) async -> NSApplication.ModalResponse {
    guard let window = window ?? sheetWindow else { return savePanel.runModal() }
    return await withCheckedContinuation { c in savePanel.beginSheetModal(for: window) { c.resume(returning: $0) } }
}

/// Asks for a folder in an open panel, run as a sheet as `runSheet` runs a save panel, and waits: nil when cancelled.
/// It opens in `directory` if given, and offers New Folder with `canCreate`.
@MainActor
public func chooseFolder(
    prompt: String, message: String = "", from directory: URL? = nil, canCreate: Bool = false,
    on window: NSWindow? = nil
) async -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = canCreate
    panel.prompt = prompt
    panel.message = message
    if let directory { panel.directoryURL = directory }
    return await runSheet(panel, on: window) == .OK ? panel.url : nil
}

/// Asks a one-field question (rename, go to line…).
@MainActor
public func prompt(_ title: String, _ info: String, initial: String = "", action: String? = nil) async -> String? {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = info
    let field = accessory(NSTextField())
    field.stringValue = initial
    alert.accessoryView = field
    alert.addButton(withTitle: action ?? String(localized: "OK"))
    alert.addButton(withTitle: String(localized: "Cancel"))
    alert.window.initialFirstResponder = field
    return await runSheet(alert) == .alertFirstButtonReturn ? field.stringValue : nil
}
