import Agents
import AppKit
import Core
import DesignKit
import EditorKit
import KelpKit
import SwiftUI
import WorkbenchKit

extension Builtins {
    /// Returns the Markdown file in the focused tab, or beeps and returns nil when the tab holds something else.
    static func markdown(_ app: AppModel) -> MarkdownTab? {
        let tab = (app.workbench.focusedContent as? FileTab)?.markdown
        if tab == nil { NSSound.beep() }
        return tab
    }

    /// The tools for the Markdown being written: the focused tab's, or those of the field that has the keys on another
    /// built-in's page. Beeps when there's neither.
    static func writing(_ app: AppModel, in key: NSWindow? = NSApp.keyWindow) -> PageTools? {
        if let field = CodeEditor.focused(in: key), field.isField {
            return PageTools(editor: field, url: field.url, app: app)
        }
        return markdown(app)?.tools
    }

    /// Returns the file in the focused tab, or beeps and returns nil when the tab holds something else.
    static func fileTab(_ app: AppModel) -> FileTab? {
        let tab = app.workbench.focusedContent as? FileTab
        if tab == nil { NSSound.beep() }
        return tab
    }

    /// A command for a button on the bar over the agent's page in front (`ArtifactBar.button(for:)`), enabled while
    /// the button shows there and can be pressed; elsewhere it beeps.
    fileprivate static func artifactCommand(_ app: AppModel, _ id: String, _ title: String, key: String? = nil)
        -> CommandSpec
    {
        .front(
            id: id, title: title, key: key,
            target: {
                (app.workbench.focusedContent as? FileTab)?.markdown?.artifactBar?.button(for: id)
                    .flatMap { !$0.isHiddenOrHasHiddenAncestor && $0.isEnabled ? $0 : nil }
            }
        ) { $0.sendAction($0.action, to: $0.target) }
    }

    /// View, Mark or Edit on the agent's page in front, as its bar's switch does.
    fileprivate static func artifactMode(
        _ app: AppModel, _ mode: MarkdownTab.CanvasMode, _ title: String, key: String
    ) -> CommandSpec {
        let bar = { @MainActor in (app.workbench.focusedContent as? FileTab)?.markdown?.artifactBar }
        return CommandSpec(
            id: "artifact.\(mode)", title: title, key: key, enabled: { bar()?.canChoose(mode) ?? false }
        ) { _ in bar()?.choose(mode) }
    }

    /// The project whose Disk Usage tab is in front.
    fileprivate static func diskShown(_ app: AppModel) -> String? {
        app.workbench.focusedContent.flatMap { TabURI.scheme($0.uri) == "disk" ? TabURI.body($0.uri) : nil }
    }

