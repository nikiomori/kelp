import Core
import DesignKit
import KelpKit
import SwiftUI
import WorkbenchKit

typealias ChatCommand = RunningEvent.Command

extension ChatModel {
    /// Ends a command, with all it started.
    func stop(_ command: ChatCommand) async {
        guard await app.call(SessionRunningStop(id: id, pid: command.pid)) != nil else { return }
        app.watchAgain(.running, id)
    }
}

/// Keeps up with what the agent left running, while the page shows and it says there is something (`ChatNow`).
struct ChatFollowsRunning: ViewModifier {
    let model: ChatModel
    @State private var follows = false

    func body(content: Content) -> some View {
        let runs = model.session?.background?.isEmpty == false
        content.onChange(of: runs) { follow($1) }
            .onAppear { follow(runs) }
            // What was known stays, so the line is there at once when the page shows again.
            .onDisappear { follow(false, forgetting: false) }
    }

    private func follow(_ runs: Bool, forgetting: Bool = true) {
        guard runs != follows else { return }
        follows = runs
        if runs {
            model.app.watch(.running, model.id)
        } else {
            model.app.unwatch(.running, model.id, forgetting: forgetting)
        }
    }
}

extension ChatCommand {
    /// The page it serves, or else a server that is no page.
    var page: ServedPage? { ServedPages.list(printed: [], ports: ports).first }
}

/// A command that keeps running, on one line: its name, its address, for how long, and Stop. A click elsewhere on it
/// does `click`.
struct ChatCommandLine<End: View>: View {
    let command: ChatCommand, model: ChatModel, isOpen: Bool, click: () -> Void
    @ViewBuilder let end: End

    var body: some View {
        HStack(spacing: Metrics.gapWide) {
            Group {
                Image(systemName: "terminal").font(.symbol(Metrics.iconSmall)).accessibilityHidden(true)
                Text(verbatim: command.command).fontWeight(.medium).lineLimit(1).truncationMode(.tail)
            }
            .layoutPriority(1)   // a name is cut only where there is no room at all
            .allowsHitTesting(false).accessibilityHidden(true)   // the button behind says it
            if let page = command.page {
                if page.isWeb, let url = URL(string: page.url) {
                    Button(page.address) { model.open(url) }
                        .buttonStyle(PointerButtonStyle(flush: true)).foregroundStyle(Color.accentColor).fixedSize()
                } else {
                    Text(verbatim: page.address).foregroundStyle(.secondary).fixedSize().allowsHitTesting(false)
                }
            }
            Spacer(minLength: 0)
            TimelineView(.periodic(from: command.since, by: 1)) {
                Text(verbatim: ChatGoalTime.words($0.date.timeIntervalSince(command.since))).monospacedDigit()
            }
            .foregroundStyle(.secondary).fixedSize().allowsHitTesting(false)
            Button {
                Task { await model.stop(command) }
            } label: {
                Image(systemName: "stop.fill")
            }
            .buttonStyle(IconButtonStyle(String(localized: "Stop \(command.command)"), size: .row))
            end.allowsHitTesting(false)
        }
        .background {
            Button(action: click) { Color.clear.contentShape(Rectangle()) }.buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: command.command))
                .accessibilityValue(isOpen ? String(localized: "Expanded") : String(localized: "Collapsed"))
        }
    }
}

/// The commands in the unfolded line. A click on one shows the last lines it printed; those of the only one show.
struct ChatCommands: View {
    let model: ChatModel
    @State private var toggled: Set<Int32> = []

    var body: some View {
        let isOne = model.leftRunning.count == 1
        ForEach(model.leftRunning) { command in
            let open = toggled.contains(command.pid) != isOne
            VStack(alignment: .leading, spacing: Metrics.lineGap) {
                ChatCommandLine(command: command, model: model, isOpen: open) {
                    toggled.formSymmetricDifference([command.pid])
                } end: {
                }
                if open, let printed = command.printed {
                    Text(verbatim: printed).font(.chatMono(TextSize.caption))
                        .foregroundStyle(.secondary).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(Metrics.gapWide)
                        .background(
                            Color(nsColor: .fillRest),
                            in: RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous))
                }
            }
        }
    }
}
