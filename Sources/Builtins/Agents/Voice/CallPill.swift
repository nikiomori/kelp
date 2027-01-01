import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// A call, in one line: whose agent it is, what goes on, how loud it is, and what ends it. It stands over the chat's
/// field, and where the chat isn't on screen, over what came instead.
struct CallPill: View {
    let call: Call
    /// Brings the chat back, where the pill isn't in it.
    var opens: (() -> Void)?

    var body: some View {
        HStack(spacing: Metrics.gapWide) {
            if let opens {
                Button(action: opens) { words }.buttonStyle(PointerButtonStyle(flush: true))
                    .help(String(localized: "Show the Chat"))
            } else {
                words
            }
            CallWave(loudness: call.loudness, isKelp: call.isSpeaking)
            HStack(spacing: Metrics.iconGap) {
                Button {
                    call.mute()
                } label: {
                    Image(systemName: call.isMuted ? "mic.slash.fill" : "mic.fill")
                }
                .buttonStyle(
                    IconButtonStyle(
                        call.isMuted ? String(localized: "Turn the Microphone On") : String(localized: "Mute"),
                        isOn: call.isMuted)
                )
                .disabled(call.opens != nil)
                Button {
                    call.hush()
                } label: {
                    Image(systemName: "stop.fill")
                }
                .buttonStyle(IconButtonStyle(String(localized: "Stop Speaking"))).disabled(!call.isSpeaking)
                Button {
                    call.end()
                } label: {
                    Image(systemName: "phone.down.fill").foregroundStyle(Color(nsColor: .systemRed))
                }
                .buttonStyle(IconButtonStyle(String(localized: "End Call")))
            }
        }
        .font(.chat(TextSize.row))
        .padding(.leading, Metrics.inset).padding(.trailing, Metrics.gap)
        .frame(height: ChatText.of(Metrics.rowCard))
        .accessibilityElement(children: .contain).accessibilityLabel(String(localized: "Call"))
    }

    private var words: some View {
        HStack(spacing: Metrics.gapWide) {
            if let icon = call.model.app.catalog.icon(call.model.session?.agent) {
                Image(nsImage: icon).resizable().frame(width: Metrics.tileRow, height: Metrics.tileRow)
                    .accessibilityHidden(true)
            }
            // The end of what is said is what just came.
            Text(verbatim: call.says).lineLimit(1).truncationMode(call.hearing.isEmpty ? .tail : .head)
                .foregroundStyle(call.hearing.isEmpty && call.speaking == nil ? .secondary : .primary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }
}

extension Call {
    /// What goes on, in words: those said while someone speaks.
    fileprivate var says: String {
        switch opens {
        case .downloading(let part)?:
            return String(localized: "Downloading the voice, \(Int(part * 100))%")
        case .starting?, .listening?: return String(localized: "Calling…")
        case nil: break
        }
        if !hearing.isEmpty { return hearing }
        if let speaking { return speaking }
        if isThinking { return String(localized: "Thinking…") }
        if isMuted { return String(localized: "The microphone is off") }
        return model.working ? model.doing ?? String(localized: "Working…") : String(localized: "Listening…")
    }
}

/// How loud it was in the last moments: in full ink while Kelp speaks.
private struct CallWave: View {
    let loudness: [Float], isKelp: Bool

    var body: some View {
        HStack(spacing: Metrics.lineGap) {
            ForEach(Array(loudness.enumerated()), id: \.offset) { _, level in
                Capsule().frame(
                    width: Metrics.lineGap,
                    height: Metrics.lineGap + CGFloat(level) * (Metrics.iconSlot - Metrics.lineGap))
            }
        }
        .frame(height: Metrics.iconSlot)
        .foregroundStyle(Color(nsColor: isKelp ? .labelColor : .secondaryLabelColor))
        .accessibilityHidden(true)
    }
}

/// The pill of a call whose chat isn't on screen: at the foot of the window the chat was in.
@MainActor
final class CallPillPlace {
    private weak var voice: Voice?
    private var card: NSView?
    private weak var window: NSWindow?

    init(_ voice: Voice) {
        self.voice = voice
        track(owner: self) { [weak voice] in
            voice.map { Values($0.isAway, $0.call.map(ObjectIdentifier.init)) }
        } changed: { [weak self] _ in
            self?.place()
        }
    }

    private func place() {
        card?.removeFromSuperview()
        card = nil
        if let shown = voice?.call?.model.field?.chat?.window { window = shown }
        guard let voice, let call = voice.call, voice.isAway,
            let content = (window?.isVisible == true ? window : NSApp.mainWindow)?.contentView
        else { return }
        card = Self.put(call, in: content)
    }

    static func put(_ call: Call, in content: NSView) -> NSView {
        let pill = NSHostingView(
            rootView: CallPill(call: call) { [app = call.model.app, id = call.model.id] in
                app.workbench.focus(session: id)
            }
            .frame(width: Metrics.pageNarrow))
        let card = FloatingCard(pill, radius: Metrics.radiusXL)
        card.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(card)
        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            card.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -Metrics.sheetInset)
        ])
        return card
    }
}
