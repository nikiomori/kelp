import Core
import DesignKit
import Foundation
import KelpKit
import os

/// Talking with agents. What is said into the microphone is written in a chat's field as it comes, and a chat can have
/// its agent's replies read aloud. Then it is a conversation: a pause sends what was said, and once the reply was read
/// the microphone is on again. All of it happens on this Mac. One chat has the microphone at a time, and one the voice.
/// Limit: the microphone is off while a reply is read, or it would hear that. Its button, or ⎋, ends the reading.
@MainActor
@Observable
final class Voice {
    static func of(_ app: AppModel) -> Voice { app.part { Voice(app) } }

    enum Ear: Equatable { case starting, downloading, listening }
    /// What the microphone does, and for which chat. nil while it is off.
    private(set) var ear: Ear? { didSet { CallWatch.isOurs = ear != nil } }
    private(set) var hearing: String?
    /// The language it listens in.
    private(set) var language: Locale.Language?
    /// The chat whose replies are read aloud, and whether one is read now.
    private(set) var aloud: String?
    private(set) var isSpeaking = false

    @ObservationIgnored private let app: AppModel
    /// The chats of `hearing` and `aloud`, which go with their tabs.
    @ObservationIgnored private weak var heard: ChatModel?
    @ObservationIgnored private weak var voiced: ChatModel?
    @ObservationIgnored private var listening: Listening?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var waiting: Task<Void, Never>?
    /// The pause came: what was heard goes to the agent once the last of it is written.
    @ObservationIgnored private var sends = false
    /// The last message was spoken, in answer to which the microphone comes on again, and what was asked before it.
    @ObservationIgnored private var talked: (Bool, after: String?) = (false, nil)
    @ObservationIgnored private var spoken = SpokenTurn()
    @ObservationIgnored private var asked: String?
    @ObservationIgnored private var queue: [AttributedString] = []
    @ObservationIgnored private let watched: Watched

    /// How long nobody speaks before the words are sent, and before the microphone goes off with none to send.
    @ObservationIgnored var pause = Duration.seconds(2)
    @ObservationIgnored var silence = Duration.seconds(30)
    /// The Mac's own recognizer and voices. nil where it has no recognizer that works without a server.
    @ObservationIgnored var open: (@MainActor (Locale) -> Listening)? = Listening.mac
    @ObservationIgnored var mouth: any Speaking = Mouth()

    init(_ app: AppModel) {
        self.app = app
        watched = Watched(.conversation, in: app)
        track(owner: self) { [weak self] in
            self?.news
        } changed: { [weak self] in
            if let news = $0 { self?.take(news) }
        }
        // A chat on screen reads its conversation itself.
        track(owner: self) { [weak self] in
            self?.change
        } changed: { [weak self] in
            guard $0 != nil, let model = self?.voiced, model.field?.isOnScreen != true else { return }
            Task { await model.follow() }
        }
    }

    var canListen: Bool { open != nil }
    func hears(_ model: ChatModel) -> Bool { hearing == model.id }
    func reads(_ model: ChatModel) -> Bool { aloud == model.id }

    // MARK: Listening

    /// Turns the microphone on for a chat, or off: what was said stays in the field.
    func toggle(_ model: ChatModel) {
        guard hears(model) else { return listen(to: model) }
        if ear == .listening { listening?.finish() } else { stop() }
    }

    func listen(to model: ChatModel) {
        guard let open, model.field?.isOnScreen == true else { return }
        stop()
        hush()
        let locale = VoiceLanguage.now
        (heard, hearing, ear, language, sends) = (model, model.id, .starting, locale.language, false)
        talked = (false, nil)
        let listening = open(locale)
        self.listening = listening
        task = Task { [weak self] in
            do {
                for try await one in listening.words { self?.take(one) }
                if !Task.isCancelled { self?.ended() }
            } catch {
                if !Task.isCancelled { self?.failed(error) }
            }
        }
    }

    private func take(_ one: Listening.Word) {
        switch one {
        case .downloading: ear = .downloading
        case .ready:
            ear = .listening
            wait(silence)
        case .said(let text, let isFinal):
            heard?.field?.prompt?.hear(text, isFinal: isFinal)
            guard !sends else { return }
            wait(talks ? pause : silence)
        }
    }
    /// A pause sends what is in the field. What the agent asks is answered by hand: a word misheard would allow it.
    private var talks: Bool { heard.map { reads($0) && $0.asks == nil && !$0.draft.isEmpty } == true }

    private func wait(_ time: Duration) {
        waiting?.cancel()
        waiting = Task { [weak self, weak heard] in
            guard await heard?.passed(time) == true, let self else { return }
            sends = talks
            listening?.finish()
        }
    }

