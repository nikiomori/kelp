import AppKit
import Core

/// The shell's own settings in Appearance and General, read where the window, sidebar and inspector draw them. Their
/// rows in Settings follow below.
extension SettingKeys {
    static let theme = Setting("workbench.theme", "auto")
    /// The themes Match System ("auto") shows while macOS is light, and while it is dark.
    static let lightTheme = Setting("workbench.lightTheme", "kelp.light")
    static let darkTheme = Setting("workbench.darkTheme", "kelp.dark")
    static let textSize = Setting("workbench.textSize", "normal")
    /// Kelp's icon in the Dock (`AppIcon`).
    static let appIcon = Setting("workbench.appIcon", AppIcon.own.rawValue)
    static let terminalOpacity = Setting("terminal.opacity", "theme")
    /// "regular", "compact", or "auto" (compact once the tabs no longer fit).
    static let tabWidth = Setting("workbench.tabWidth", "auto")
    /// "regular" (28 pt tabs in a 40 pt strip) or "compact" (24 pt in 32 pt). The band at the top of the sidebar and
    /// the inspector follows it.
    static let tabHeight = Setting("workbench.tabHeight", "regular")
    static let sideBySideButton = Setting("workbench.sideBySideButton", true)
    static let awakeButton = Setting("workbench.awakeButton", true)
    @MainActor static let iconTheme = Setting("workbench.iconTheme", FileIcon.standard)
    static let language = Setting("workbench.language", "system")
    @_spi(Window) public static let confirmQuit = Setting("workbench.confirmQuit", false)
    /// Keyboard shortcuts set by hand, as command id → key ("" for none). They are set on their own page, Settings ›
    /// Keyboard, not in a row.
    @_spi(Window) public static let keys = Setting<JSONValue?>("keys", nil)

    /// The panels whose icons are hidden. With nil, every panel's icon shows.
    @_spi(Window) public static let hiddenPanels = Setting<[String]?>("workbench.inspector.hiddenPanels", nil)
    /// The order of the inspector's icons as they were dragged. Panels it doesn't name follow in the registry's order.
    /// This isn't a row.
    @_spi(Window) public static let panelOrder = Setting<[String]>("workbench.inspector.panelOrder", [])
    @_spi(Window) public static let inspectorIconsPosition = Setting("workbench.inspectorIconsPosition", "top")
    @_spi(Window) public static let inspectorIcons = Setting("workbench.inspectorIcons", "center")
    @_spi(Window) public static let inspectorAutoHide = Setting("workbench.inspector.autoHide", false)

    @_spi(Window) public static let sidebarAutoHide = Setting("workbench.sidebar.autoHide", false)
    @_spi(Window) public static let rowHeight = Setting("workbench.sidebar.rowHeight", "system")
    @_spi(Window) public static let agentDetail = Setting("workbench.sidebar.agentDetail", "needsYou")
    @_spi(Window) public static let projectColor = Setting("workbench.sidebar.projectColor", "icon")
    @_spi(Window) public static let sidebarOrder = Setting("workbench.sidebar.order", "manual")
    /// "all" lists every project; "recent" folds the quiet ones not opened for a week into one row (`SidebarTree`).
    @_spi(Window) public static let sidebarProjects = Setting("workbench.sidebar.projects", "all")
    /// Whether the bar of the projects' icons sits over the list (`ProjectsBar`). Off, Add Project sits over it.
    @_spi(Window) public static let projectsBar = Setting("workbench.sidebar.projectsBar", false)
    /// How long a group with no tab and no agent stays before it closes by itself: "hour", "day", "week" or "never".
    @_spi(Window) public static let closeEmptyGroups = Setting("workbench.emptyGroups.close", "day")
}