    package static let files = Builtin(
        "kelp.files", "Files & Editor", "File tree, search and the code editor (tree-sitter, LSP).",
        icon: "doc.text", essential: true
    ) { app in
        let disk = DiskSizes()
        return Contributions(
            panels: [
                PanelSpec(id: "files", title: "Files", icon: "folder", extensionId: "kelp.files") {
                    FilesPanel(app: app, disk: disk)
                },
                PanelSpec(id: "artifacts", title: "Artifacts", icon: "doc.richtext", extensionId: "kelp.files") {
                    ArtifactsPanel(app: app)
                }
            ],
            editors: [
                EditorSpec(id: "files.new", title: "New File", icon: "doc.badge.plus") { _ in UntitledTab.next(app) }
            ],
            commands: [
                cmd("files.quickOpen", "Open Quickly…", "cmd+p") { app.workbench.openQuickly() },
                cmd("files.new", "New File", "opt+cmd+n") { app.workbench.open(UntitledTab.next(app)) },
                cmd("artifacts.overview", "Artifacts Overview") { app.workbench.open(OverviewTab.uri) },
                cmd("markdown.cycleView", "Markdown: Page or Source", "shift+cmd+v") {
                    markdown(app)?.cycleMode()
                },
                // What the bar over an agent's page does, as its buttons do.
                artifactCommand(app, "artifact.present", "Artifact: Present"),
                artifactCommand(app, "artifact.olderVersion", "Artifact: Older Version", key: "ctrl+cmd+left"),
                artifactCommand(app, "artifact.newerVersion", "Artifact: Newer Version", key: "ctrl+cmd+right"),
                artifactMode(app, .view, "Artifact: View", key: "opt+cmd+1"),
                artifactMode(app, .mark, "Artifact: Mark", key: "opt+cmd+2"),
                artifactMode(app, .edit, "Artifact: Edit", key: "opt+cmd+3"),
                artifactCommand(app, "artifact.showLatest", "Artifact: Show Latest"),
                artifactCommand(app, "artifact.restore", "Artifact: Restore"),
                artifactCommand(app, "artifact.update", "Artifact: Update"),
                CommandSpec(
                    id: "disk.measureAgain", title: "Disk Usage: Measure Again",
                    enabled: { diskShown(app).map { !disk.measuring.contains($0) } ?? false }
                ) { _ in
                    guard let repoId = diskShown(app) else { return NSSound.beep() }
                    disk.measure(repoId, app: app, again: true)
                },
                // Markdown's commands, with GitHub's keys. They are enabled only in a Markdown file's editor.
                cmd("markdown.bold", "Bold", "cmd+b") { writing(app)?.bold() },
                cmd("markdown.italic", "Italic", "cmd+i") { writing(app)?.italic() },
                cmd("markdown.code", "Code") { writing(app)?.code() },
                cmd("markdown.link", "Link…", "cmd+k") { writing(app)?.link() },
                cmd("markdown.bullets", "Bulleted List") { writing(app)?.bullets() },
                cmd("markdown.numbered", "Numbered List") { writing(app)?.numbered() },
                cmd("markdown.tasks", "Task List") { writing(app)?.tasks() },
                cmd("markdown.table", "Table") { writing(app)?.table() },
                cmd("markdown.text", "Text") { writing(app)?.heading(0) },
                cmd("markdown.heading1", "Heading 1") { writing(app)?.heading(1) },
                cmd("markdown.heading2", "Heading 2") { writing(app)?.heading(2) },
                cmd("markdown.heading3", "Heading 3") { writing(app)?.heading(3) },
                cmd("editor.save", "Save", "cmd+s") {
                    guard let tab = app.workbench.focusedContent as? SavableTab else {
                        // ⌘S is Show Sidebar too: where nothing saves, the key goes on to it.
                        if NSApp.mainMenu?.passOn(NSApp.currentEvent, from: "editor.save") != true { NSSound.beep() }
                        return
                    }
                    Task { await tab.save() }
                },
                searchOption(app, "files.search.matchCase", "Find in Project: Match Case", "ctrl+opt+c", \.matchCase),
                searchOption(app, "files.search.wholeWord", "Find in Project: Whole Word", "ctrl+opt+w", \.wholeWord),
                searchOption(app, "files.search.regex", "Find in Project: Regular Expression", "ctrl+opt+r", \.regex),
                cmd("editor.saveAll", "Save All", "opt+cmd+s") {
                    Task { for file in app.workbench.editedFiles { await file.save() } }
                },
                cmd("editor.findReferences", "Find References", "shift+f12") { fileTab(app)?.server.findReferences() },
                cmd("editor.rename", "Rename Symbol…", "f2") { fileTab(app)?.server.rename() },
                cmd("editor.quickFix", "Quick Fix…", "opt+return") { fileTab(app)?.server.quickFix() },
                cmd("editor.showCompletions", "Show Completions", "ctrl+space") {
                    CodeEditor.focusedCode?.showCompletions()
                },
                cmd("editor.showHover", "Show Hover", "ctrl+cmd+i") { CodeEditor.focusedCode?.showHoverAtCursor() },
                cmd("editor.nextProblem", "Next Problem", "f8") { CodeEditor.focusedCode?.goToProblem(forward: true) },
                cmd("editor.previousProblem", "Previous Problem", "shift+f8") {
                    CodeEditor.focusedCode?.goToProblem(forward: false)
                },
                // A git change and a merge conflict in the file in front, as the gutter's card and the conflict bar
                // offer them. No keys: ⌥↑ ⌥↓ move lines in the editor.
                cmd("editor.nextChange", "Next Change") { CodeEditor.focused?.goToChange(forward: true) },
                cmd("editor.previousChange", "Previous Change") { CodeEditor.focused?.goToChange(forward: false) },
                cmd("editor.revertChange", "Revert Change") {
                    fileTab(app)?.changeBars?.actOnChangeAtCursor(revert: true)
                },
                cmd("editor.stageChange", "Stage Change") {
                    fileTab(app)?.changeBars?.actOnChangeAtCursor(revert: false)
                },
                cmd("editor.nextConflict", "Next Conflict") { fileTab(app)?.conflicts?.step(1) },
                cmd("editor.previousConflict", "Previous Conflict") { fileTab(app)?.conflicts?.step(-1) },
                cmd("editor.acceptCurrent", "Accept Current") { fileTab(app)?.conflicts?.accept(.current) },
                cmd("editor.acceptIncoming", "Accept Incoming") { fileTab(app)?.conflicts?.accept(.incoming) },
                cmd("editor.acceptBoth", "Accept Both") { fileTab(app)?.conflicts?.accept(.both) },
                cmd("editor.trustProject", "Trust This Project") { fileTab(app)?.trustProject() },
                cmd("editor.toggleWordWrap", "Word Wrap", "opt+z") {
                    let language = fileTab(app)?.editor?.languageId
                    let on = app.settings[SettingKeys.wordWrap, language: language]
                    app.settings.set(SettingKeys.wordWrap, !on, language: language)
                },
                cmd("files.findInWorkspace", "Find in Project…", "shift+cmd+f") {
                    FilesPanel.shown(app) { $0.findInFiles() }
                },
                cmd("files.showProblems", "Show Problems") {
                    FilesPanel.shown(app) { $0.showProblems() }
                },
                cmd("files.findByName", "Find File by Name…") {
                    FilesPanel.shown(app) { $0.findByName() }
                },
                // The tree's own actions, on its selected row (or the folder it is in), as its ⋯ and right-click menus.
                cmd("files.newFolder", "New Folder…") { FilesPanel.shown(app) { $0.newFolder() } },
                cmd("files.newFromTemplate", "New from Template…") { FilesPanel.shown(app) { $0.newFromTemplate() } },
                cmd("files.collapseAll", "Collapse All") { FilesPanel.shown(app) { $0.collapseAll() } },
                cmd("files.rename", "Rename") { FilesPanel.shown(app) { $0.rename() } },
                cmd("files.moveToTrash", "Move to Trash") { FilesPanel.shown(app) { $0.trashSelected() } },
                cmd("editor.goToLine", "Go to Line…", "cmd+l") {
                    if let tab = fileTab(app), !tab.askPage() { app.workbench.openQuickly(text: ":") }
                },
                cmd("editor.jumpToDefinition", "Jump to Definition", "ctrl+cmd+j") { fileTab(app)?.jumpToDefinition() },
                cmd("editor.jumpToDefinitionBeside", "Jump to Definition Beside") {
                    fileTab(app)?.jumpToDefinition(beside: true)
                },
                // VS Code's Selection menu, enabled only in a code editor (AppDelegate.validateMenuItem). EditorBox
                // explains how ⌘D, ⌘[ and ⌘] reach the editor first.
                cmd("editor.addNextOccurrence", "Add Next Occurrence", "cmd+d") {
                    CodeEditor.focusedCode?.addNextOccurrence()
                },
                cmd("editor.selectAllOccurrences", "Select All Occurrences", "shift+cmd+l") {
                    CodeEditor.focusedCode?.selectAllOccurrences()
                },
                cmd("editor.expandSelection", "Expand Selection", "ctrl+shift+cmd+right") {
                    CodeEditor.focusedCode?.expandSelection()
                },
                cmd("editor.shrinkSelection", "Shrink Selection", "ctrl+shift+cmd+left") {
                    CodeEditor.focusedCode?.shrinkSelection()
                },
                cmd("editor.cursorAbove", "Add Cursor Above", "ctrl+opt+up") {
                    CodeEditor.focusedCode?.addCursor(above: true)
                },
                cmd("editor.cursorBelow", "Add Cursor Below", "ctrl+opt+down") {
                    CodeEditor.focusedCode?.addCursor(above: false)
                },
                cmd("editor.cursorsAtLineEnds", "Add Cursors to Line Ends", "shift+opt+i") {
                    CodeEditor.focusedCode?.cursorsAtLineEnds()
                },
                cmd("editor.moveLinesUp", "Move Line Up", "opt+up") { CodeEditor.focused?.moveLines(down: false) },
                cmd("editor.moveLinesDown", "Move Line Down", "opt+down") {
                    CodeEditor.focused?.moveLines(down: true)
                },
                cmd("editor.copyLinesUp", "Copy Line Up", "shift+opt+up") {
                    CodeEditor.focusedCode?.copyLines(down: false)
                },
                cmd("editor.copyLinesDown", "Copy Line Down", "shift+opt+down") {
                    CodeEditor.focusedCode?.copyLines(down: true)
                },
                cmd("editor.deleteLines", "Delete Line", "shift+cmd+k") { CodeEditor.focusedCode?.deleteLines() },
                cmd("editor.toggleComment", "Toggle Comment", "cmd+/") { CodeEditor.focusedCode?.toggleComment() },
                cmd("editor.indent", "Indent", "cmd+]") { CodeEditor.focused?.indent(out: false) },
                cmd("editor.outdent", "Outdent", "cmd+[") { CodeEditor.focused?.indent(out: true) },
                cmd("editor.fold", "Fold", "opt+cmd+[") { CodeEditor.focusedCode?.fold() },
                cmd("editor.unfold", "Unfold", "opt+cmd+]") { CodeEditor.focusedCode?.unfold() },
                cmd("editor.insertSnippet", "Insert Snippet") { CodeEditor.focusedCode?.showSnippets() },
                cmd("editor.unfoldAll", "Unfold All") { CodeEditor.focusedCode?.unfoldAll() },
                cmd("editor.foldAll", "Fold All") { CodeEditor.focusedCode?.foldAll() },
                cmd("editor.foldLevel2", "Fold Level 2") { CodeEditor.focusedCode?.foldAll(level: 2) },
                cmd("editor.foldLevel3", "Fold Level 3") { CodeEditor.focusedCode?.foldAll(level: 3) },
                // ⌥⌘↩ hands what the tab in front has selected to the agent: a file's or a diff's lines as "path:12-30"
                // (the agent reads the file itself), a terminal's text to another agent, typed into its prompt without
                // pressing Return.
                cmd("editor.sendToAgent", "Send to Agent", "opt+cmd+return") {
                    if app.workbench.focusedContent?.sendSelectionToAgent() != true { NSSound.beep() }
                },
                cmd("editor.copyReference", "Copy Path and Line", "opt+shift+cmd+c") {
                    if let tab = fileTab(app) {
                        FileActions(app).copyReference(
                            tab.path, lines: tab.selectedText?.isEmpty == false ? tab.selectedLines : nil)
                    }
                },
                cmd("editor.copyWebLink", "Copy Web Link") {
                    if let tab = fileTab(app) { copyWebLink(app, tab.path, lines: tab.selectedLines) }
                },
                // The language's own commands (`contributes.languages`) only format the file. Running the file and its
                // tests belongs to Run. The key is ⌃⇧I, as in Xcode, because an Option key like VS Code's ⇧⌥F never
                // reaches the menu from a text view (it types Ï).
                cmd("editor.format", "Format Document", "ctrl+shift+i") {
                    if let tab = fileTab(app) { Task { await tab.format() } }
                }
            ] + artifactPageCommands(app),
            settings: [editorSettings(app), languagesSettings(app)],
            tabs: [
                TabProvider(
                    schemes: ["file"], make: { FileTab(uri: $0, app: app) },
                    placeholder: { uri in
                        let path = TabURI.filePath(uri).path, name = (path as NSString).lastPathComponent
                        if let page = ArtifactBar.listed(path, in: app) {   // an agent's page shows its listed title
                            return (page.title, ArtifactBar.icon(page.kind), path)
                        }
                        return (name, app.fileIcons.image(name), path)
                    },
                    menu: { FileTab.menu(app, $0, uri: $1, workspace: $2, openBeside: $3) }),
                TabProvider(
                    schemes: ["untitled"], make: { UntitledTab(uri: $0, app: app) },
                    placeholder: { (UntitledTab.title($0), UntitledTab.icon($0, app), nil) }),
                TabProvider(
                    schemes: ["prompt"], make: { PromptTab(uri: $0, app: app) },
                    placeholder: { _ in (String(localized: "Prompt"), .symbol("text.bubble"), nil) }),
                TabProvider(
                    schemes: ["disk"], make: { diskUsageTab(uri: $0, app: app, sizes: disk) },
                    placeholder: { _ in (String(localized: "Disk Usage"), .symbol("internaldrive"), nil) }),
                TabProvider(
                    schemes: [OverviewTab.scheme], make: { OverviewTab(uri: $0, app: app) },
                    placeholder: { _ in (OverviewTab.title, .symbol("square.grid.2x2"), nil) }),
                TabProvider(
                    schemes: [ClaudePages.scheme], make: { ClaudePageTab(uri: $0, app: app) },
                    placeholder: { uri in
                        let item = ClaudePages.item(folder: ClaudePages.folder(uri), in: app)
                        return (item?.title ?? String(localized: "Page"), ClaudePages.icon(item), item?.url)
                    })
            ],
            languages: Languages.all,
            skills: [artifactsSkill],
            events: [
                { ClaudePageTabs.of(app).took($0) },
                {
                    guard let progress = $0 as? SuggestPullEvent else { return false }
                    Suggestions.of(app).downloaded(progress)
                    return true
                },
                {
                    guard let cleaned = $0 as? DiskCleanEvent else { return false }
                    disk.heard(cleaned)
                    return true
                },
                {
                    guard let cleaned = $0 as? AutoCleanEvent else { return false }
                    disk.heard(cleaned, app: app)
                    return true
                }
            ],
            pages: ArtifactActions.listed(app),
            fileView: { path in
                let file = FileTab(uri: TabURI.file(path), app: app, inPage: true)
                await file.loading?.value
                return file
            },
            pageField: { FileField(app: app, place: $0) }
        )
    }
}

// How the app stores what the daemon pushes about artifacts. The kind belongs to Files, not to the shell.
extension ArtifactsEvent: Pushed {
    package var key: String { worktree }
    package static var forgottenWith: WatchTopic? { .artifacts }
}
