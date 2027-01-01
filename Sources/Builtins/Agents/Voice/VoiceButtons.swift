import DesignKit
import KelpKit
import SwiftUI

/// Beside Send: the microphone, and once the chat is talked in, whether its replies are read aloud, which is in the
/// microphone's menu too.
struct VoiceButtons: View {
    let model: ChatModel, voice: Voice

    var body: some View {
        HStack(spacing: Metrics.iconGap) {
            let reads = voice.reads(model)
            if model.beginning == nil, reads || voice.hears(model) || !voice.canListen {
                Button {
                    voice.read(model, !reads)
                } label: {
                    Image(systemName: reads ? "speaker.wave.2.fill" : "speaker.wave.2")
                }
                .buttonStyle(IconButtonStyle(String(localized: "Read Replies Aloud"), isOn: reads))
            }
            if voice.canListen { microphone }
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
        .contextMenu {
            if model.beginning == nil {
                Toggle(
                    String(localized: "Read Replies Aloud"),
                    isOn: Binding {
                        voice.reads(model)
                    } set: {
                        voice.read(model, $0)
                    })
            }
            let all = VoiceLanguage.all
            if all.count > 1 {
                Picker(String(localized: "Dictate In"), selection: language) {
                    Text("Keyboard’s Language").tag(String?.none)
                    ForEach(all, id: \.identifier) { one in
                        Text(verbatim: ChatTranslation.name(one.language).localizedCapitalized)
                            .tag(Optional(one.identifier))
                    }
                }
                .pickerStyle(.inline)
            }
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
        guard hears(model), let name = language.map(ChatTranslation.name) else { return nil }
        return switch ear {
        case .listening: String(localized: "Listening in \(name)…")
        case .downloading: String(localized: "Downloading \(name) for dictation…")
        case .starting, nil: nil
        }
    }
}
