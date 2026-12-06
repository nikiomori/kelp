import AppKit
import GhosttyKit

/// Colors and font from the IDE's theme and settings (nil = keep Ghostty's config / defaults).
public struct TerminalAppearance: Equatable, Sendable {
    public var useGhosttyConfig = true
    public var background: String?, foreground: String?, cursor: String?, selection: String?
    public var palette: [String] = []
    public var fontFamily: String?, fontSize: Double?
    public var cursorStyle: String?
    public var optionAsAlt = false
    /// Under 1: what's behind the terminal shows through its background.
    public var opacity: Double?
    /// A `TerminalShader` by name.
    public var shader: String?
    public init() {}

    var configText: String {
        var lines: [String] = []
        if let value = background { lines.append("background = \(value)") }
        if let value = foreground { lines.append("foreground = \(value)") }
        if let value = cursor { lines.append("cursor-color = \(value)") }
        if let value = selection { lines.append("selection-background = \(value)") }
        for (index, color) in palette.prefix(16).enumerated() { lines.append("palette = \(index)=\(color)") }
        if let value = fontFamily, !value.isEmpty { lines.append("font-family = \(value)") }
        if let value = fontSize { lines.append("font-size = \(value)") }
        if let value = cursorStyle { lines.append("cursor-style = \(value)") }
        if optionAsAlt { lines.append("macos-option-as-alt = true") }
        if let value = opacity, value < 1 { lines.append("background-opacity = \(value)") }
        // Still, so a terminal only redraws when it has something new.
        if let path = shader.flatMap(TerminalShader.file) {
            lines += ["custom-shader = \(path)", "custom-shader-animation = false"]
        }
        return lines.joined(separator: "\n")
    }
}

// Terminal backend on libghostty (Metal rendering, Ghostty's input and selection). Input handling follows
// Ghostty's own macOS SurfaceView (MIT): https://github.com/ghostty-org/ghostty/tree/main/macos/Sources/Ghostty

/// A surface's way to its view (its userdata): weak, as a surface being retired has outlived the view.
@MainActor
final class SurfaceLink {
    weak var view: GhosttyTerminalView?
    /// It called back since this was last cleared (`GhosttyRuntime.retire`).
    var heard = false
}

/// One libghostty app per process; surfaces (terminal views) hang off it.
@MainActor
public final class GhosttyRuntime {
    public static let shared = GhosttyRuntime()
    private(set) var app: ghostty_app_t?
    let surfaces = NSHashTable<GhosttyTerminalView>.weakObjects()
    /// Set before the first terminal opens; `configure` changes it later.
    static var appearance = TerminalAppearance()
    public private(set) static var started = false
    /// Copying from a terminal drops what TUIs draw around text: borders, the agent's gutter, trailing spaces.
    static var cleanCopy = true
    /// The pasteboard's `changeCount` after a program in a terminal last wrote it (OSC 52), while nothing else has.
    static var programCopy: Int?
    /// The clipboard terminals copy to and paste from: tests give their own, so they leave the user's alone.
    static var pasteboard = NSPasteboard.general
    /// Typing hides the pointer, moving the mouse shows it (`mouse-hide-while-typing`): tests see it here.
    static var hidePointer: @MainActor (Bool) -> Void = { NSCursor.setHiddenUntilMouseMoves($0) }

    /// Settings' look and copying for terminals: those to come start with them, the open ones change now.
    public static func apply(_ appearance: TerminalAppearance, cleanCopy: Bool) {
        Self.cleanCopy = cleanCopy
        guard appearance != Self.appearance else { return }
        if started { shared.configure(appearance) } else { Self.appearance = appearance }
    }

    /// Applies a new appearance to every open terminal.
    func configure(_ appearance: TerminalAppearance) {
        Self.appearance = appearance
        guard let app else { return }
        let cfg = Self.makeConfig()
        ghostty_app_update_config(app, cfg)
        for view in surfaces.allObjects {
            if let surface = view.surface { ghostty_surface_update_config(surface, cfg) }
        }
        ghostty_config_free(cfg)
    }