/// The shell's rows in Settings, beside its keys: what each row is called, its choices and its help.
extension Builtins {
    /// The Appearance rows: the theme and text first, then how the sidebar, the inspector and the window look.
    static func appearanceRows(_ app: AppModel) -> [SettingSpec] {
        [
            s(
                SettingKeys.theme, "Color theme", .theme,
                "The window, terminal and editor together.",
                help:
                    "The window, terminal and editor together. Match System switches with macOS between the light and dark themes picked under it; Ghostty keeps your Ghostty terminal colors.",
                choices: SettingChoices(
                    options: { ["auto", "ghostty"] + app.themes.themes.map(\.id) },
                    name: { value in
                        ThemeGallery.name(following: value) ?? app.themes.themes.first { $0.id == value }?.name ?? value
                    }), keywords: ["dark mode", "light mode", "colors"]),
            s(
                SettingKeys.appIcon, "App icon", .enum,
                "Kelp’s icon in the Dock.",
                help:
                    "Kelp’s icon in the Dock, also while Kelp is closed. Finder, Spotlight and notifications keep Black. The other icons look the same in every icon style of macOS.",
                options: AppIcon.allCases.map(\.rawValue),
                labels: Dictionary(uniqueKeysWithValues: AppIcon.allCases.map { ($0.rawValue, $0.name) }),
                look: .pictures, hidden: !AppIcon.canChoose, keywords: ["Dock icon", "logo"]),
            s(
                SettingKeys.textSize, "Text size", .enum,
                "Everything but code.",
                help:
                    "Everything but code: sidebar, inspector, tabs, bars and popovers. The terminal and the editor have their own font sizes.",
                options: ["normal", "large", "larger"], look: .pictures, keywords: ["zoom", "font size"]),
            s(
                SettingKeys.tabWidth, "Tab width", .enum,
                "Compact keeps six letters of a title, so more agents fit in a pane.",
                help:
                    "Compact keeps six letters of a title, so more agents fit in a pane. Automatic stays Regular "
                    + "while the tabs fit and turns Compact when they don’t. Also in a tab’s right-click menu.",
                options: ["auto", "regular", "compact"], labels: ["auto": String(localized: "Automatic")],
                look: .pictures),
            s(
                SettingKeys.tabHeight, "Tab height", .enum,
                "Compact gives a pane 8 pt more room under its tabs.",
                help: "Compact tabs are 24 pt in a 32 pt strip. Also in a tab’s right-click menu.",
                options: ["regular", "compact"], look: .pictures),
            s(
                SettingKeys.terminalOpacity, "Terminal opacity", .enum,
                "The desktop shows through the terminals, in any theme.",
                help:
                    "Under 100% the desktop shows through the terminals, and through the window around them, in any theme.",
                options: ["theme", "100", "90", "80", "70", "60", "50", "40"],
                labels: Dictionary(
                    uniqueKeysWithValues: ["100", "90", "80", "70", "60", "50", "40"].map {
                        ($0, "\($0)%")
                    }
                ).merging(["theme": String(localized: "From Theme")]) { $1 }, keywords: ["transparency"])
        ] + sidebarRows + inspectorRows + [
            s(
                SettingKeys.sideBySideButton, "Agents side by side button", .boolean,
                "In the title bar, with two agents or more; the command works either way.",
                help:
                    "In the title bar, right of the search, with two agents or more; right-click it to hide it. Agents Side by Side in the menu bar works either way.",
                group: "Window"),
            s(
                SettingKeys.awakeButton, "Keep Mac awake button", .boolean,
                "A cup in the title bar while the Mac is kept awake.",
                help:
                    "A cup in the title bar while the Mac is kept awake; right-click it to hide it. Tools › Keep Mac Awake works either way.",
                group: "Window"),
            s(
                SettingKeys.iconTheme, "File icon theme", .enum,
                "Icons in Files, Source Control and tabs.",
                help:
                    "Icons in Files, Source Control and tabs. VS Code icon themes work as they are: Settings › Extensions › Install…",
                group: "Window",
                choices: SettingChoices(
                    options: { app.fileIcons.themes.map(\.id) },
                    name: { value in app.fileIcons.themes.first { $0.id == value }?.label ?? value }))
        ]
    }

    static let generalRows = [
        s(
            SettingKeys.language, "Language", .enum, "Takes effect the next time Kelp opens.",
            // Each language in its own words, so it can be found whichever language Kelp is in.
            options: ["system", "en", "ru", "de", "es", "ja", "zh-Hans"],
            labels: [
                "system": String(localized: "Match System"), "en": "English", "ru": "Русский", "de": "Deutsch",
                "es": "Español", "ja": "日本語", "zh-Hans": "简体中文"
            ],
            icon: ("globe", NSColor(hex: 0x007AFF))),
        s(
            SettingKeys.confirmQuit, "Ask before quitting", .boolean,
            "⌘Q and closing the window ask “Quit Kelp?” first.", icon: ("power", NSColor(hex: 0x5856D6))),
        s(
            SettingKeys.cleanBuildsAfterDays, "Clean up unused builds", .number,
            "Deletes them for good. The next build makes them again.",
            help:
                "Once a day Kelp deletes the builds of your projects that nothing used for that long, also those in /tmp. What is in use stays. A project can be left out in its Disk Usage tab.",
            options: ["0", "3", "7", "30"],
            labels: [
                "0": String(localized: "Never"), "3": String(localized: "After \(3) Days"),
                "7": String(localized: "After \(7) Days"), "30": String(localized: "After \(30) Days")
            ],
            icon: ("internaldrive", NSColor(hex: 0x8E8E93)), keywords: ["Disk", "Space", "Clean", "Trash"]),
        s(
            SettingKeys.cleanScratchAfterDays, "Clean up chats’ scratch", .number,
            "Moves chats’ old temporary files to the Trash.",
            help:
                "Once a day Kelp moves the temporary folders of your projects’ chats to the Trash when nothing in them changed for that long. One that holds uncommitted work stays. A project can be left out in its Disk Usage tab.",
            options: ["0", "7", "30"],
            labels: [
                "0": String(localized: "Never"), "7": String(localized: "After \(7) Days"),
                "30": String(localized: "After \(30) Days")
            ],
            icon: ("internaldrive", NSColor(hex: 0x8E8E93)), keywords: ["Disk", "Space", "Clean", "Trash"])
    ]

