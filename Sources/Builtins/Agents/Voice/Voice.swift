import Core
import DesignKit
import Foundation
import KelpKit
import SpeechKit
import os

/// Talking with agents. What is said into the microphone is written in a chat's field as it comes, and in a call
/// (`Call`) agent and user speak with each other. It is heard, and spoken, on this Mac. One chat at a time has the
/// microphone.
@MainActor
@Observable
final class Voice {
    static func of(_ app: AppModel) -> Voice { app.part { Voice(app) } }

    enum Ear: Equatable { case starting, downloading(Double), listening }
    /// What the microphone does for a chat's field, and for which chat's. nil while it is off.
    private(set) var ear: Ear? { didSet { noteOurs() } }
    private(set) var hearing: String?
    /// The language it listens in.
    private(set) var language: String?
    private(set) var call: Call? { didSet { noteOurs() } }
    /// The chat of the call isn't on screen.
    private(set) var isAway = false

    @ObservationIgnored private let app: AppModel
    /// The chat of `hearing`, which goes with its tab.
    @ObservationIgnored private weak var heard: ChatModel?
    @ObservationIgnored private var listening: Listening?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private lazy var pill = CallPillPlace(self)

    /// How long nobody speaks before the microphone goes off.
    @ObservationIgnored var silence = Duration.seconds(30)
    /// The Mac's microphone, and who speaks for an agent in a call. Tests have stand-ins.
    @ObservationIgnored var open: @MainActor (_ language: String, _ names: String, _ speaks: Bool) -> Listening = {
        Listening.on($0, names: $1, speaks: $2)
    }
    @ObservationIgnored lazy var speaker: Call.Speaker = Call.speaker(app)

    init(_ app: AppModel) { self.app = app }

    private func noteOurs() { CallWatch.isOurs = ear != nil || call != nil }
    func hears(_ model: ChatModel) -> Bool { hearing == model.id }
    func calls(_ model: ChatModel) -> Bool { call?.model.id == model.id }

    // MARK: Dictating

    /// Turns the microphone on for a chat's field, or off: what was said stays there.
    func toggle(_ model: ChatModel) {
        guard hears(model) else { return listen(to: model) }
        if ear == .listening { listening?.finish() } else { stop() }
    }

    func listen(to model: ChatModel) {
        guard model.field?.isOnScreen == true else { return }
        stop()
        call?.end()
        let code = VoiceLanguage.code, listening = open(code, model.namesToHear, false)
        (heard, hearing, ear, language, self.listening) = (model, model.id, .starting, code, listening)
        task = Task { [weak self] in
            do {
                for try await one in listening.words { self?.take(one) }
                if !Task.isCancelled { self?.stop() }
            } catch {
                guard !Task.isCancelled else { return }
                self?.stop()
                Self.tell(error)
            }
        }
    }

    private func take(_ one: Listening.Word) {
        switch one {
        case .downloading(let part): ear = .downloading(part)
        case .ready:
            ear = .listening
            wait()
        case .said(let text, let isFinal):
            heard?.field?.prompt?.hear(text, isFinal: isFinal)
            wait()
        case .pause, .heard, .spoke: break
        }
    }
    private func wait() {
        waiting?.cancel()
        waiting = Task { [weak self, weak heard, silence] in
            if await heard?.passed(silence) == true { self?.listening?.finish() }
        }
    }

    /// Turns the microphone off at once.
    private func stop() {
        waiting?.cancel()
        task?.cancel()
        (heard, hearing, ear, language, listening, task, waiting) = (nil, nil, nil, nil, nil, nil, nil)
    }

    /// The field's text changed, and not by what was heard: it was typed in, or its message went.
    func typed(_ model: ChatModel) { if hears(model) { stop() } }

    /// A chat's view left the window: nobody would see that the microphone is on. A call goes on, and its pill shows
    /// over what came instead.
    func left(_ model: ChatModel) {
        if heard === model { stop() }
        if calls(model) { isAway = true }
    }
    func came(_ model: ChatModel) { if calls(model) { isAway = false } }
    /// The chat is shown as its terminal, or its tab was made anew.
    func moves(_ id: String, to model: ChatModel?) {
        if hearing == id, heard !== model { stop() }
        if let call, call.model.id == id { isAway = model == nil }
    }

    /// ⎋: turns the microphone off, or has the call be silent. False when ⎋ has something else to do as well.
    func quiets(_ model: ChatModel) -> Bool {
        if hears(model) {
            toggle(model)
            return true
        }
        guard calls(model), let call, call.isSpeaking else { return false }
        call.hush()
        return true
    }

    // MARK: Calling

    /// Calls the chat's agent, or hangs up.
    func toggleCall(_ model: ChatModel) {
        if calls(model) { return call?.end() ?? () }
        guard model.session != nil, model.beginning == nil else { return }
        stop()
        call?.end()
        let code = VoiceLanguage.code
        guard SpeechModel.voice(code) != nil else { return Self.tell(VoiceTrouble.noVoice(code)) }
        let call = Call(model, open(code, model.namesToHear, true), in: code, speaker: speaker) {
            [weak self] ended, error in
            if self?.call === ended { self?.call = nil }
            if let error { Self.tell(error) }
        }
        (self.call, isAway) = (call, model.field?.isOnScreen != true)
        _ = pill
        call.start()
    }

    private static func tell(_ error: any Error) {
        guard let trouble = error as? VoiceTrouble else {
            Logger.kelp("voice").error("listening: \(error)")
            let why = AppModel.message(error)
            return Banner.show(String(localized: "Kelp couldn’t listen.") + "\n" + why, style: .error)
        }
        guard trouble == .denied,
            let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        else { return Banner.show(trouble.words, style: .error) }
        Banner.show(
            trouble.words, style: .error,
            action: (String(localized: "Open System Settings"), { PreviewLinks.openOutside(settings) }))
    }
}

extension ChatModel {
    var voice: Voice { Voice.of(app) }

    /// What the chat is about, so that its names are understood: the project, its branch, and the last messages, where
    /// the words are that come up again.
    var namesToHear: String {
        let said = turns.suffix(4).map { String($0.text.prefix(1500)) }
        return ([app.projectName(session?.worktreeId) ?? "", session?.title ?? ""] + said).joined(separator: " ")
    }
}
