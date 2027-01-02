// Developer aids for debug builds: the keys KELP_TYPE sends, the hovers KELP_HOVER sends, and the end of a snapshot.
import AppKit
import Core
import CoreUsage
import DesignKit
@_spi(Window) import KelpKit
import WebKit

#if DEBUG

    extension AppDelegate {
        static var hovered = false
        static var filmed = false
        /// The function keys KELP_TYPE knows, written as `{f2}` or `{shift+f12}`.
        static let functionKeys: [String: (char: String, code: UInt16)] = [
            "f2": ("\u{F705}", 120), "f8": ("\u{F70B}", 100), "f12": ("\u{F70F}", 111)
        ]
        /// Quits, and also stops the daemon the app started when the snapshot has a KELP_HOME of its own, because each
        /// such daemon would stay behind. It never stops a daemon under ~/.kelp*, a home someone lives in.
        func finishSnapshot() {
            let home = Paths.root.path
            guard getenv("KELP_HOME") != nil, !home.hasPrefix(NSHomeDirectory() + "/.kelp") else { exit(0) }
            Task {
                await app.quiet(DaemonShutdown())
                exit(0)
            }
        }

        /// KELP_SNAPSHOT_LIMITS: stand-in plan readings for three of the installed agents (Claude and Grok first, if
        /// they are), landed again whenever the daemon's own take their place.
        func standInLimits() {
            func standIn(_ installed: [String]) -> UsageGet.Result {
                let now = Date().timeIntervalSince1970
                let order = [Session.claudeAgent, "grok"] + installed
                let ids = order.enumerated().filter { order.firstIndex(of: $1) == $0 }.map(\.element)
                    .filter { installed.contains($0) && $0 != Session.codexAgent }.prefix(3)
                let plans = zip(ids, [[34, 72], [18], [9]] as [[Double]]).map { id, shares in
                    (
                        id,
                        zip(shares.count > 1 ? ["session", "week"] : ["week"], shares).map {
                            UsageGet.Limit(kind: $0, percent: $1, resets: nil)
                        }
                    )
                }
                return UsageGet.Result(
                    claude: [], codex: [], plans: Dictionary(uniqueKeysWithValues: plans),
                    plansReadAt: Dictionary(uniqueKeysWithValues: ids.map { ($0, now) }))
            }
            track(owner: app) { [app] in
                Values(app.latest(LimitsEvent.self)?.usage.plans, app.catalog.installed.map(\.id))
            } changed: { [app] _ in
                let usage = standIn(app.catalog.installed.map(\.id))
                if app.latest(LimitsEvent.self)?.usage.plans != usage.plans { app.land(LimitsEvent(usage: usage)) }
            }
        }

        /// Enters what shows `text`: a label with those words, or else a mark whose tooltip starts with them (the
        /// changes dot's "+2 −1 not committed yet").
        static func hover(_ text: String, in root: NSView, window: NSWindow) {
            guard
                let label = root.allSubviews(of: NSTextField.self).first(where: { $0.stringValue == text })
                    ?? root.allSubviews(of: NSButton.self).first(where: { $0.toolTip?.hasPrefix(text) == true })
            else {
                print("HOVER no", text)
                return
            }
            // Every view round the label that tracks the pointer is entered, as AppKit enters each tracking area under
            // it (a sidebar row and its cell both follow it).
            let targets = sequence(first: label as NSView, next: \.superview).filter { !$0.trackingAreas.isEmpty }
            guard !targets.isEmpty else {
                print("HOVER nothing tracks", text)
                return
            }
            let at = label.convert(NSPoint(x: label.bounds.midX, y: label.bounds.midY), to: nil)
            for target in targets {
                guard
                    let event = NSEvent.enterExitEvent(
                        with: .mouseEntered, location: at, modifierFlags: [], timestamp: 0,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0,
                        userData: nil)
                else { continue }
                target.mouseEntered(with: event)
                print("HOVER", text, "→", type(of: target))
            }
        }

        /// Sends real key events through NSApp (reaching menus, key equivalents, and the terminal's keyDown/IME path).
        /// "echo hi\r" types text, "{cmd+t}" / "{cmd+\\}" press shortcuts, "{wait}" pauses a second (for async UI),
        /// and "{ok}" presses a sheet's default button.
        func typeKeys(_ spec: String) {
            let app = self.app
            let codes: [Character: UInt16] = [
                "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
                "w": 13,
                "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25,
                "7": 26, "8": 28, "0": 29, "o": 31,
                "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46, " ": 49, "\r": 36, "-": 27,
                "=": 24, "\\": 42, "/": 44, "?": 44,
                // ЙЦУКЕН letters on the same keys, to press ⌘Ц the way a Russian layout sends it
                "й": 12, "ц": 13, "у": 14, "к": 15, "е": 17, "н": 16, "г": 32, "ш": 34, "щ": 31, "з": 35, "ф": 0,
                "ы": 1, "в": 2, "а": 3,
                "п": 5, "р": 4, "о": 38, "л": 40, "д": 37, "я": 6, "ч": 7, "с": 8, "м": 9, "и": 11, "т": 45, "ь": 46
            ]
            var events: [(String, NSEvent.ModifierFlags)] = []
            var rest = Substring(spec.replacingOccurrences(of: "\\r", with: "\r"))
            while let char = rest.first {
                if char == "{", let end = rest.firstIndex(of: "}") {
                    let combo = rest[rest.index(after: rest.startIndex)..<end].split(separator: "+")
                    var mods: NSEvent.ModifierFlags = []
                    for m in combo.dropLast() {
                        mods.insert(
                            ["cmd": .command, "shift": .shift, "opt": .option, "ctrl": .control][String(m)] ?? [])
                    }
                    var key = String(combo.last ?? "")
                    key =
                        [
                            "up": "\u{F700}", "down": "\u{F701}", "left": "\u{F702}", "right": "\u{F703}", "tab": "\t",
                            "esc": "\u{1B}",
                            "delete": "\u{7F}", "space": " ", "return": "\r"
                        ][key] ?? Self.functionKeys[key]?.char ?? key
                    events.append((mods.contains(.shift) ? key.uppercased() : key, mods))
                    rest = rest[rest.index(after: end)...]
                } else {
                    events.append((String(char), []))
                    rest = rest.dropFirst()
                }
            }
            main.window?.makeKeyAndOrderFront(nil)
            app.workbench.editor?.focusSelected()
            var at = 0.3
            for (ch, mods) in events {
                if ch == "wait", mods.isEmpty {
                    at += 1
                    continue
                }
                at += 0.05
                if ch == "ok", mods.isEmpty {   // a window in the background doesn't pass ↩ to the sheet's button
                    DispatchQueue.main.asyncAfter(deadline: .now() + at) { [self] in
                        let sheet = main.window?.attachedSheet,
                            buttons = sheet?.contentView?.allSubviews(of: NSButton.self) ?? []
                        let chosen = buttons.first {
                            $0.keyEquivalent == "\r" || ($0.cell === sheet?.defaultButtonCell && $0.cell != nil)
                        }
                        chosen?.performClick(nil)
                    }
                    continue
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + at) { [self] in
                    let named: [String: UInt16] = [
                        "\u{F700}": 126, "\u{F701}": 125, "\u{F702}": 123, "\u{F703}": 124, "\t": 48, "\u{1B}": 53,
                        "\u{7F}": 51
                    ]
                    let function = Self.functionKeys.values.first { $0.char == ch }?.code
                    let code = function ?? named[ch] ?? (ch.count == 1 ? codes[Character(ch.lowercased())] ?? 0 : 0)
                    defer {
                        if !mods.isEmpty {
                            DispatchQueue.main.async {
                                let shown = app.worktree(app.workbench.workspaceId)?.displayName ?? "-"
                                print(
                                    "KEY", mods.rawValue, ch.unicodeScalars.map { String($0.value, radix: 16) }, "→",
                                    shown)
                            }
                        }
                    }
                    // In the background (launched from a shell) there's no key window, so menu items that go to the
                    // responder chain (Find…, Copy) are disabled. Send their action along the window's chain instead.
                    if !NSApp.isActive, mods.contains(.command), let item = Self.menuItem(ch, mods), item.target == nil,
                        let action = item.action,
                        main.window?.firstResponder?.tryToPerform(action, with: item) == true
                    {
                        return
                    }
                    // Set the flags a real keyboard's events have.
                    let flags =
                        (123...126).contains(code)
                        ? mods.union([.numericPad, .function]) : function != nil ? mods.union(.function) : mods
                    for type in [NSEvent.EventType.keyDown, .keyUp] {
                        guard
                            let event = NSEvent.keyEvent(
                                with: type, location: .zero, modifierFlags: flags,
                                timestamp: ProcessInfo.processInfo.systemUptime,
                                windowNumber: (NSApp.keyWindow ?? main.window)?.windowNumber ?? 0, context: nil,
                                characters: ch, charactersIgnoringModifiers: ch,
                                isARepeat: false, keyCode: code)
                        else { continue }
                        // Without a key window AppKit offers a shortcut only to the menu, but a user's shortcut goes to
                        // the window's views first.
                        if type == .keyDown, !mods.isEmpty, NSApp.keyWindow == nil,
                            main.window?.performKeyEquivalent(with: event) == true
                        {
                            continue
                        }
                        // Through the event queue, as a real key comes, so the key is `NSApp.currentEvent` while it's
                        // handled (⌘D tells its key from its menu item by it), and taken at once, as before (else the
                        // run loop takes it).
                        NSApp.postEvent(event, atStart: true)
                        if let queued = NSApp.nextEvent(
                            matching: [.keyDown, .keyUp], until: .distantPast, inMode: .default, dequeue: true)
                        {
                            NSApp.sendEvent(queued)
                        }
                    }
                }
            }
        }
    }

#endif
