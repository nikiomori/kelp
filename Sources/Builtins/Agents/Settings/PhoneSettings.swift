import AppKit
import Core
import CoreImage.CIFilterBuiltins
import CorePhone
import DesignKit
import KelpKit
import SwiftUI

/// The Settings › Phone page, which puts the agents in a phone's browser. It holds the switch, the code a phone scans
/// to pair (good for one phone, for ten minutes), how the phone reaches this Mac and whether that is ready, and the
/// paired phones. The page watches the `phone` topic while it shows.
struct PhoneSettings: View {
    private static let qrSide: CGFloat = 148   // the link's QR code
    let app: AppModel
    @State private var watched: Watched?
    /// The pairing code last shown, kept after it lapses so the page says it expired instead of dropping it.
    @State private var shown: PairingCode?
    /// Whether the user went to do a setup step elsewhere, and whether Tailscale is being asked what came of it.
    @State private var away = false
    @State private var checking = false
    /// What that asking found, until the daemon pushes it too: the step would show its old button again in between.
    @State private var checked: PhoneState?

    /// A pairing link and when it lapses.
    struct PairingCode: Equatable {
        var link: String, until: Date
    }

    /// Returns the code to show: the daemon's, or the last one shown once it lapsed. One gone before its time was used
    /// by the phone that paired, so it isn't kept.
    static func code(_ shown: PairingCode?, link: String?, until: Date?, now: Date = .now) -> PairingCode? {
        if let link { return PairingCode(link: link, until: until ?? .distantFuture) }
        return shown.flatMap { $0.until <= now ? $0 : nil }
    }

    /// What a paired phone's row says under its name: connected now or when it was last used, and its notifications.
    static func line(_ phone: PairedPhone) -> String {
        let seen =
            phone.connected == true
            ? String(localized: "Connected now")
            : phone.used.map { String(localized: "Last used \($0.formatted(.relative(presentation: .named)))") }
        let push = phone.push ? String(localized: "Notifications on") : String(localized: "Notifications off")
        return [seen, push].compactMap { $0 }.joined(separator: " · ")
    }

    private var pushed: PhoneState? { app.latest(PhoneEvent.self)?.state }
    private var state: PhoneState? { checked ?? pushed }

    /// How the phone reaches this Mac. It is what `phone.via` says, or else the relay when a relay is named (the way
    /// Kelp 0.14 stored it).
    private var via: String {
        let via = app.settings[SettingKeys.phoneVia]
        return via.isEmpty && !app.settings[SettingKeys.phoneRelay].isEmpty ? "relay" : via
    }
    private var isOn: Bool { !via.isEmpty }

    /// What the switch turns on and how it is kept private, behind the row's ⓘ.
    private static var what: String {
        String(
            localized:
                """
                See your agents, answer Allow or Deny and reply from a phone’s browser. What passes between the \
                phone and this Mac is sealed with a key only the two hold: nothing on the way can read it.
                """)
    }