    func register(_ view: GhosttyTerminalView) { surfaces.add(view) }

    /// Surfaces whose view is gone and which aren't freed yet.
    private(set) var retiring = 0

    /// Frees a surface whose view is gone, once nothing has come from it for 2 s. `ghostty_surface_free` waits for the
    /// surface's threads, and its reader first goes through all it has read, up to its buffers (256 KiB) and what the
    /// tty holds, posting to the app's mailbox (64 messages for all surfaces, one per title a program sets, thousands
    /// in a replayed history), which only a tick on this thread empties: freed with the reader behind, the app stopped
    /// for good. So the program gets the hangup and the reader finishes with the ticks going on. Neither the exit nor
    /// one quiet look says it has: the reader runs below this thread, and a busy Mac can leave it unrun for a look or
    /// more with thousands of titles still to post.
    /// Limit: one that ignores its hangup and keeps printing stays until the app quits, rather than stopping it; a
    /// reader left unrun for the whole 2 s would still stop the app.
    func retire(_ surface: ghostty_surface_t, _ link: SurfaceLink) {
        retiring += 1
        _ = Task {
            var quiet = 0   // looks in a row with nothing from it
            while quiet < 40 {
                Self.hangUp(surface)
                link.heard = false
                try await Task.sleep(for: .milliseconds(50))   // never cancelled: nothing holds this task
                quiet = link.heard ? 0 : quiet + 1
            }
            ghostty_surface_free(surface)
            retiring -= 1
        }
    }

    /// As Ghostty stops a program: to its process group, as the `login` above it is root's and ends with it.
    private static func hangUp(_ surface: ghostty_surface_t) {
        let group = pid_t(truncatingIfNeeded: ghostty_surface_foreground_pid(surface))
        if group > 1 { killpg(group, SIGHUP) }
    }

    private static func makeConfig() -> ghostty_config_t? {
        let cfg = ghostty_config_new()
        let defaultsFile = FileManager.default.temporaryDirectory.appendingPathComponent(
            "kelp-ghostty-defaults-\(getpid()).conf")
        try? defaults.write(to: defaultsFile, atomically: true, encoding: .utf8)
        ghostty_config_load_file(cfg, defaultsFile.path)   // first: the user's Ghostty config may change them
        if appearance.useGhosttyConfig { ghostty_config_load_default_files(cfg) }   // the user's Ghostty theme, font, cursor…
        let overridesFile = FileManager.default.temporaryDirectory.appendingPathComponent(
            "kelp-ghostty-\(getpid()).conf")
        try? (overrides + "\n" + appearance.configText).write(to: overridesFile, atomically: true, encoding: .utf8)
        ghostty_config_load_file(cfg, overridesFile.path)
        ghostty_config_finalize(cfg)
        return cfg
    }

    private init() {
        guard ghostty_init(UInt(CommandLine.argc), CommandLine.unsafeArgv) == GHOSTTY_SUCCESS else { return }
        Self.started = true
        let cfg = Self.makeConfig()
        setUp(cfg)
    }

    /// Under the user's Ghostty config: text keeps about 3:1 contrast with its background, so colours picked for a dark
    /// terminal (Claude Code's near-white greys) stay readable on a light one, and dark ones on a dark one. Just under 3:
    /// at 3 Nord's red, 3.06:1 by the book, came out white, and errors looked like any other text.
    /// Limit: Ghostty holds text against the background times its opacity, so a light terminal counts as grey: at 50%,
    /// colours over 0.14 luminance go black. A light theme that's see-through picks its palette for it (Frost does).
    /// Scrollback: 4 MB per terminal (bytes, the visible screen included; Ghostty's default is 10 MB, grown lazily). A
    /// replayed agent history fills it, and every open terminal holds its own. Here, not in `overrides`: the user's own
    /// Ghostty config may set another. Typing hides the pointer until the mouse moves, as in Terminal and Xcode.
    private static let defaults = """
        minimum-contrast = 2.9
        scrollback-limit = 4000000
        mouse-hide-while-typing = true
        """

