import AppKit
import Core
import KelpKit
import WorkbenchKit

extension Builtins {

    package static let browser = Builtin(
        "kelp.browser", "Browser", "Web pages as tabs, dev servers open automatically, Design Mode.", icon: "safari"
    ) { app in
        return Contributions(
            panels: [
                PanelSpec(
                    id: BrowserPlace.panel, title: "Tabs", icon: "safari", extensionId: "kelp.browser", role: .pages
                ) {
                    TabsPanel(.made(app))
                }
            ],
            editors: [
                EditorSpec(
                    id: "browser.new", title: "Browser", icon: "safari",
                    uri: { _ in   // what is chosen on the line opens as a tab of the user's
                        BrowserPlace.made(app).newTab()
                        return nil
                    })
            ],
            commands: [
                CommandSpec(id: "browser.new", title: "New Tab", key: "shift+cmd+b", menu: "Browser") { args in
                    guard let url = args["url"]?.string else { return BrowserPlace.made(app).newTab() }
                    app.workbench.open(url)
                },
                CommandSpec(id: "browser.switch", title: "Go to Browser", key: "ctrl+`", menu: "Browser") { _ in
                    BrowserPlace.current(app)?.closeCommand()
                    app.workbench.switchPlace()
                },
                // Again, and only the one with the keys is left.
                CommandSpec(id: "browser.both", title: "With a Page", key: "ctrl+opt+`", menu: "Browser") { _ in
                    let bench = app.workbench
                    BrowserPlace.current(app)?.closeCommand()
                    bench.see(bench.sight != .both ? .both : bench.placeInFront ? .web : .chats)
                },
                CommandSpec(id: "browser.newPrivate", title: "New Private Tab", menu: "Browser") { _ in
                    app.workbench.showWeb()
                    BrowserPlace.current(app)?.newPrivateTab()
                }.standing(for: "workspace.newGroup"),
                CommandSpec.front(
                    id: "browser.reopen", title: "Reopen Closed Tab", menu: "Browser",
                    target: { BrowserPlace.current(app) }, when: { !$0.tabs.closedLast.isEmpty }
                ) { $0.reopen() }.standing(for: "editor.reopenTab"),
                CommandSpec.front(
                    id: "browser.ask", title: "Ask an Agent About This Page…", key: "cmd+j", menu: "Browser",
                    target: { (app.workbench.focusedContent as? BrowserTab)?.home }
                ) { $0.ask() },
                CommandSpec.front(
                    id: "browser.sendPart", title: "Send Part of This Page…", key: "shift+cmd+j", menu: "Browser",
                    target: { app.workbench.focusedContent as? BrowserTab }, when: { $0.canSendPart }
                ) { $0.sendPart() },
                CommandSpec(id: "browser.passwords", title: "Passwords", menu: "Browser") { _ in
                    app.workbench.open((app.workbench.focusedContent as? BrowserTab)?.passwords ?? "passwords:")
                },
                // What the browser tab in front does from its bar and its ⋯ menu.
                // Their cards hang on buttons that a tab of the browser doesn't have.
                pageCommand(app, "browser.readings", "How This Page Runs, Test Conditions", when: { $0.home == nil }) {
                    $0.showReadings()
                },
                pageCommand(app, "browser.give", "Give This Page to an Agent", when: { $0.home == nil && $0.canGive }) {
                    $0.showGiveMenu()
                },
                pageCommand(app, "browser.design", "Design Mode") { $0.toggleDesign() },
                pageCommand(app, "browser.openOutside", "Open in Browser") { $0.openExternal() },
                pageCommand(app, "browser.reloadFromOrigin", "Reload Ignoring Cache") {
                    $0.reloadPage(fromOrigin: true)
                },
                pageCommand(app, "browser.inspect", "Web Inspector", key: "opt+cmd+i", when: { $0.inspector != nil }) {
                    $0.toggleInspector()
                },
                pageCommand(app, "browser.copyAddress", "Copy Page Address", key: "shift+cmd+c") { $0.copyAddress() },
                pageCommand(app, "browser.translate", "Translate Page", when: { $0.translation.offers }) {
                    $0.translation.toggle()
                },
                pageCommand(app, "browser.read", "Reading View", when: { $0.home != nil }) {
                    $0.reader.toggle()
                }.standing(for: "workspace.revealInFinder"),
                pageCommand(app, "browser.reload", "Reload Page") { $0.reloadPage() }.standing(for: "scripts.run"),
                pageCommand(app, "browser.stop", "Stop Loading", when: { $0.web.isLoading }) { $0.web.stopLoading() }
                    .standing(for: "scripts.stop"),
                pageCommand(app, "browser.print", "Print Page…") { $0.printPage() }
                    .standing(for: "files.quickOpen"),
                CommandSpec(id: "browser.history", title: "History…", menu: "Browser") { _ in
                    BrowserPlace.made(app).showCommand(.history)
                }.standing(for: "terminal.quickLook"),
                pageCommand(app, "browser.copyScreenshot", "Copy Screenshot") { $0.copyScreenshot() },
                pageCommand(app, "browser.recordVideo", "Record Video", when: { $0.recording == nil }) {
                    $0.recordFromMenu(gif: false)
                },
                pageCommand(app, "browser.recordGIF", "Record GIF", when: { $0.recording == nil }) {
                    $0.recordFromMenu(gif: true)
                },
                pageCommand(app, "browser.stopRecording", "Stop Recording", when: { $0.recording != nil }) {
                    $0.saveRecording()
                },
                pageCommand(app, "browser.clearSiteData", "Clear Cookies and Data for This Site…") {
                    $0.clearSiteData()
                }
            ],
            settings: [browserSettings(app)],
            tabs: [
                TabProvider(
                    schemes: ["http", "https", "about", "preview", TabURI.agentScheme],
                    make: { BrowserTab(uri: $0, app: app) },
                    placeholder: { uri in
                        guard TabURI.scheme(uri) == "preview" else {
                            let host = URL(string: TabURI.pageURL(uri))?.host
                            return (host ?? String(localized: "New Page"), .symbol("safari"), uri)
                        }
                        let path = TabURI.body(uri)
                        return ((path as NSString).lastPathComponent, .symbol("eye"), path)
                    },
                    isPage: true,
                    driven: { BrowserMarks.driven($0, app) },
                    makeIn: { BrowserTab(uri: $0, app: app, workspace: $1) }),
                TabProvider(
                    schemes: ["passwords"],
                    make: { passwordsTab(uri: $0, workspace: app.workbench.workspaceId, app: app) },
                    placeholder: { _ in (String(localized: "Passwords"), .symbol("key"), nil) },
                    makeIn: { passwordsTab(uri: $0, workspace: $1, app: app) })
            ],
            // A page an agent drives puts a mark on the agent's row. A project's menu says whether new chats in the
            // project get the browser skill.
            rowMarks: [{ BrowserMarks.row($0, app) }],
            rowMenu: [{ BrowserMarks.menu($0, $1, app) }],
            skills: [browserSkill],
            agentCards: [{ BrowserMarks.card($0, app, close: $1) }],
            subagentSteps: [{ BrowserMarks.step($0, $1, $2, app) }],
            chatLines: [{ BrowserMarks.given(to: $0, app) }],
            chatCorner: { SmallPages.corner($0, $1, app) },
            events: [
                {
                    guard let request = $0 as? UIBrowserEvent else { return false }
                    BrowserRequests(app: app).browse(request)
                    return true
                },
                {
                    guard let said = $0 as? NativeHostEvent else { return false }
                    if #available(macOS 15.4, *) { WebExtensions.of(app).heard(said) }
                    return true
                },
                {
                    guard let link = $0 as? PhoneLinkEvent else { return false }
                    BrowserPlace.opened(onPhone: link, app)
                    return true
                }
            ],
            place: { BrowserPlace.made(app) }
        )
    }
}

extension Builtins {
    /// A command for the page in front (a subagent's, when its tab shows one, or the one beside a note), enabled while
    /// `when` holds there.
    fileprivate static func pageCommand(
        _ app: AppModel, _ id: String, _ title: String, key: String? = nil,
        when: @escaping @MainActor (BrowserTab) -> Bool = { _ in true },
        _ run: @escaping @MainActor (BrowserTab) -> Void
    ) -> CommandSpec {
        .front(
            id: id, title: title, key: key, menu: "Browser",
            target: {
                let bench = app.workbench
                guard let page = bench.focusedContent as? BrowserTab else {
                    return bench.placeHasKeys ? BrowserPlace.current(app)?.pageAtHand : nil
                }
                return page.home?.glance?.page ?? page.shownPage   // the one looked at is over the other
            },
            when: when,
            run: run)
    }
}

extension CommandSpec {
    fileprivate func standing(for shell: String) -> Self {
        var made = self
        made.standsFor = shell
        return made
    }
}
