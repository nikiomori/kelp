import DesignKit
import KelpKit
import SwiftUI

/// Beside Send: the microphone, which writes in the field, and the call.
struct VoiceButtons: View {
    let model: ChatModel, voice: Voice

    var body: some View {
        HStack(spacing: Metrics.iconGap) {
            if !voice.calls(model) { microphone }
            if model.beginning == nil {
                let calls = voice.calls(model)
                Button {
                    voice.toggleCall(model)
                } label: {
                    Image(systemName: "waveform")
                }
                .buttonStyle(
                    IconButtonStyle(
                        calls ? String(localized: "End Call") : String(localized: "Talk to the Agent"), isOn: calls)
                )
                .contextMenu { languages }
            }
        }
        .control(of: model)
    }

    private var microphone: some View {
        let hears = voice.hears(model)
        return Button {
            voice.toggle(model)
        } label: {
            if hears {
                Image(systemName: "mic.fill").foregroundStyle(Color(nsColor: .systemRed))
            } else {
                Image(systemName: "mic")
            }
        }
        .buttonStyle(
            IconButtonStyle(hears ? String(localized: "Stop Listening") : String(localized: "Dictate"), isOn: hears)
        )
        .contextMenu { languages }
    }

    @ViewBuilder private var languages: some View {
        let all = VoiceLanguage.all
        if all.count > 1 {
            Picker(String(localized: "Speak In"), selection: language) {
                Text("Keyboard’s Language").tag(String?.none)
                ForEach(all, id: \.identifier) { one in
                    Text(verbatim: ChatTranslation.name(one.language).localizedCapitalized)
                        .tag(Optional(one.identifier))
                }
            }
            .pickerStyle(.inline)
        }
    }
    private var language: Binding<String?> {
        Binding {
            VoiceLanguage.chosen
        } set: {
            VoiceLanguage.chosen = $0
        }
    }
}

extension Voice {
    /// What the empty field says while the microphone is on for its chat.
    func fieldSays(_ model: ChatModel) -> String? {
        guard hears(model), let name = language.map({ ChatTranslation.name(.init(identifier: $0)) }) else { return nil }
        return switch ear {
        case .listening: String(localized: "Listening in \(name)…")
        case .downloading(let part): String(localized: "Downloading \(name) for dictation, \(Int(part * 100))%")
        case .starting, nil: nil
        }
    }
}
