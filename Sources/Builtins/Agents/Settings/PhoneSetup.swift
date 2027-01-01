import Core
import CorePhone
import DesignKit
import SwiftUI

/// Settings › Phone's way to a phone over Tailscale, as steps in order. The step to do now carries the button, and what
/// went wrong is said on its own step.
struct PhoneSetup: Equatable {
    enum Mark: Equatable { case done, now, later, checking, failed }
    enum Action: Equatable { case download, openTailscale, approve(String), check, pair }
    struct Step: Equatable {
        var mark: Mark, title: String
        var note: String?, help: String?, action: Action?
    }
    var steps: [Step]

    /// Whether setup is over: Tailscale serves the page and a phone is paired. The steps then fold into one line.
    static func isOver(_ state: PhoneState) -> Bool { state.tailscale?.serving == true && !state.phones.isEmpty }

    /// The steps as `state` has them. `checking` says that the user came back from doing one, and Tailscale is being
    /// asked about it.
    init(_ state: PhoneState, checking: Bool = false) {
        guard let found = state.tailscale else {   // not asked yet, or Kelp's own server didn't start
            steps = [
                state.error.map(Self.failed)
                    ?? Step(mark: .checking, title: String(localized: "Checking with Tailscale…"))
            ]
            return
        }
        /// The first step not done, which the others wait for.
        func current(_ step: Step) -> Step {
            if checking {
                return Step(mark: .checking, title: step.title, note: String(localized: "Checking with Tailscale…"))
            }
            return found.hold == .noAnswer ? Self.failed(String(localized: "Tailscale didn’t answer")) : step
        }
        let mac = [
            found.installed ? Self.done(String(localized: "Tailscale is installed")) : current(Self.install),
            found.signedIn
                ? Self.done(String(localized: "Signed in to Tailscale"))
                : found.installed ? current(Self.signIn) : Self.later(Self.signIn),
            found.serving
                ? Self.done(String(localized: "HTTPS is on in Tailscale"))
                : found.signedIn ? current(Self.serve(found, error: state.error)) : Self.later(Self.https(nil))
        ]
        // A phone can pair before Kelp sees it in the tailnet: one shared from another tailnet may not be listed.
        let phone =
            found.phone == true ? Self.done(Self.phone.title) : found.serving ? Self.phone : Self.later(Self.phone)
        steps = mac + [phone, found.serving ? Self.pair : Self.later(Self.pair)]
        if !found.serving { steps[4].note = String(localized: "The code to scan appears here.") }
    }

    private static func done(_ title: String) -> Step { Step(mark: .done, title: title) }
    /// A step whose turn hasn't come: grey, with nothing to press.
    private static func later(_ step: Step) -> Step {
        Step(mark: .later, title: step.title, note: step.note, help: step.help)
    }
    private static func failed(_ title: String) -> Step {
        Step(
            mark: .failed, title: title, note: String(localized: "Kelp keeps trying while this page is open."),
            action: .check)
    }

    private static func serve(_ found: TailscaleSteps, error: String?) -> Step {
        switch found.hold {
        case .portTaken:
            Step(
                mark: .failed, title: String(localized: "Port 8443 already serves another site"),
                note: String(localized: "Stop that site in Tailscale, then check again."), action: .check)
        case .httpsOff, .noAnswer: https(found.approve)
        case nil: error.map(failed) ?? https(found.approve)
        }
    }

    private static var install: Step {
        Step(
            mark: .now, title: String(localized: "Install Tailscale"),
            note: String(localized: "Free for personal use."),
            action: .download)
    }
    private static var signIn: Step {
        Step(
            mark: .now, title: String(localized: "Sign in to Tailscale"),
            note: String(localized: "Open its app and connect this Mac."), action: .openTailscale)
    }
    private static func https(_ approve: String?) -> Step {
        Step(
            mark: .now, title: String(localized: "Turn on HTTPS in Tailscale"),
            note: String(localized: "Once, in the browser, by an admin of your tailnet."),
            help: String(
                localized:
                    """
                    Phones open Kelp only over HTTPS. Turning it on puts this Mac’s name in the public records of \
                    certificates; the page itself stays inside your tailnet.
                    """),
            action: .approve(approve ?? TailscaleSteps.certificates))
    }
    private static var phone: Step {
        Step(
            mark: .now, title: String(localized: "Tailscale on your phone"),
            note: String(localized: "Install it there and sign in to the same tailnet."),
            help: String(
                localized: "The phone needs access to this Mac on port 8443 under your Tailscale access rules."))
    }
    private static var pair: Step {
        Step(
            mark: .now, title: String(localized: "Pair the phone"),
            note: String(localized: "The code works for one phone, for ten minutes."), action: .pair)
    }
}