    /// The rows of Appearance › Inspector: its panels and where their icons sit. They show here and in the icons' own
    /// right-click menu.
    @_spi(Window) public static let inspectorRows = [
        s(
            SettingKeys.hiddenPanels, "Panels", .panels, "Drag an icon in the inspector to move it.",
            group: "Inspector"),
        s(
            SettingKeys.inspectorIconsPosition, "Panel icons", .enum, options: ["top", "bottom", "side"],
            labels: [
                "top": String(localized: "Beside the Tabs"), "bottom": String(localized: "Under the Panel"),
                "side": String(localized: "Down the Side")
            ],
            look: .segments, group: "Inspector"),
        s(
            SettingKeys.inspectorIcons, "Icon alignment", .enum, options: ["left", "center", "right"],
            look: .segments, group: "Inspector"),
        // Switched by the inspector's button and ⌘E (`MainWindowController.toggleInspectorPanel`), not a row.
        s(
            SettingKeys.inspectorAutoHide, "Auto-hide inspector", .boolean,
            "Comes in while the pointer is at the window’s right edge.",
            group: "Inspector", hidden: true)
    ]

    /// The rows of Appearance › Sidebar: choices that change what people see in the list. The sidebar reads each one
    /// where it draws that part.
    static let sidebarRows = [
        // Switched by the sidebar's button and ⌘S (`MainWindowController.toggleSidebarPanel`), not a row.
        s(
            SettingKeys.sidebarAutoHide, "Auto-hide sidebar", .boolean,
            "Comes in while the pointer is at the window’s left edge, like the Dock. The sidebar button and its key "
                + "switch it.",
            group: "Sidebar", hidden: true),
        s(
            SettingKeys.rowHeight, "Row height", .enum,
            nil,
            help: "Match System follows Sidebar icon size in System Settings › Appearance.",
            options: ["system", "compact", "regular", "large"], labels: ["system": String(localized: "Match System")],
            look: .pictures, group: "Sidebar"),
        s(
            SettingKeys.agentDetail, "Show what an agent asks", .enum,
            "A second line under an agent: its question, or what went wrong.",
            options: ["needsYou", "always", "never"], labels: ["needsYou": String(localized: "When They Need You")],
            look: .pictures, group: "Sidebar"),
        s(
            SettingKeys.gitBadges, "Changes and pull requests", .boolean,
            "“+6 −2” and “#128” beside folders.",
            help: "“+6 −2” and “#128” beside folders. Off also stops checking GitHub for them.", group: "Sidebar"),
        s(
            SettingKeys.projectColor, "Project color", .enum,
            nil,
            help:
                "How the color from a project’s row menu shows. On the icon it also follows the project to the title bar, ⌃Tab and Needs You.",
            options: ["icon", "card"],
            labels: ["icon": String(localized: "On the Icon"), "card": String(localized: "Filled Card")],
            look: .pictures, group: "Sidebar"),
        s(
            SettingKeys.sidebarOrder, "Project order", .enum,
            "Agents First moves rows as agents start and stop.",
            options: ["manual", "active"],
            labels: ["manual": String(localized: "As You Arrange Them"), "active": String(localized: "Agents First")],
            look: .segments, group: "Sidebar"),
        s(
            SettingKeys.sidebarProjects, "Projects", .enum,
            "Recent folds the projects with nothing open that you haven’t opened for a week into one row at the end.",
            options: ["all", "recent"],
            labels: ["all": String(localized: "All"), "recent": String(localized: "Recent")],
            look: .segments, group: "Sidebar"),
        s(
            SettingKeys.projectsBar, "Projects bar", .boolean,
            "A bar over the list with each project’s icon. A click on one lists that project alone.", group: "Sidebar"),
        s(
            SettingKeys.closeEmptyGroups, "Close empty groups", .enum,
            "A group with no tabs and no agents closes by itself after this long, if nothing opens there.",
            help:
                "A group with no tabs and no agents closes by itself after this long, if nothing opens there. "
                + "An hourglass on its row counts down the last part. A group on a branch with work of its own "
                + "never closes by itself.",
            options: ["hour", "day", "week", "never"],
            labels: [
                "hour": String(localized: "After an Hour"), "day": String(localized: "After a Day"),
                "week": String(localized: "After a Week"), "never": String(localized: "Never")
            ], group: "Sidebar")
    ]
}
