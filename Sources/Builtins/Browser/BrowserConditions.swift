// What a page is tested under (`PageConditions`), put on its tab's own web view: no other tab, project or browser of
// the user's is touched.
import AppKit
import Core
import DesignKit
import KelpKit
import WebKit

extension PageConditions {
    /// The sizes the card offers, by name.
    static let sizes: [(name: String, size: Size)] = [
        (String(localized: "Phone 390×844"), Size(390, 844)),
        (String(localized: "Tablet 820×1180"), Size(820, 1180)),
        (String(localized: "Laptop 1280×800"), Size(1280, 800))
    ]
    static func name(_ size: Size) -> String {
        sizes.first { $0.size == size }?.name ?? "\(size.width)×\(size.height)"
    }
    static func name(slower: Int) -> String { String(localized: "\(slower)× slower") }

    static func changed(_ flags: Int) -> String { String(localized: "\(flags) changed", comment: "engine flags") }

    /// What the line under the bar says of the page.
    var words: [String] {
        [
            size.map(Self.name), slower > 1 ? Self.name(slower: slower) : nil,
            offline
                ? String(localized: "offline", comment: "a web page without network, in a list of conditions") : nil,
            graphics ? nil : String(localized: "no graphics acceleration"),
            appearance.map {
                $0 == .dark
                    ? String(localized: "dark", comment: "a web page's appearance, in a list of conditions")
                    : String(localized: "light", comment: "a web page's appearance, in a list of conditions")
            },
            flags.isEmpty ? nil : String(localized: "\(flags.count) flags changed")
        ].compactMap { $0 }
    }

    /// The engine's switches these conditions set. One the user set by name wins over graphics acceleration's.
    @MainActor var switches: [String: Bool] {
        (graphics ? [:] : Dictionary(uniqueKeysWithValues: WebFlags.graphics.map { ($0, false) }))
            .merging(flags) { $1 }
    }
}

extension BrowserTab {
    var canSlowDown: Bool { web.responds(to: Selector((Self.processKey))) }
    var viewport: CGSize? { conditions.size.map { CGSize(width: $0.width, height: $0.height) } }

    /// Puts the page under `next`. Returns whether it opens again, as the engine reads its switches with a document.
    @discardableResult
    func test(under next: PageConditions) -> Bool {
        let old = conditions
        guard next != old else { return false }
        conditions = next
        if next.size != old.size { placeWeb() }
        if next.slower != old.slower { slowDown() }
        if next.appearance != old.appearance {
            web.appearance = next.appearance.flatMap { NSAppearance(named: $0 == .dark ? .darkAqua : .aqua) }
            wearLook()
        }
        if next.offline != old.offline {
            Task {
                await connect()
                if !conditions.offline, failed != nil { reloadPage() }   // it may have failed for want of a network
            }
        }
        let reopens = next.switches != old.switches
        if reopens {
            for key in Set(next.switches.keys).union(old.switches.keys) {
                WebFlags.set(key, next.switches[key], on: web.configuration.preferences)
            }
            if page.url != nil { reloadPage() }
        }
        showConditions()
        return reopens && page.url != nil
    }

    /// Lays out the page at the size in `conditions`, at the top of the pane and centred across, or filling the pane.
    func placeWeb() {
        if let park { return park.resize(viewport ?? Self.laptop) }
        NSLayoutConstraint.deactivate(webFill + webFixed)
        webFixed.removeSubrange(3...)
        if let viewport {
            webFixed += [
                web.widthAnchor.constraint(equalToConstant: viewport.width),
                web.heightAnchor.constraint(equalToConstant: viewport.height)
            ]
            NSLayoutConstraint.activate(webFixed)
        } else {
            NSLayoutConstraint.activate(webFill)
        }
        if let trouble = meter.cover.says { show(trouble) }
        words.lay()
    }

    /// The line under the bar while something is changed. An agent's page says it in the agent's own line.
    func showConditions() {
        if drive == nil { changed.show(conditions.words) } else { showAgentBar() }
    }

    /// Slows the page's process down while the page is on screen or an agent drives it. A hidden page stands still by
    /// itself.
    /// Limit: a window the page opened shares its process, so it is slowed too.
    func slowDown() {
        let process = conditions.slower > 1 && (onScreen || drive != nil) ? webProcess : nil
        guard brake?.pid != process || brake?.slower != conditions.slower else { return }
        brake = process.map { ProcessBrake($0, slower: conditions.slower) }
    }

    /// Cuts the page off the network, or lets it back, as `conditions` say. The page hears it as it would from the
    /// system.
    /// Limit: a connection already open (a WebSocket) stays open until the page closes it.
    func connect() async {
        guard let rules = await Self.offlineRules() else {
            conditions.offline = false   // never said of a page that still has its network
            return showConditions()
        }
        let content = web.configuration.userContentController, off = conditions.offline
        if off { content.add(rules) } else { content.remove(rules) }
        web.evaluateJavaScript(Self.onlineJS(!off), in: nil, in: .page)
    }

    /// WebKit's rules that stop every load, the Mac's own servers' too. A local file still opens.
    private static func offlineRules() async -> WKContentRuleList? {
        let rules = ["^http", "^ws"].map { #"{"trigger":{"url-filter":"\#($0)"},"action":{"type":"block"}}"# }
        do {
            return try await WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: "kelp.offline", encodedContentRuleList: "[" + rules.joined(separator: ",") + "]")
        } catch {
            Banner.show(error.localizedDescription)
            return nil
        }
    }

    private static func onlineJS(_ on: Bool) -> String {
        """
        if (navigator.onLine !== \(on)) {
          \(on) ? delete navigator.onLine
            : Object.defineProperty(navigator, 'onLine', {get: () => false, configurable: true});
          dispatchEvent(new Event('\(on ? "online" : "offline")'));
        }
        """
    }

    /// Handles `kelp browser set`. Nothing is set when one of the words is wrong.
    func set(_ args: JSONValue) async throws -> JSONValue {
        var next = args["reset"]?.bool == true ? PageConditions() : conditions, sound: Bool?
        guard case .object(let values)? = args["set"] else { throw RPCError.invalidParams("set needs a condition") }
        do {
            for (name, value) in values.compactMapValues(\.string) {
                if name.hasPrefix("flag.") {
                    try setFlag(String(name.dropFirst("flag.".count)), value, in: &next)
                } else if name == "sound" {
                    guard ["on", "off"].contains(value) else { throw BrowserWords.Wrong("sound takes on, off") }
                    sound = value == "on"
                } else {
                    try next.set(name, value)
                }
            }
        } catch let wrong as BrowserWords.Wrong { throw RPCError.invalidParams(wrong.message) }
        if next.flags != conditions.flags, !agent || requiresHostNetwork {
            // Some of them switch protection off.
            throw RPCError.refused("Only the user changes the engine's flags on this page.")
        }
        if let sound { heard.muteChoice = !sound }
        let resized = next.size != conditions.size, reopened = test(under: next)
        await connect()
        let answer = try await settled([
            "conditions": .string(conditions.said ?? "as it comes, nothing changed"), "reopened": .bool(reopened)
        ])
        if resized { _ = try await laidOut() }   // asked of the new document, once it is there
        return answer
    }

    private func setFlag(_ name: String, _ value: String, in next: inout PageConditions) throws {
        guard ["on", "off", "default"].contains(value) else {
            throw BrowserWords.Wrong("flag.\(name) takes on, off, default")
        }
        let flag = try WebFlags.find(name)
        next.flags[flag.id] = value == "default" || (value == "on") == flag.usual ? nil : value == "on"
    }
}
