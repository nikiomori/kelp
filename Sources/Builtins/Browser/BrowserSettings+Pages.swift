// Settings › Browser, the user's own browsing: the Mac's browser, where downloads go, unused tabs, and extensions.
import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

extension SettingKeys {
    /// The folder downloads go to; empty is the Mac's own.
    static let downloads = Setting("browser.downloads", "")
}

struct BrowsingSettings: View {
    let app: AppModel
    @State private var isUsual = MacBrowser.isKelp
    @State private var hours: Int?
    @State private var others: [BrowserImport.Source] = []

    var body: some View {
        TitledSection("Browsing") {
            LabeledContent {
                if isUsual {
                    Text("On").foregroundStyle(.secondary)
                } else {
                    Button("Make Default…") { Task { isUsual = await MacBrowser.makeKelp() } }
                }
            } label: {
                Text("Links from other apps open in Kelp")
                note(String(localized: "As the default browser. Right-click a tab to give its site’s links a space."))
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                isUsual = MacBrowser.isKelp
            }
            LabeledContent {
                Menu("Import…") {
                    ForEach(others, id: \.self) { source in
                        Button(source.name) { Task { await BrowserImport.bring(source, to: app) } }
                    }
                    if !others.isEmpty { Divider() }
                    Button("Bookmarks File…") { Task { await BrowserImport.bringFile(to: app) } }
                }.fixedSize()
            } label: {
                Text("Another browser’s bookmarks and history")
                note(String(localized: "Nothing changes in the other browser."))
            }
            .task { others = await Task.detached { BrowserImport.sources() }.value }
            OtherMacsRow(macs: .of(app))
            LabeledContent {
                Button("Choose…") { Task { await chooseDownloads() } }
                if !app.settings[SettingKeys.downloads].isEmpty {
                    Button("Reset") { app.settings.set(SettingKeys.downloads, "") }
                }
            } label: {
                Text("Downloads go to")
                note((BrowserTab.downloadsFolder(app).path as NSString).abbreviatingWithTildeInPath)
            }
            Picker(selection: unused) {
                ForEach(PlaceSpaces.unusedChoices, id: \.hours) { Text(verbatim: $0.name).tag($0.hours) }
            } label: {
                Text("Close unused tabs")
                note(String(localized: "Pinned tabs and folders stay."))
            }
            LabeledContent {
                Button("Clear History…") { Task { await BrowserHistory.askToClear(app) } }
            } label: {
                Text("History")
                note(String(localized: "The last pages you went to, for the address bar and ⌘Y."))
            }
        }
    }

    private func note(_ words: String) -> some View {
        Text(verbatim: words).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
    }
    /// The same choice the clock's menu has, kept with the browser's tabs.
    private var unused: Binding<Int> {
        Binding {
            hours ?? BrowserPlace.kept(app)?.unusedHours ?? PlaceSpaces.usualHours
        } set: { chosen in
            hours = chosen
            BrowserPlace.change(app) { $0.unusedHours = chosen }
        }
    }

    private func chooseDownloads() async {
        if let url = await chooseFolder(prompt: String(localized: "Choose"), on: NSApp.keyWindow) {
            app.settings.set(SettingKeys.downloads, url.path)
        }
    }
}

/// Where this Mac and the user's others keep the lists of their tabs, for one another.
private struct OtherMacsRow: View {
    let macs: OtherMacs
    /// Also shown, to be typed on a Mac that doesn't share the clipboard.
    @State private var copied: String?
    var body: some View {
        LabeledContent {
            if macs.folder == nil {
                Button("Choose Folder…") { Task { await choose() } }
            } else {
                if macs.needsCode {
                    Button("Enter Code…") { Task { await enter() } }
                    Menu("More") {
                        if macs.key == nil { Button("New Code…") { Task { await startAnew() } } }
                        copy
                        turnOff
                    }.fixedSize()
                } else {
                    copy
                    turnOff
                }
            }
        } label: {
            Text("Tabs of your other Macs")
            Text(verbatim: about).font(.ui(TextSize.caption))
                .foregroundStyle(macs.problem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.textRed))
        }
        .onChange(of: macs.key) { copied = nil }
    }

    @ViewBuilder private var copy: some View {
        if let key = macs.key {
            Button("Copy the Code") {
                copied = key.code
                let onClipboard = PasswordBook.copySecret(key.code, for: .seconds(300))
                Task { if case .success = await onClipboard.result { copied = nil } }
            }
        }
    }
    private var turnOff: some View { Button("Turn Off") { Task { await macs.use(nil) } } }

    private var about: String {
        if let problem = macs.problem { return problem }
        if let copied { return String(localized: "Copied: \(copied). Enter it in this setting on your other Mac.") }
        guard let folder = macs.folder else {
            return String(
                localized: """
                    Choose the same folder on each, in iCloud Drive for example. The lists there are encrypted: only \
                    Macs with your code can read them. Private tabs and locked spaces stay out.
                    """)
        }
        let place = (folder.path as NSString).abbreviatingWithTildeInPath
        if macs.needsCode, macs.key != nil {
            return String(
                localized: """
                    In \(place). The tabs there are locked with another code. Enter it here, or this Mac’s code on \
                    your other Mac.
                    """)
        }
        if macs.needsCode {
            return String(
                localized: """
                    In \(place). The tabs there are locked. Press Copy the Code in this setting on your other Mac, \
                    then enter it here.
                    """)
        }
        guard !macs.macs.isEmpty else {
            return String(
                localized: """
                    In \(place). No other Mac is there yet: choose this folder on it too, and enter the code from here.
                    """)
        }
        let names = macs.macs.map(\.name).formatted(.list(type: .and))
        return String(
            localized: """
                In \(place), with \(names). Their tabs are in the menu of closed tabs and in ⌘T. Right-click a space \
                to keep its pinned tabs the same on each.
                """)
    }

    /// Asks until the code opens the lists there, or the user leaves it.
    private func enter() async {
        var typed = "",
            about = String(localized: "It’s in Settings › Browser on your other Mac: press Copy the Code there.")
        while let code = await prompt(
            String(localized: "Code of your other Mac"), about, initial: typed, action: String(localized: "Unlock"))
        {
            if await macs.enter(code) { return }
            typed = code
            about = macs.problem ?? String(localized: "That code doesn’t open the tabs there. Copy it once more.")
        }
    }

    /// For when the Mac that had the code is gone, and its list is still there.
    private func startAnew() async {
        let alert = NSAlert(
            question: String(localized: "Start with a new code?"),
            detail: String(
                localized: """
                    Do this if no other Mac has the code any more. Your tabs here stay as they are. The tabs that are \
                    locked in the folder stay locked.
                    """), action: String(localized: "Start"))
        if await runSheet(alert) == .alertFirstButtonReturn { await macs.startAnew() }
    }

    private func choose() async {
        let drive = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Mobile Documents/com~apple~CloudDocs")
        let url = await chooseFolder(
            prompt: String(localized: "Choose"), from: drive, canCreate: true, on: NSApp.keyWindow)
        if let url { await macs.use(url) }
    }
}