    /// The microphone is off and all that was said is in the field.
    private func ended() {
        let model = heard, goes = sends && talks
        stop()
        guard goes, let model else { return speak() }
        talked = (true, model.turnNow.asked)
        model.field?.send()
    }

    private func failed(_ error: any Error) {
        stop()
        speak()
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

    /// Turns the microphone off at once.
    private func stop() {
        waiting?.cancel()
        task?.cancel()
        (heard, hearing, ear, listening, task, waiting) = (nil, nil, nil, nil, nil, nil)
    }

    /// The field's text changed, and not by what was heard: it was typed in, or its message went.
    func changed(_ model: ChatModel, _ text: String) {
        if hears(model) {
            stop()
            talked = (text.isEmpty && reads(model), model.turnNow.asked)
            speak()
        } else if reads(model), !text.isEmpty {
            talked = (false, nil)
        }
    }

    /// A chat's view left the window: nobody would see that the microphone is on.
    func left(_ model: ChatModel) {
        guard hears(model), heard === model else { return }
        stop()
        speak()
    }

    // MARK: Reading aloud

    /// Reads a chat's replies aloud from here on, or no more.
    func read(_ model: ChatModel, _ on: Bool) {
        guard on != reads(model) else { return }
        hush()
        talked = (false, nil)
        (voiced, aloud, watched.key) = on ? (model, model.id, model.id) : (nil, nil, nil)
        guard on else { return }
        _ = spoken.new(model)   // what is there already was read by the user
        asked = model.question
    }
    /// The chat is shown as its terminal, or its tab was made anew.
    func moves(_ id: String, to model: ChatModel?) {
        if hearing == id, heard !== model { stop() }
        guard aloud == id else { return }
        if let model { voiced = model } else { voiced.map { read($0, false) } }
    }

    /// ⎋: turns the microphone off, or ends the reading. False when ⎋ has something else to do as well.
    func quiets(_ model: ChatModel) -> Bool {
        if hears(model) {
            toggle(model)
            return true
        }
        guard reads(model), isSpeaking else { return false }
        hush()
        talked = (false, nil)
        return !model.working
    }

    /// What a chat's reply is followed by, and what its conversation is read again for.
    private struct News: Equatable {
        var turn: [ChatModel.Turn], saying: [String], works: Bool, isOver: Bool, sent: [String], question: String?
    }
    private var news: News? {
        guard aloud != nil, let model = voiced else { return nil }
        return News(
            turn: model.turnNow.said, saying: model.saying, works: model.working, isOver: model.isOver,
            sent: model.sent, question: model.question)
    }
    private var change: Values<String?, Int, Bool>? {
        guard let aloud, let model = voiced else { return nil }
        return Values(app.latest(ConversationEvent.self, aloud)?.version, app.connections, model.isThrough)
    }

    private func take(_ news: News) {
        guard let model = voiced else { return }
        queue += spoken.new(model)
        if news.question != asked {
            asked = news.question
            if let question = news.question { queue.append(AttributedString(question)) }
        }
        speak()
    }

    /// Reads what waits, one sentence after another, and then listens if the user was talking.
    private func speak() {
        guard ear == nil, !isSpeaking else { return }
        guard !queue.isEmpty else { return answered() }
        isSpeaking = true
        Task {
            while let next = queue.first, ear == nil, let model = voiced {
                queue.removeFirst()
                await mouth.say(SpokenTurn.words(await model.told(next)))
            }
            isSpeaking = false
            if ear == nil, voiced != nil { speak() }
        }
    }
    private func hush() {
        queue = []
        mouth.stop()
    }

    private func answered() {
        guard talked.0, let model = voiced, model.isOver, !model.working, model.sent.isEmpty, model.asks == nil,
            model.turnNow.asked != talked.after
        else { return }
        listen(to: model)
    }
}

extension ChatModel {
    var voice: Voice { Voice.of(app) }

    /// What the agent asks, to be read aloud. Of a permission it says only that: a command is no use to the ear.
    var question: String? {
        guard let asks, asks != .reply, let session else { return nil }
        let name = app.catalog.name(session.agent)
        // One with answers of its own is asked as a choice.
        if asks == .permission || session.asksPermission || session.asksWhole != nil {
            return String(localized: "\(name) needs your permission.")
        }
        let question = AskTold.of(app).line(session) ?? session.summary
        return question.isEmpty ? String(localized: "\(name) asks something.") : question
    }

    /// A sentence in the language the chat is read in.
    fileprivate func told(_ line: AttributedString) async -> AttributedString {
        guard translates, !stuck, let translator, let pair = readingPair([.text(line, heading: nil)]) else {
            return line
        }
        if let told = known[pair.to]?[line] { return told }
        do { return try await ChatTranslation.learn([line], pair, by: translator)[line] ?? line } catch { return line }
    }
}