/// One step's row.
struct PhoneStepRow: View {
    let step: PhoneSetup.Step
    /// False while the pairing code is open under the row, where the button would only make another.
    var offers = true
    let act: (PhoneSetup.Action) -> Void

    var body: some View {
        HStack(spacing: Metrics.gap) {
            mark.frame(width: TextSize.of(Metrics.iconSlot))
            VStack(alignment: .leading, spacing: Metrics.lineGap) {
                HStack(spacing: Metrics.gap) {
                    Text(step.title).foregroundStyle(step.mark == .done || step.mark == .later ? .secondary : .primary)
                    if let help = step.help { HelpMark(text: help) }
                }
                if let note = step.note {
                    Text(note).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: Metrics.gap)
            if offers, let action = step.action { button(action) }
        }
    }

    /// The shape says how far the step is; only a failure has a colour.
    @ViewBuilder private var mark: some View {
        switch step.mark {
        case .done: symbol("checkmark.circle.fill", String(localized: "Done")).foregroundStyle(.secondary)
        case .now: symbol("circle", String(localized: "To do now")).foregroundStyle(.primary)
        case .later: symbol("circle", String(localized: "Later")).foregroundStyle(.tertiary)
        case .checking: SpinnerView(mini: true)
        case .failed:
            symbol("exclamationmark.circle.fill", String(localized: "Failed")).foregroundStyle(Color.textRed)
        }
    }
    private func symbol(_ name: String, _ says: String) -> some View {
        Image(systemName: name).font(.symbol()).accessibilityLabel(says)
    }

    @ViewBuilder private func button(_ action: PhoneSetup.Action) -> some View {
        let press = Button(Self.title(action)) { act(action) }.fixedSize()
        if action == .check { press } else { press.buttonStyle(.borderedProminent) }
    }
    static func title(_ action: PhoneSetup.Action) -> String {
        switch action {
        case .download: String(localized: "Download…")
        case .openTailscale: String(localized: "Open Tailscale")
        case .approve: String(localized: "Turn On HTTPS…")
        case .check: String(localized: "Check Again")
        case .pair: String(localized: "Show Pairing Code")
        }
    }
}

/// The ways a phone reaches this Mac, in a menu that says under each what it needs.
struct PhoneWayPicker: View {
    @Binding var way: String
    static var ways: [(id: String, name: String, needs: String)] {
        [
            (
                "tailscale", "Tailscale",
                String(localized: "Private to your devices. Needs the Tailscale app on both.")
            ),
            (
                "relay", String(localized: "Kelp’s Relay"),
                String(localized: "Nothing to install. Sealed calls pass through Kelp’s server.")
            ),
            (
                "address", String(localized: "Your Own Address"),
                String(localized: "For a tunnel or proxy you already run.")
            )
        ]
    }

    var body: some View {
        if #available(macOS 15, *) {
            Picker(selection: $way) {
                // A button's second text is its menu item's second line; the picker takes the choice by its tag.
                ForEach(Self.ways, id: \.id) { way in
                    Button {
                    } label: {
                        Text(way.name)
                        Text(way.needs)
                    }.tag(way.id)
                }
            } label: {
                title
            } currentValueLabel: {
                Text(Self.ways.first { $0.id == way }?.name ?? "")
            }
        } else {
            Picker(selection: $way) {
                ForEach(Self.ways, id: \.id) { Text($0.name).tag($0.id) }
            } label: {
                title
            }
        }
    }
    private var title: Text { Text("How the phone reaches this Mac") }
}