/// Which app the Mac opens web links in.
@MainActor
enum MacBrowser {
    private static let probe = URL(string: "https://example.com")
    static var isKelp: Bool {
        guard let probe, let now = NSWorkspace.shared.urlForApplication(toOpen: probe) else { return false }
        return Bundle(url: now)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }
    /// Asks macOS, which asks the user in a window of its own.
    static func makeKelp() async -> Bool {
        do {
            for scheme in ["http", "https"] where !isKelp {
                try await NSWorkspace.shared.setDefaultApplication(
                    at: Bundle.main.bundleURL, toOpenURLsWithScheme: scheme)
            }
        } catch let error as CocoaError where error.code == .userCancelled {
        } catch {
            Banner.show(
                String(localized: "macOS kept your browser: \(error.localizedDescription)"), style: .error)
        }
        return isKelp
    }
}

/// The extensions of the browser, each with a switch, and the ways to add one.
struct ExtensionSettings: View {
    let app: AppModel
    @State private var installed: [(name: String, url: URL)] = []

    var body: some View {
        TitledSection("Browser Extensions") {
            if #available(macOS 15.4, *) {
                rows(WebExtensions.of(app))
            } else {
                Text("Extensions need macOS 15.4 or later.").foregroundStyle(.secondary)
            }
        }
    }

    @available(macOS 15.4, *)
    @ViewBuilder
    private func rows(_ all: WebExtensions) -> some View {
        Text("Safari’s extensions run here, and many of Chrome’s and Firefox’s.").foregroundStyle(.secondary)
        ForEach(all.added) { one in
            LabeledContent {
                Button("Remove…") { Task { await all.remove(one) } }
                Toggle(
                    "",
                    isOn: Binding {
                        one.on
                    } set: {
                        all.turn(one.id, on: $0)
                    }
                ).toggleStyle(.switch)
                    .labelsHidden().accessibilityLabel(one.name)
            } label: {
                Text(verbatim: one.name)
                if let version = all.running[one.id]?.webExtension.version {
                    Text(verbatim: version).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                }
                if let problem = all.problems[one.id] {
                    Text(verbatim: problem).font(.ui(TextSize.caption)).foregroundStyle(.red)
                }
            }
        }
        if all.added.contains(where: { $0.source != nil }) {
            LabeledContent {
                Button("Update Now") { Task { await all.update(asked: true) } }.disabled(all.updating)
            } label: {
                Text("New versions")
                Text("Kelp looks for them in the stores once a day.")
                    .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
            }
        }
        let more = installed.filter { found in !all.added.contains { $0.path == found.url.path } }
        ForEach(more, id: \.url) { found in
            LabeledContent {
                Button("Add…") { Task { await all.add(found.url) } }
            } label: {
                Text(verbatim: found.name)
                Text("From an app on this Mac").font(.ui(TextSize.caption)).foregroundStyle(.secondary)
            }
        }
        LabeledContent {
            ForEach(ExtensionStores.all, id: \.name) { store in
                Button(store.name) { ExtensionStores.open(store.address, app) }
            }
        } label: {
            Text("Add from a store")
            Text("Open an extension’s page there and press Add to Kelp.")
                .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
        }
        LabeledContent {
            Button("Choose…") { Task { await all.choose() } }
        } label: {
            Text("Add from a file")
            Text("A folder, or a .zip, .xpi or .crx file.").font(.ui(TextSize.caption)).foregroundStyle(.secondary)
        }
        .task {
            all.recall()
            installed = await WebExtensionFiles.installed()
        }
    }
}