    // Full-screen programs (vim, htop, lazygit) fill the margin with their own background, not a frame of the theme's.
    // App shortcuts (⌘T, ⌘D, ⌘W…) belong to Kelp; Ghostty keeps only terminal ones. Text size too: Ghostty's would change
    // one terminal, Kelp's commands change them all and the editor.
    // ⇧↩ types a line feed: a new line in agent prompts (Claude Code, Codex) instead of sending the message.
    // `clear` drops Ghostty's Mac editing keys too, so they come back as Ghostty has them: ⌘← ⌘→ to the line's ends
    // (^A ^E), ⌘⌫ deletes the line (^U), ⌥← ⌥→ by word (Esc b, Esc f). ⌘↑ ⌘↓ are Kelp's Previous and Next Prompt.
    // A `text:` escape is Ghostty's, so its backslash is doubled here: Swift's own `\n` left ⇧↩ typing nothing.
    static let overrides = """
        keybind = clear
        keybind = super+c=copy_to_clipboard
        keybind = super+v=paste_from_clipboard
        keybind = super+a=select_all
        keybind = super+k=clear_screen
        keybind = shift+page_up=scroll_page_up
        keybind = shift+page_down=scroll_page_down
        keybind = shift+enter=text:\\n
        keybind = super+home=scroll_to_top
        keybind = super+end=scroll_to_bottom
        keybind = super+left=text:\\x01
        keybind = super+right=text:\\x05
        keybind = super+backspace=text:\\x15
        keybind = alt+left=esc:b
        keybind = alt+right=esc:f
        confirm-close-surface = false
        clipboard-paste-protection = true
        clipboard-write = ask
        window-padding-x = 12
        window-padding-y = 8
        window-padding-color = extend
        abnormal-command-exit-runtime = 0
        """

