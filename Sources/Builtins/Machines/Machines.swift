import AppKit
import Core
import CoreMachines
import DesignKit
import KelpKit
import UniformTypeIdentifiers
import WorkbenchKit

/// Kelp's virtual machines (VMs.swift), as the sidebar's Machines block and a machine's tab ("vm:<name>") see
/// them.
@MainActor
enum Machines {
    /// Whether any Xcode is installed, by any name (Xcode-beta.app, or Xcode_27.1.app as CI names it), because they
    /// share its bundle ID. Xcodes.app, which installs them, doesn't.
    private static var xcodeInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.dt.Xcode") != nil
    }

    /// The kinds of machine the sidebar's Machines + offers. `missing` says what this Mac lacks for one (Apple
    /// silicon, an Android SDK, Xcode).
    static var machineChoices: [(title: String, image: String, missing: String?)] {
        #if arch(arm64)
            let silicon: String? = nil
        #else
            let silicon: String? = String(localized: "Needs a Mac with Apple silicon")
        #endif
        let sdk = AndroidSDK.avdmanager != nil && AndroidSDK.newestImage() != nil
        let xcode = Self.xcodeInstalled || ProcessInfo.processInfo.environment["DEVELOPER_DIR"] != nil
        return [
            (String(localized: "Linux (Debian 13)"), "debian-13", silicon),
            (String(localized: "macOS…"), "macos", silicon),
            (
                String(localized: "Android"), "android",
                sdk ? nil : String(localized: "Needs Android Studio’s SDK with an arm64 system image")
            ),
            (String(localized: "iOS"), "ios", xcode ? nil : String(localized: "Needs Xcode with an iOS simulator"))
        ]
    }

    /// File › New Machine… (and Open Quickly's command): lists the kinds the sidebar's + offers where the palette
    /// shows. A kind this Mac can't run says why, and no machine is made.
    static func chooseNew(_ app: AppModel) {
        let choices = machineChoices
        app.workbench.showList(
            String(localized: "New machine"), keys: String(localized: "↩ makes it · esc closes")
        ) { typed in
            let text = typed.lowercased()
            func shown(_ title: String) -> Bool { text.isEmpty || title.lowercased().contains(text) }
            let kinds = choices.filter { shown($0.title) }.map { choice in
                QuickItem(
                    choice.title, detail: choice.missing ?? "",
                    icon: choice.image == "macos" ? "apple.logo" : choice.image == "ios" ? "iphone" : "shippingbox",
                    open: { choice.missing == nil ? newMachine(app, choice.image) : NSSound.beep() })
            }
            let fromFile = String(localized: "From a File…")
            guard shown(fromFile) else { return kinds }
            let file = QuickItem(
                fromFile,
                detail: String(localized: "macOS from a restore image (.ipsw), Linux from a cloud image’s raw disk"),
                icon: "doc", open: { machineFromFile(app) })
            return kinds + [file]
        }
    }

    /// Makes a machine from a file of the user's: macOS from its restore image, Linux from a cloud image's raw disk.
    static func machineFromFile(_ app: AppModel) {
        Task {
            let panel = NSOpenPanel()
            panel.message = String(
                localized: "A macOS restore image (.ipsw) or a Linux cloud image’s raw disk (.raw, .img)")
            panel.allowedContentTypes = ["ipsw", "raw", "img"].compactMap { UTType(filenameExtension: $0) }
            guard await runSheet(panel) == .OK, let url = panel.url else { return }
            newMachine(app, url.pathExtension.lowercased() == "ipsw" ? "macos" : "linux", file: url.path)
        }
    }

    /// Makes a machine with the next free name ("debian", "debian2"…). It shows in the sidebar at once, with how far it
    /// got. macOS asks first, since it downloads over 20 GB, unless it is made from a file of the user's.
    static func newMachine(_ app: AppModel, _ image: String, file: String? = nil) {
        Task {
            if image == "macos", file == nil {
                let detail = String(
                    localized: """
                        Kelp downloads macOS from Apple (over 20 GB), installs and sets it up: about 20 minutes. \
                        It takes 6 GB of memory while it runs, none while it sleeps.
                        """)
                guard
                    await confirm(
                        String(localized: "Make a macOS machine?"), detail: detail, action: String(localized: "Make It")
                    )
                else { return }
            }
            let base =
                ["debian-13": "debian", "linux": "linux", "macos": "macos", "android": "android", "ios": "iphone"][
                    image] ?? "vm"
            var name = base, n = 2
            while machineList(app).contains(where: { $0.id == name }) {
                name = "\(base)\(n)"
                n += 1
            }
            await change(app, VMCreate(name: name, image: image, file: file))
        }
    }

    /// Opens the machine's tab on the screen in front, or its page in a window of its own.
    static func openMachine(_ app: AppModel, _ name: String, ownWindow: Bool = false) {
        if ownWindow { return app.workbench.openInOwnWindow(TabURI.machine(name)) }
        app.workbench.open(TabURI.machine(name), workspace: app.workbench.workspaceId ?? app.worktrees.first?.id)
    }

    /// Opens a terminal with the machine's shell, in this screen's project folder, which is shared at the same path; or
    /// in its home folder when that folder can't be shared or belongs to a remote project.
    static func runInMachine(_ app: AppModel, _ name: String) {
        let shell = machineShell(app, name)
        app.workbench.starterForNewTab?.run(command: shell.line, title: name, cwd: shell.cwd)
    }

    /// The command that opens the machine's shell from the screen in front, and where on this Mac it runs when that
    /// isn't the project's folder.
    static func machineShell(_ app: AppModel, _ name: String) -> (line: String, cwd: String?) {
        let folder = app.worktree(app.workbench.workspaceId)?.path
        // A remote project's folder is on its host, not here to share. So the terminal opens in the machine's home,
        // run from this Mac, because `kelp` isn't on the host.
        let remote = folder.map { RemoteHost.of($0) != nil } ?? false
        let home = remote || (folder.map { !VMs.mayShare($0) } ?? true)
        return ("kelp vm run " + ShellQuote.word(name) + (home ? " --home" : ""), remote ? NSHomeDirectory() : nil)
    }

    /// Run Terminals In ▸ This Mac or a machine. From then on, the project's new terminals and Run commands start in
    /// that machine, in the same folder (the daemon's `SessionSetup.inMachine`). The project's agents stay here and
    /// reach the machine with `kelp vm run`. Only this Mac's projects get it, and only machines that share folders
    /// (Linux, macOS) are listed.
    static func addRunIn(to menu: NSMenu, _ repo: Repo, _ app: AppModel) {
        let machines = machineList(app).filter { $0.machine.kind.sharesFolders && $0.notMade != true }
        guard RemoteHost.of(repo.path) == nil, !machines.isEmpty else { return }
        var all: [String: JSONValue] = [:]
        if case .object(let saved)? = app.uiState[Repo.machineKey] { all = saved }
        let now = all[repo.id]?.string
        let sub = NSMenu()
        func pick(_ name: String?) {
            all[repo.id] = name.map(JSONValue.string)
            Task { await app.uiState.save(Repo.machineKey, .object(all)) }
        }
        sub.add(String(localized: "This Mac")) { pick(nil) }.state = now == nil ? .on : .off
        sub.addItem(.separator())
        for info in machines {
            let name = info.machine.name
            sub.add(name) { pick(name) }.state = now == name ? .on : .off
        }
        menu.add(String(localized: "Run Terminals In"), submenu: sub)
        menu.addItem(.separator())
    }

    /// The machines as the daemon last listed them (`WatchTopic.machines`).
    static func machineList(_ app: AppModel) -> [VMInfo] { app.latest(MachinesEvent.self)?.machines ?? [] }

    /// Whether there's something to run in: not while the machine is being made, or when making it failed.
    static func usable(_ info: VMInfo) -> Bool { info.state != .creating && info.notMade != true }

    /// Starts, sleeps or stops a machine. Its row follows as the daemon pushes the list again.
    static func control(_ app: AppModel, machine name: String, _ action: VMControl.Action) {
        Task { await change(app, VMControl(name: name, action: action)) }
    }

    /// Makes a machine whose making failed again, as it was (`vm.create` with its name alone).
    static func makeAgain(_ app: AppModel, _ name: String) {
        Task { await change(app, VMCreate(name: name)) }
    }

    /// Asks the daemon for a change to a machine, then reads the list again as the daemon has it now, so there is one
    /// source for it, not a copy patched here. False if the change failed (a banner said why).
    @discardableResult static func change<M: RPCMethod>(_ app: AppModel, _ method: M) async -> Bool {
        guard await app.call(method) != nil else { return false }
        app.watchAgain(.machines)
        return true
    }

    /// Asks first, then stops the machine and erases its folder (disk, keys, password), so there's no getting it back.
    /// A machine still being made stops being made (Stop Making), and what it downloaded is dropped.
    static func deleteMachine(_ app: AppModel, _ info: VMInfo) {
        let name = info.machine.name
        Task {
            let size = info.diskMiB.map { bytes($0 << 20) }
            let detail =
                size.map {
                    String(localized: "Its disk and everything on it (\($0)) are erased. This can’t be undone.")
                }
                ?? String(localized: "Its disk and everything on it are erased. This can’t be undone.")
            let asked =
                info.state == .creating
                ? await confirm(
                    String(localized: "Stop making “\(name)”?"),
                    detail: String(localized: "What it downloaded and made so far is deleted."),
                    action: String(localized: "Stop Making"), destructive: true)
                : await confirm(
                    String(localized: "Delete “\(name)”?"), detail: detail, action: String(localized: "Delete"),
                    destructive: true)
            guard asked else { return }
            guard await change(app, VMControl(name: name, action: .delete)) else { return }
            app.workbench.closeTab(uri: TabURI.machine(name))
        }
    }

    /// What a machine's state reads as, and in what colour: grey, running or not, and red only when it broke.
    static func machineWord(_ vmInfo: VMInfo) -> (text: String, color: NSColor) {
        switch vmInfo.state {
        case .running: (String(localized: "Running"), .secondaryLabelColor)
        case .starting: (String(localized: "Starting…"), .secondaryLabelColor)
        case .paused: (String(localized: "Paused"), .secondaryLabelColor)
        case .sleeping: (String(localized: "Asleep"), .secondaryLabelColor)
        case .off: (String(localized: "Off"), .secondaryLabelColor)
        case .creating: (String(localized: "Being made"), .secondaryLabelColor)
        case .error:
            vmInfo.notMade == true
                ? (String(localized: "Failed"), .textRed) : (String(localized: "Didn’t start"), .textRed)
        }
    }

    /// How far making the machine got: the step in the user's words, and how far ("Downloading macOS 27.2 · 43%").
    static func stepText(_ vmInfo: VMInfo) -> String {
        let what = vmInfo.detail ?? ""
        let text: String =
            switch vmInfo.step {
            case .asking: String(localized: "Asking Apple for the latest macOS")
            case .downloading: String(localized: "Downloading \(what)")
            case .checking: String(localized: "Checking \(what)")
            case .unpacking: String(localized: "Unpacking \(what)")
            case .disk: String(localized: "Making its disk")
            case .installing: String(localized: "Installing \(what)")
            case .firstBoot: String(localized: "Setting macOS up (a few minutes)")
            case .lettingIn: String(localized: "Letting Kelp in")
            case .device: String(localized: "Making its device from \(what)")
            case .building: String(localized: "Building Kelp’s runner")
            case .starting, nil: String(localized: "Starting for the first time")
            }
        return text + (vmInfo.progress.map { " · " + $0.formatted(.percent.precision(.fractionLength(0))) } ?? "")
    }

    /// The machine's second line: what it takes of the Mac (CPU and memory while it runs, else its disk) and what runs
    /// in it. With `short`, for the row, a sleeping machine shows its disk alone, and how fast it wakes is left to the
    /// tooltip, because it didn't fit the row.
    static func machineLine(_ app: AppModel, _ info: VMInfo, short: Bool = false) -> String {
        switch info.state {
        case .creating: return stepText(info)
        case .error: return info.detail ?? ""
        case .sleeping, .off:
            let wake =
                info.state == .off
                ? String(localized: "Boots in a few seconds")
                : info.machine.kind == .linux
                    ? String(localized: "Wakes in under a second") : String(localized: "Wakes in a few seconds")
            guard let disk = info.diskMiB else { return wake }
            let size = String(localized: "\(bytes(disk << 20)) on disk")
            return short ? size : size + " · " + wake
        default:
            var parts: [String] = []
            if let cpu = info.cpu { parts.append(String(localized: "\(String(format: "%.0f%%", cpu)) CPU")) }
            if let memory = info.memoryMiB { parts.append(bytes(memory << 20)) }
            let connections = info.connections ?? 0
            if connections > 0 {
                parts.append(String(localized: "\(connections) running"))
            }
            // Nothing runs, but an agent drives the machine's screen (`VMInfo.sessions` names it then).
            else if let sessionId = info.sessions?.first {
                parts.append(
                    String(localized: "\(app.catalog.name(app.session(sessionId)?.agent)) is using the screen"))
            } else {
                parts.append(String(localized: "Nothing running"))
            }
            return parts.joined(separator: " · ")
        }
    }
}

extension VMImage {
    /// The image's mark in the sidebar: its distribution's letter on its colour.
    var mark: (letter: String, color: NSColor) {
        switch id {
        case let imageId where imageId.hasPrefix("debian"): ("D", NSColor(hex: 0xA80030))
        case "macos": ("", NSColor(hex: 0x5A6B8C))
        case "android": ("", NSColor(hex: 0x2E9E5B))
        case "ios": ("", NSColor(hex: 0x3478F6))
        default: (String(title.prefix(1)), .systemGray)
        }
    }
}

extension TabURI {
    static func machine(_ name: String) -> String { "vm:" + name }
}
