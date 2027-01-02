// swift-tools-version:6.0
import PackageDescription

/// libghostty: Vendor/GhosttyKit.xcframework, built by scripts/build-ghostty.sh (too big for git), and beside it
/// libghostty-vt (Vendor/GhosttyVt.xcframework), the terminal without a window, for the daemon's screen reads.
/// What Kelp hears and speaks with: Vendor/KelpVoice.xcframework, built by scripts/build-voice.sh.
let ghosttyLinks: [LinkerSetting] = [
    .linkedFramework("Metal"), .linkedFramework("MetalKit"), .linkedFramework("QuartzCore"),
    .linkedFramework("CoreText"),
    .linkedFramework("CoreGraphics"), .linkedFramework("IOSurface"), .linkedFramework("Carbon"),
    .linkedFramework("UniformTypeIdentifiers"), .linkedLibrary("c++")
]

let package = Package(
    name: "Kelp",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "kelp", targets: ["kelp"]),
        .executable(name: "kelpd", targets: ["kelpd"]),
        .executable(name: "KelpApp", targets: ["KelpApp"]),
        .executable(name: "kelp-vm", targets: ["KelpVM"]),
        .executable(name: "kelp-resume", targets: ["KelpResume"]),
        .executable(name: "KelpGuest", targets: ["KelpGuest"])
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.0.0"),
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
        // Exact: 0.1.21 takes its highlight and fold queries from nvim-treesitter, which EditorKit's captures don't read
        .package(url: "https://github.com/CodeEditApp/CodeEditLanguages", exact: "0.1.20"),
        // Its own versions (0.10.0 holds the tree-sitter core 0.25.10), not the core's: no tag 0.25.0 exists, so a
        // fresh clone couldn't resolve. This URL, not tree-sitter/swift-tree-sitter it moved to, is the one
        // CodeEditLanguages names, so both stay one package.
        .package(url: "https://github.com/ChimeHQ/SwiftTreeSitter", from: "0.10.0"),
        .package(url: "https://github.com/swiftlang/swift-markdown", from: "0.9.0"),
        // Postgres and MySQL spoken by kelpd itself: no psql or mysql needed on the Mac
        .package(url: "https://github.com/vapor/postgres-nio", from: "1.21.0"),
        .package(url: "https://github.com/vapor/mysql-nio", from: "1.7.0"),
        // What their wire code imports itself (postgres-nio's bounds)
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.81.0"),
        .package(url: "https://github.com/apple/swift-nio-ssl.git", from: "2.25.0"),
        .package(url: "https://github.com/apple/swift-log.git", from: "1.5.3")
    ],
    targets: [
        // Extensions of types everyone uses (String, Data, Array) and what they need. A module with one of those compiles
        // every file with such a type again on any change, so they stand where nearly nothing changes.
        .target(name: "CoreBasics"),
        .target(
            name: "Core",
            dependencies: ["CoreBasics"],
            resources: [
                .copy("Resources/extensions.md"), .copy("Resources/rpc.json"),   // docs link to both
                // iOS machines' runner, an Xcode project of its own (IOSRunner)
                .copy("Resources/runner-pbxproj.txt"), .copy("Resources/runner-scheme.txt"),
                .copy("Resources/runner-app.txt"), .copy("Resources/runner-runner.txt"),
                // `kelp` on a remote project's host, for `kelp browser` there (HostKelp)
                .copy("Resources/kelp-on-host.sh"),
                // a terminal's shell integration here, which marks its commands (ShellIntegration)
                .copy("Resources/kelp-shell.zsh"), .copy("Resources/kelp-shell.bash"),
                .copy("Resources/kelp-shell.fish")
            ]),
        // Parts of Core that few files use. Any change to what Core offers compiles everything above it again; one to a
        // part, only the files that use it (`sharedModulesReachOnlyThoseWhoUseThem` keeps it so).
        .target(name: "CoreMachines", dependencies: ["Core"]),
        .target(name: "CorePhone", dependencies: ["Core"]),
        .target(name: "CoreDatabases", dependencies: ["Core"]),
        .target(name: "CoreUsage", dependencies: ["Core"]),
        .target(name: "CorePasswords", dependencies: ["Core"]),
        .target(
            name: "CoreEvents",
            dependencies: ["Core", "CoreDatabases", "CoreMachines", "CorePasswords", "CorePhone", "CoreUsage"]),
        .target(name: "GitKit", dependencies: ["Core"]),
        .target(name: "Agents", dependencies: ["Core", "CoreUsage"]),
        .target(name: "AgentData", dependencies: ["Core"]),
        .target(
            name: "Daemon",
            dependencies: [
                "Core", "CoreDatabases", "CoreMachines", "CorePasswords", "CorePhone", "CoreUsage", "GitKit", "Agents",
                "Integrations", "AgentData", "LSPKit",
                .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "PostgresNIO", package: "postgres-nio"),
                .product(name: "MySQLNIO", package: "mysql-nio"),
                .product(name: "NIOCore", package: "swift-nio"), .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "NIOSSL", package: "swift-nio-ssl"), .product(name: "Logging", package: "swift-log"),
                "GhosttyVt"
            ],
            resources: [.copy("Resources/phone")],   // the phone's page, which kelpd serves itself (PhoneServer)
            linkerSettings: [.linkedLibrary("c++")]),   // libghostty-vt's SIMD parts
        .target(name: "TerminalKit", dependencies: ["Core", "GhosttyKit"], linkerSettings: ghosttyLinks),
        .executableTarget(name: "kelpd", dependencies: ["Daemon"]),
        .executableTarget(name: "kelp", dependencies: ["Core", "CoreDatabases", "CoreMachines", "CoreUsage"]),
        // What Run Again types in a terminal to run a program's own way back (Sources/KelpResume), beside kelp.
        .executableTarget(name: "KelpResume"),
        // A virtual machine for agents (Core/VM/VMs.swift): the only program signed with the virtualization entitlement.
        .executableTarget(
            name: "KelpVM", dependencies: ["Core", "CoreMachines"], linkerSettings: [.linkedFramework("Virtualization")]
        ),
        // Inside a macOS machine: its apps' controls for agents, over SSH (Sources/KelpGuest). Copied in as an app.
        .executableTarget(name: "KelpGuest"),
        .target(name: "KelpDockTile"),   // the Dock's plug-in, which scripts/bundle.sh builds as one
        .target(name: "LSPKit", dependencies: ["Core"]),
        .target(name: "WorkbenchKit", dependencies: ["Core"]),
        .target(name: "Integrations", dependencies: ["Core", "GitKit"]),
        .target(
            name: "Markdown",
            dependencies: [
                "CoreBasics",
                .product(name: "Markdown", package: "swift-markdown", moduleAliases: ["Markdown": "SwiftMarkdown"])
            ],   // cmark-gfm, as SwiftMarkdown
            resources: [
                .copy("Resources/mermaid.min.js"), .copy("Resources/mermaid-LICENSE.txt"),   // mermaid 12.3.0, MIT
                // KaTeX 0.19.1, MIT: its woff2 fonts inlined into the CSS as data URLs
                .copy("Resources/katex.min.js"), .copy("Resources/katex.min.css"), .copy("Resources/katex-LICENSE.txt")
            ]),
        // The design system's sizes, colours and building blocks (panel bar, icon button, empty state): AppKit only.
        .target(name: "DesignKit"),
        // The grammars Kelp never uses, kept out of the app (left-out.c).
        .target(name: "GrammarsLeftOut"),
        .target(
            name: "EditorKit",
            dependencies: [
                "Core", "DesignKit", "Markdown", "GrammarsLeftOut",
                .product(name: "CodeEditLanguages", package: "CodeEditLanguages"),
                .product(name: "SwiftTreeSitter", package: "SwiftTreeSitter")
            ]),
        // The shell, and what an extension is given (`package` declarations): the window, the editor area, tabs, panels.
        .target(
            name: "KelpKit",
            dependencies: [
                "Core", "CoreEvents", "CoreDatabases", "CorePasswords", "CorePhone", "CoreUsage", "DesignKit", "Agents",
                "TerminalKit", "EditorKit", "Markdown", "WorkbenchKit",
                .product(name: "Sparkle", package: "Sparkle")
            ],
            resources: [
                .process("Resources/AgentLogos"),   // Lobe Icons 1.102.0, MIT (its LICENSE inside)
                .copy("Resources/AppIcons"),   // scripts/icon/build.py
                .copy("Resources/ProfileIcons")
            ]),   // the licences of the profile icons (Lucide, ISC; Feather, MIT)
        // Speech on this Mac: what is said written down, a voice, and the microphone and loudspeaker for both.
        .target(name: "SpeechKit", dependencies: ["KelpVoice"]),
        // The main window above the features: the sidebar, the inspector, the columns, the menus, the app's delegate. No
        // feature can name it, so an edit here compiles none of them again. What only it has of KelpKit is marked
        // `@_spi(Window)` there.
        .target(
            name: "KelpWindow",
            dependencies: [
                "KelpKit", "DesignKit", "Core", "CoreEvents", "CorePhone", "CoreUsage", "Agents", "TerminalKit",
                "EditorKit", "Markdown", "WorkbenchKit", .product(name: "Sparkle", package: "Sparkle")
            ]),
        // The built-in extensions: each sees only what KelpKit declares `package`, never the shell's own parts, nor another.
        .target(
            name: "BuiltinAgents",
            dependencies: [
                "KelpKit", "DesignKit", "Core", "CoreDatabases", "CorePhone", "CoreUsage", "Agents", "EditorKit",
                "Markdown", "TerminalKit", "WorkbenchKit", "SpeechKit"
            ],
            path: "Sources/Builtins/Agents"),
        .target(
            name: "BuiltinFiles",
            dependencies: ["KelpKit", "DesignKit", "Core", "Agents", "EditorKit", "Markdown", "WorkbenchKit"],
            path: "Sources/Builtins/Files"),
        .target(
            name: "BuiltinGit", dependencies: ["KelpKit", "DesignKit", "Core", "Agents", "EditorKit", "WorkbenchKit"],
            path: "Sources/Builtins/Git"),
        .target(
            name: "BuiltinBrowser",
            dependencies: ["KelpKit", "DesignKit", "Core", "CorePasswords", "CorePhone", "WorkbenchKit"],
            path: "Sources/Builtins/Browser"),
        .target(
            name: "BuiltinIssues",
            dependencies: ["KelpKit", "DesignKit", "Core", "Agents", "EditorKit", "Markdown", "WorkbenchKit"],
            path: "Sources/Builtins/Issues"),
        .target(
            name: "BuiltinActivity", dependencies: ["KelpKit", "DesignKit", "Core"], path: "Sources/Builtins/Activity"),
        .target(
            name: "BuiltinRoutines", dependencies: ["KelpKit", "DesignKit", "Core", "WorkbenchKit"],
            path: "Sources/Builtins/Routines"),
        .target(
            name: "BuiltinServers", dependencies: ["KelpKit", "DesignKit", "Core", "WorkbenchKit", "EditorKit"],
            path: "Sources/Builtins/Servers"),
        .target(name: "BuiltinBots", dependencies: ["KelpKit", "DesignKit", "Core"], path: "Sources/Builtins/Bots"),
        .target(
            name: "BuiltinMachines", dependencies: ["KelpKit", "DesignKit", "Core", "CoreMachines", "WorkbenchKit"],
            path: "Sources/Builtins/Machines"),
        .target(
            name: "BuiltinDatabases",
            dependencies: ["KelpKit", "DesignKit", "Core", "CoreDatabases", "WorkbenchKit", "EditorKit"],
            path: "Sources/Builtins/Databases"),
        .target(
            name: "BuiltinRun", dependencies: ["KelpKit", "DesignKit", "Core", "WorkbenchKit"],
            path: "Sources/Builtins/Run"),
        .target(
            name: "BuiltinWork", dependencies: ["KelpKit", "DesignKit", "Core", "WorkbenchKit"],
            path: "Sources/Builtins/Work"),
        .target(
            name: "BuiltinTasks", dependencies: ["KelpKit", "DesignKit", "Core", "WorkbenchKit", "EditorKit"],
            path: "Sources/Builtins/Tasks"),
        .executableTarget(
            name: "KelpApp",
            dependencies: [
                "KelpKit", "KelpWindow", "BuiltinAgents", "BuiltinFiles", "BuiltinGit", "BuiltinBrowser",
                "BuiltinIssues",
                "BuiltinActivity",
                "BuiltinRoutines", "BuiltinBots", "BuiltinServers", "BuiltinMachines", "BuiltinRun", "BuiltinDatabases",
                "BuiltinWork", "BuiltinTasks", "GhosttyKit"
            ],
            // SwiftPM records the deployment target (14.0) as the SDK the app was built with, and AppKit then draws the
            // macOS 14 look (compatibility mode). Naming a current SDK gets the system's own design on macOS 26+.
            // Limit: fixed at 26.0; raise it when a later SDK's look is wanted.
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
                    "-Xlinker", "-platform_version", "-Xlinker", "macos", "-Xlinker", "14.0", "-Xlinker", "26.0"
                ])
            ]
        ),
        .target(name: "TestSupportC", path: "Tests/TestSupportC"),
        .target(name: "TestSupport", dependencies: ["TestSupportC"], path: "Tests/TestSupport"),
        .testTarget(
            name: "CoreTests",
            dependencies: ["Core", "CoreEvents", "CoreDatabases", "CoreMachines", "CorePasswords", "TestSupport"]),
        .testTarget(name: "GitKitTests", dependencies: ["GitKit", "TestSupport"]),
        .testTarget(name: "KelpVMTests", dependencies: ["CoreMachines", "KelpVM", "TestSupport"]),   // kelp-vm's decisions, apart from Virtualization
        .testTarget(name: "KelpGuestTests", dependencies: ["KelpGuest"]),   // its socket's requests and answers
        .testTarget(name: "AgentsTests", dependencies: ["Agents", "TestSupport"], exclude: ["Screens"]),
        .testTarget(name: "AgentDataTests", dependencies: ["AgentData", "TestSupport"]),
        // What the daemon's tests share: a daemon of a test's own with a project, a chat that asks. Built only with tests.
        .target(
            name: "DaemonTestKit",
            dependencies: [
                "Daemon", "AgentData", "Agents", "Core", "CoreDatabases", "CorePhone", "GitKit", "TestSupport"
            ],
            path: "Tests/DaemonTestKit"),
        // The daemon's tests by subject: a change to it compiles again only those that are built. DaemonTests holds its
        // socket, rules, store and methods.
        .testTarget(
            name: "DaemonTests",
            dependencies: [
                "Daemon", "DaemonTestKit", "AgentData", "Agents", "Core", "CoreEvents", "CoreDatabases", "CoreMachines",
                "CorePhone",
                "CoreUsage", "GitKit", "TestSupport"
            ]),
        .testTarget(
            name: "DaemonCodeTests",
            dependencies: [
                "Daemon", "DaemonTestKit", "AgentData", "Agents", "Core", "CoreEvents", "CoreMachines", "CorePasswords",
                "GitKit",
                "LSPKit", "TestSupport"
            ]),
        .testTarget(
            name: "DaemonDatabasesTests",
            dependencies: [
                "Daemon", "DaemonTestKit", "AgentData", "Agents", "Core", "CoreDatabases", "GitKit", "TestSupport",
                .product(name: "NIOCore", package: "swift-nio")
            ]),
        .testTarget(
            name: "DaemonPhoneTests",
            dependencies: [
                "Daemon", "DaemonTestKit", "AgentData", "Agents", "Core", "CorePhone", "CoreUsage", "GitKit",
                "TestSupport"
            ]),
        .testTarget(
            name: "DaemonScreensTests",
            dependencies: [
                "Daemon", "DaemonTestKit", "AgentData", "Agents", "Core", "CoreEvents", "GitKit", "TestSupport"
            ]),
        .testTarget(
            name: "DaemonSessionsTests",
            dependencies: [
                "Daemon", "DaemonTestKit", "AgentData", "Agents", "Core", "CoreEvents", "GitKit", "TestSupport"
            ]),
        .testTarget(
            name: "DaemonUsageTests",
            dependencies: [
                "Daemon", "DaemonTestKit", "AgentData", "Agents", "Core", "CoreUsage", "GitKit", "TestSupport"
            ]),
        .testTarget(
            name: "DaemonWorkTests",
            dependencies: [
                "Daemon", "DaemonTestKit", "AgentData", "Agents", "Core", "CoreEvents", "GitKit", "Integrations",
                "TestSupport"
            ]),
        .testTarget(name: "LSPKitTests", dependencies: ["LSPKit", "TestSupport"]),
        .testTarget(name: "IntegrationsTests", dependencies: ["Integrations", "TestSupport"]),
        .testTarget(name: "MarkdownTests", dependencies: ["Markdown"]),
        .testTarget(name: "SpeechKitTests", dependencies: ["SpeechKit", "TestSupport"]),
        .testTarget(name: "WorkbenchKitTests", dependencies: ["WorkbenchKit", "Core", "TestSupport"]),
        .testTarget(name: "TerminalKitTests", dependencies: ["TerminalKit", "TestSupport"]),
        .testTarget(name: "KelpCLITests", dependencies: ["kelp", "Core", "CoreDatabases"]),   // the CLI's parsing and what it prints
        .testTarget(name: "ArchitectureTests", swiftSettings: [.unsafeFlags(["-O"])]),   // reads the sources: the rules in docs/architecture.md
        // What the app's tests share: an app and a daemon of a test's own, a window, a hand. Built only with tests.
        .target(
            name: "AppTestKit",
            dependencies: [
                "KelpKit", "KelpWindow", "DesignKit", "EditorKit", "WorkbenchKit", "Core", "GitKit", "Daemon",
                "TestSupport"
            ],
            path: "Tests/AppTestKit"),
        .target(
            name: "BrowserTestKit",
            dependencies: [
                "AppTestKit", "BuiltinBrowser", "KelpKit", "KelpWindow", "DesignKit", "WorkbenchKit", "Core",
                "TestSupport"
            ],
            path: "Tests/BrowserTestKit"),
        // A feature's tests, with the shell and that feature: KELP_BUILD=BuiltinBrowserTests builds no other feature.
        .testTarget(
            name: "KelpKitTests",
            dependencies: [
                "KelpKit", "AppTestKit", "Agents", "Core", "CoreDatabases", "CorePhone", "DesignKit", "EditorKit",
                "GitKit", "Markdown",
                "WorkbenchKit", "TestSupport"
            ]),
        .testTarget(
            name: "KelpWindowTests",
            dependencies: [
                "KelpWindow", "KelpKit", "AppTestKit", "Agents", "Core", "CoreDatabases", "CorePhone", "DesignKit",
                "EditorKit", "GitKit", "Markdown", "WorkbenchKit", "TestSupport"
            ]),
        .testTarget(
            name: "BuiltinAgentsTests",
            dependencies: [
                "BuiltinAgents", "AppTestKit", "AgentData", "Agents", "Core", "CoreDatabases", "CorePhone", "CoreUsage",
                "Daemon", "DesignKit", "EditorKit",
                "KelpDockTile", "KelpKit", "KelpWindow", "TerminalKit", "WorkbenchKit", "TestSupport"
            ]),
        .testTarget(
            name: "BuiltinBotsTests",
            dependencies: ["BuiltinBots", "AppTestKit", "Core", "DesignKit", "KelpKit", "TestSupport"]),
        .testTarget(
            name: "BuiltinBrowserTests",
            dependencies: [
                "BuiltinBrowser", "AppTestKit", "BrowserTestKit", "Agents", "Core", "CorePasswords", "CorePhone",
                "Daemon", "DesignKit", "KelpKit", "KelpWindow",
                "WorkbenchKit", "TestSupport"
            ]),
        .testTarget(
            name: "BuiltinDatabasesTests",
            dependencies: [
                "BuiltinDatabases", "AppTestKit", "Core", "CoreDatabases", "DesignKit", "KelpKit", "TestSupport"
            ]),
        .testTarget(
            name: "BuiltinFilesTests",
            dependencies: [
                "BuiltinFiles", "AppTestKit", "Core", "Daemon", "DesignKit", "EditorKit", "KelpKit", "KelpWindow",
                "Markdown",
                "WorkbenchKit", "TestSupport"
            ]),
        .testTarget(
            name: "BuiltinGitTests",
            dependencies: [
                "BuiltinGit", "AppTestKit", "Agents", "Core", "Daemon", "DesignKit", "GitKit", "KelpKit", "KelpWindow",
                "WorkbenchKit", "TestSupport"
            ]),
        .testTarget(
            name: "BuiltinIssuesTests",
            dependencies: ["BuiltinIssues", "AppTestKit", "Core", "DesignKit", "KelpKit", "TestSupport"]),
        .testTarget(
            name: "BuiltinMachinesTests",
            dependencies: ["BuiltinMachines", "AppTestKit", "Core", "KelpKit", "TestSupport"]),
        .testTarget(
            name: "BuiltinRoutinesTests", dependencies: ["BuiltinRoutines", "AppTestKit", "Core", "TestSupport"]),
        .testTarget(
            name: "BuiltinRunTests",
            dependencies: [
                "BuiltinRun", "AppTestKit", "Core", "DesignKit", "KelpKit", "KelpWindow", "WorkbenchKit", "TestSupport"
            ]),
        .testTarget(
            name: "BuiltinServersTests",
            dependencies: [
                "BuiltinServers", "AppTestKit", "Core", "DesignKit", "KelpKit", "KelpWindow", "WorkbenchKit",
                "TestSupport"
            ]),
        .testTarget(
            name: "BuiltinTasksTests",
            dependencies: ["BuiltinTasks", "AppTestKit", "Core", "DesignKit", "EditorKit", "KelpKit", "TestSupport"]),
        .testTarget(
            name: "BuiltinWorkTests", dependencies: ["BuiltinWork", "AppTestKit", "Core", "DesignKit", "TestSupport"]),
        // What needs several features at once, or Kelp whole.
        .testTarget(
            name: "KelpAppTests",
            dependencies: [
                "KelpApp", "AppTestKit", "BrowserTestKit", "Agents", "BuiltinActivity", "BuiltinAgents", "BuiltinBots",
                "BuiltinBrowser", "BuiltinDatabases", "BuiltinFiles", "BuiltinGit", "BuiltinIssues", "BuiltinMachines",
                "BuiltinRoutines", "BuiltinRun", "BuiltinServers", "BuiltinTasks", "BuiltinWork", "Core", "CoreEvents",
                "CoreDatabases", "CoreMachines", "CorePasswords", "CorePhone", "CoreUsage", "Daemon",
                "DesignKit", "EditorKit", "GitKit", "KelpKit", "KelpWindow", "WorkbenchKit", "TestSupport"
            ]),
        .binaryTarget(name: "GhosttyKit", path: "Vendor/GhosttyKit.xcframework"),
        .binaryTarget(name: "GhosttyVt", path: "Vendor/GhosttyVt.xcframework"),
        .binaryTarget(name: "KelpVoice", path: "Vendor/KelpVoice.xcframework")
    ]
)