    private func setUp(_ cfg: ghostty_config_t?) {
        var rt = ghostty_runtime_config_s()
        rt.userdata = nil
        rt.supports_selection_clipboard = false
        rt.wakeup_cb = { _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { if let app = GhosttyRuntime.shared.app { ghostty_app_tick(app) } }
            }
        }
        rt.action_cb = { _, target, action in
            MainActor.assumeIsolated { GhosttyRuntime.shared.handle(target, action) }
        }
        rt.read_clipboard_cb = { ud, _, state, mimes, count, list in
            MainActor.assumeIsolated {
                GhosttyTerminalView.from(ud)?.readClipboard(state: state, mimes: mimes, count: count, list: list)
                    ?? GHOSTTY_CLIPBOARD_READ_UNSUPPORTED
            }
        }
        rt.confirm_read_clipboard_cb = { ud, confirm, state, request in
            MainActor.assumeIsolated {
                GhosttyTerminalView.from(ud)?.confirmClipboard(confirm, state: state, request: request)
            }
        }
        // `fromProgram`: an OSC 52 write (Claude Code copies that way over ssh), which `clipboard-write = ask` flags.
        rt.write_clipboard_cb = { ud, _, contents, count, fromProgram in
            guard let contents, count > 0 else { return }
            var text: String?
            for index in 0..<count {
                let item = contents[index]
                guard let mime = item.mime.map({ String(cString: $0) }), mime.hasPrefix("text/plain"),
                    let data = item.data
                else { continue }
                text = String(bytes: UnsafeRawBufferPointer(start: data, count: item.len), encoding: .utf8)
            }
            if let raw = text {
                let view = MainActor.assumeIsolated { GhosttyTerminalView.from(ud) }   // Ghostty writes on the main thread
                // Later: the selection is read under the lock Ghostty holds while it writes.
                DispatchQueue.main.async { [weak view] in
                    MainActor.assumeIsolated {
                        let text =
                            GhosttyRuntime.cleanCopy && !fromProgram
                            ? TerminalCopy.clean(raw, from: view?.selectionColumn ?? 0, columns: view?.gridSize?.cols)
                            : raw
                        let pb = GhosttyRuntime.pasteboard
                        pb.clearContents()
                        pb.setString(text, forType: .string)
                        GhosttyRuntime.programCopy = fromProgram ? pb.changeCount : nil
                        if !fromProgram, let view { view.onCopy?(view.selectionRects) }
                    }
                }
            }
        }
        rt.close_surface_cb = { ud, _ in
            MainActor.assumeIsolated { GhosttyTerminalView.from(ud)?.onExit?() }
        }
        app = ghostty_app_new(&rt, cfg)
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { if let app = GhosttyRuntime.shared.app { ghostty_app_set_focus(app, true) } }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { if let app = GhosttyRuntime.shared.app { ghostty_app_set_focus(app, false) } }
        }
    }

    private func handle(_ target: ghostty_target_s, _ action: ghostty_action_s) -> Bool {
        let view: GhosttyTerminalView? =
            target.tag == GHOSTTY_TARGET_SURFACE
            ? target.target.surface.flatMap { GhosttyTerminalView.from(ghostty_surface_userdata($0)) } : nil
        switch action.tag {
        case GHOSTTY_ACTION_SET_TITLE:
            if let title = action.action.set_title.title { view?.onTitle?(String(cString: title)) }
            return true
        case GHOSTTY_ACTION_OPEN_URL:
            let openURL = action.action.open_url
            guard let start = openURL.url else { return false }
            if let string = String(
                bytes: UnsafeRawBufferPointer(start: start, count: Int(openURL.len)), encoding: .utf8),
                let url = URL(string: string)
            {
                if let handler = view?.onOpenURL { handler(url) } else { NSWorkspace.shared.open(url) }
            }
            return true
        case GHOSTTY_ACTION_MOUSE_SHAPE:
            if let view {
                view.cursor = GhosttyTerminalView.cursor(for: action.action.mouse_shape)
                view.window?.invalidateCursorRects(for: view)
            }
            return true
        case GHOSTTY_ACTION_MOUSE_VISIBILITY:
            Self.hidePointer(action.action.mouse_visibility == GHOSTTY_MOUSE_HIDDEN)
            return true
        case GHOSTTY_ACTION_MOUSE_OVER_LINK:
            let link = action.action.mouse_over_link
            view?.overLink(
                link.url.flatMap {
                    String(bytes: UnsafeRawBufferPointer(start: $0, count: Int(link.len)), encoding: .utf8)
                } ?? "")
            return true
        case GHOSTTY_ACTION_CELL_SIZE:
            view?.cellSize = NSSize(
                width: Double(action.action.cell_size.width), height: Double(action.action.cell_size.height))
            return true
        case GHOSTTY_ACTION_RING_BELL:
            return true   // agents ring constantly; status dots carry that signal
        case GHOSTTY_ACTION_SHOW_CHILD_EXITED:
            return true   // the pane's own bar says the program ended: no "Process exited" line under its output
        case GHOSTTY_ACTION_START_SEARCH:
            view?.onSearch?(.started(action.action.start_search.needle.map { String(cString: $0) } ?? ""))
            return true
        case GHOSTTY_ACTION_END_SEARCH:
            view?.onSearch?(.ended)
            return true
        case GHOSTTY_ACTION_SEARCH_TOTAL:
            view?.onSearch?(.total(Int(action.action.search_total.total)))
            return true
        case GHOSTTY_ACTION_SEARCH_SELECTED:
            view?.onSearch?(.selected(Int(action.action.search_selected.selected)))
            return true
        case GHOSTTY_ACTION_SCROLLBAR:
            let scrollbar = action.action.scrollbar
            view?.scrolled(
                total: Double(scrollbar.total), offset: Double(scrollbar.offset), length: Double(scrollbar.len))
            return true
        default:
            return false
        }
    }
}