    var body: some View {
        Section {
            Toggle(
                isOn: Binding(
                    get: { isOn },
                    set: { on in
                        app.settings.set(SettingKeys.phoneVia, on ? "tailscale" : "")
                        if !on { app.settings.set(SettingKeys.phoneRelay, "") }
                    })
            ) {
                // One line, as every row of Settings is: what it does and how it is kept private is behind the ⓘ.
                HStack(spacing: Metrics.gap) {
                    Text("Agents on your phone")
                    HelpMark(text: Self.what)
                }
            }
        }
        .task {
            // The watch ends with the page, because `Watched` stops watching when this view's state goes away.
            guard watched == nil else { return }
            let watching = Watched(.phone, in: app)
            watching.key = ""
            watched = watching
        }
        .onChange(of: pushed) { checked = nil }
        .onChange(of: state?.link, initial: true) {
            shown = Self.code(shown, link: state?.link, until: state?.linkUntil)
        }
        if !isOn, let error = state?.error { Text(error).foregroundStyle(Color.textRed) }
        if isOn {
            way
            if via == "tailscale", let state, !PhoneSetup.isOver(state) { setup(state) }
            Section {
                Toggle(
                    "Start agents from the phone",
                    isOn: Binding(
                        get: { app.settings[SettingKeys.phoneStartAgents] },
                        set: { app.settings.set(SettingKeys.phoneStartAgents, $0) }))
            } footer: {
                VStack(alignment: .leading, spacing: Metrics.gap) {
                    Text("Off: a phone reads, answers, writes to and stops the agents that run, and starts none.")
                    if app.settings[SettingKeys.overviewTalk] != "off" {
                        Text("Agents Overview still starts them when you ask it to. Settings › Agents turns it off.")
                    }
                    if app.extensions.all.panels.contains(where: { $0.role == .pages }) {
                        Text(
                            "A phone also reads your browser tabs and opens links here. Private tabs and locked spaces stay on this Mac."
                        )
                    }
                }
            }
        }
        if isOn, via != "tailscale", let state {
            TitledSection("Pair a Phone") {
                reached(state).font(.ui(TextSize.caption))
                pairing(state)
                if code(state) == nil {
                    Button("Show Pairing Code") { Task { await pair() } }.disabled(state.address == nil)
                }
            }
        }
        if isOn, let state, state.via != nil {
            TitledSection("Paired Phones") {
                if state.phones.isEmpty {
                    EmptyState(String(localized: "No Phone Paired Yet"), symbol: "iphone", lifted: false)
                }
                ForEach(state.phones) { phone in
                    HStack(spacing: Metrics.gap) {
                        Image(systemName: "iphone").font(.symbol()).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: Metrics.lineGap) {
                            Text(phone.name)
                            Text(Self.line(phone)).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: Metrics.gap)
                        Button("Remove…") {
                            Task {
                                let sure = await confirm(
                                    String(localized: "Remove “\(phone.name)”?"),
                                    detail: String(localized: "It can’t reach this Mac until it is paired again."),
                                    action: String(localized: "Remove"), destructive: true)
                                guard sure else { return }
                                if await app.call(PhoneUnpair(device: phone.id)) != nil { app.watchAgain(.phone) }
                            }
                        }
                    }
                }
            }
        }
    }

    private func pair() async { if await app.call(PhonePair()) != nil { app.watchAgain(.phone) } }

    private func code(_ state: PhoneState) -> PairingCode? {
        Self.code(shown, link: state.link, until: state.linkUntil)
    }

    /// The open pairing code, if there is one.
    @ViewBuilder private func pairing(_ state: PhoneState) -> some View {
        if let code = code(state) {
            TimelineView(.explicit([code.until])) { _ in self.code(code, lapsed: Date() >= code.until) }
        }
    }

    /// How the phone reaches this Mac: Tailscale, an address of the user's own, or Kelp's relay. Once Tailscale's setup
    /// is over, its line stands here with the way to pair another phone.
    @ViewBuilder private var way: some View {
        let port = UInt16(exactly: app.settings[SettingKeys.phonePort]) ?? 0
        Section {
            PhoneWayPicker(way: Binding(get: { via }, set: { app.settings.set(SettingKeys.phoneVia, $0) }))
            if via == "tailscale", let state, PhoneSetup.isOver(state) {
                HStack(spacing: Metrics.gap) {
                    reached(state)
                    Spacer(minLength: Metrics.gap)
                    if code(state) == nil { Button("Pair a Phone…") { Task { await pair() } } }
                }
                pairing(state)
            }
            if via == "address" {
                SettingField(
                    "Address",
                    text: Binding(
                        get: { app.settings[SettingKeys.phoneAddress] },
                        set: { app.settings.set(SettingKeys.phoneAddress, $0) }),
                    prompt: Text(verbatim: "https://mac.example.com"))
            }
        } footer: {
            switch via {
            case "tailscale": EmptyView()
            case "address" where port != 0:
                Text(
                    """
                    Kelp serves the phone’s page itself at http://127.0.0.1:\(String(port)). Point your tunnel or \
                    proxy there and give the HTTPS address the phone opens.
                    """)
            case "address": Text("Set phone.port to a whole number from 1 to 65535.")
            default:
                Text(
                    """
                    The page and the sealed calls go through Kelp’s server at phone.kelpide.com. It can’t read the \
                    calls, but the page your phone runs comes from it.
                    """)
            }
        }
    }

    /// Tailscale's setup, step by step. Coming back to Kelp asks Tailscale again.
    private func setup(_ state: PhoneState) -> some View {
        TitledSection("Set Up") {
            let steps = PhoneSetup(state, checking: checking).steps
            ForEach(steps.indices, id: \.self) { index in
                PhoneStepRow(step: steps[index], offers: steps[index].action != .pair || code(state) == nil, act: act)
            }
            pairing(state)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await check(showing: away) }
        }
    }

    private func act(_ action: PhoneSetup.Action) {
        switch action {
        case .download: open(TailscaleSteps.download)
        case .approve(let page): open(page)
        case .openTailscale:
            // The one from Tailscale's site, then the App Store's.
            let app = ["io.tailscale.ipn.macsys", "io.tailscale.ipn.macos"].lazy
                .compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
            guard let app else { return open(TailscaleSteps.download) }
            away = true
            NSWorkspace.shared.openApplication(at: app, configuration: .init()) { _, _ in }
        case .check: Task { await check(showing: true) }
        case .pair: Task { await pair() }
        }
    }

    private func open(_ page: String) {
        guard let url = URL(string: page) else { return }
        away = true
        PreviewLinks.openOutside(url)
    }

    /// Has Tailscale asked again now. `showing` puts the wait on the step, for a user who did something about it.
    private func check(showing: Bool) async {
        guard !checking else { return }
        away = false
        checking = showing
        // As long as the daemon may take: Tailscale's own answer comes within 15 s, and one that waits for HTTPS too.
        checked = await app.quiet(PhoneCheck(), timeout: 90)
        checking = false
        app.watchAgain(.phone)
    }

    private func reached(_ state: PhoneState) -> some View {
        let host = (state.address ?? state.relay).flatMap { URL(string: $0)?.host } ?? ""
        return HStack(spacing: Metrics.gap) {
            // Reached is a filled dot and not reached a ring, as an integration's is; red when it failed.
            StateDot(state.error != nil ? .broken : state.connected && state.address != nil ? .on : .off)
            if let error = state.error {
                Text(error).foregroundStyle(Color.textRed)
            } else if state.address == nil && !state.connected && via != "relay" {
                Text("Starting the phone server…").foregroundStyle(.secondary)
            } else if state.address == nil {
                Text("Give the address the phone opens.").foregroundStyle(.secondary)
            } else if state.connected {
                Text("Ready at \(host)")
            } else {
                Text("Connecting to \(host)…").foregroundStyle(.secondary)
            }
        }
    }

    /// The code and its link. A lapsed one fades and says so, with only New Code.
    private func code(_ code: PairingCode, lapsed: Bool) -> some View {
        HStack(alignment: .top, spacing: Metrics.inset) {
            if let image = Self.qr(code.link) {
                Image(nsImage: image).interpolation(.none).resizable().frame(width: Self.qrSide, height: Self.qrSide)
                    .padding(Metrics.gapWide).background(.white, in: RoundedRectangle(cornerRadius: Metrics.radiusMD))
                    .opacity(lapsed ? Metrics.unlit : 1).accessibilityLabel("Pairing code")
            }
            VStack(alignment: .leading, spacing: Metrics.gapWide) {
                if lapsed {
                    Text("This code has expired.")
                    Text("A phone can’t pair with it any more.").font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                    Button("New Code") { Task { await pair() } }.buttonStyle(.borderedProminent)
                } else {
                    Text("Scan it with the phone’s camera, or open the link there.")
                    if code.until != .distantFuture {
                        Text("For one phone, until \(code.until.formatted(date: .omitted, time: .shortened)).")
                            .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                    }
                    Text(code.link).font(.uiMono(TextSize.caption)).foregroundStyle(.secondary).lineLimit(2)
                        .truncationMode(.middle).textSelection(.enabled)
                    HStack(spacing: Metrics.gapWide) {
                        Button("Copy Link") { copyText(code.link) }
                        Button("New Code") { Task { await pair() } }
                    }
                }
            }
        }
    }

    /// Returns the link as a QR code at one point per module, so it is drawn larger without smoothing.
    static func qr(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let image = NSImage(size: output.extent.size)
        image.addRepresentation(NSCIImageRep(ciImage: output))
        return image
    }
}

extension PhoneSettings {
    /// The moment a phone pairs, a banner names it, with Remove, in case it wasn't the user's.
    static func paired(_ event: PhonePairedEvent, app: AppModel) {
        let phone = event.phone
        Banner.show(
            String(localized: "“\(phone.name)” paired with this Mac."),
            action: (
                String(localized: "Remove"),
                {
                    Task { if await app.call(PhoneUnpair(device: phone.id)) != nil { app.watchAgain(.phone) } }
                }
            ))
    }
}

extension PhoneEvent: Pushed {
    package var key: String { "" }
    package static var forgottenWith: WatchTopic? { .phone }
}

extension Builtins {
    /// Settings › Phone.
    static func phoneSection(_ app: AppModel) -> SettingsSection {
        SettingsSection(
            id: "phone", title: "Phone", icon: "iphone", specs: [], custom: { AnyView(PhoneSettings(app: app)) },
            keywords: ["Phone", "iPhone", "Android", "Pair", "QR", "Remote", "Notifications"], order: 52)
    }
}