// KELP_BUILD="CoreTests ArchitectureTests": only these targets and what they need, the rest of the package left out, so
// `swift test` builds and runs just them. A new declaration in Core compiles again every file that imports it: 1,487 s of
// processor time with all the tests, 120 s with CoreTests alone.
if let named = Context.environment["KELP_BUILD"], !named.isEmpty {
    // What a test module needs and doesn't import: the programs that the daemon's tests and an `AppRig` start; for MarkdownTests a target that uses our
    // Markdown, as without one SwiftPM takes it and swift-markdown's for one name.
    let alsoNeeds = [
        "DaemonTestKit": ["kelp", "kelpd", "KelpResume"], "AppTestKit": ["kelp", "kelpd"],
        "MarkdownTests": ["EditorKit"]
    ]
    var kept: Set<String> = [], next = named.split(separator: " ").map(String.init)
    while let name = next.popLast() {
        guard let target = package.targets.first(where: { $0.name == name }) else {
            fatalError("KELP_BUILD: no target \(name)")
        }
        guard kept.insert(name).inserted else { continue }
        next += alsoNeeds[name] ?? []
        for dependency in target.dependencies {
            switch dependency {
            case .targetItem(let name, _): next.append(name)
            case .byNameItem(let name, _): next.append(name)
            default: break   // another package's product
            }
        }
    }
    package.targets.removeAll { !kept.contains($0.name) }
    package.products.removeAll { !kept.isSuperset(of: ($0 as? Product.Executable)?.targets ?? []) }
}
