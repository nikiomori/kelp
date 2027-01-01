import Core
import DesignKit
import Foundation
import KelpKit
import os

/// A spoken conversation with a chat's agent. The microphone stays on through it. What is said goes to who speaks for
/// the agent (`SessionSpeak`), who answers in a second: it talks back, gives the agent its work, and tells what came of
/// it, while the agent goes on in its chat as ever. Talking over it makes it quieter, and words silence it.
/// For an agent nobody speaks for, all that is said is a message, and the start of each answer is read.
/// Permissions are never given by voice: a word misheard would allow something.
@MainActor
@Observable
final class Call {
    /// Asks who speaks for the agent about what happened. `said` gets all of the answer so far, as it comes.
    typealias Speaker =
        @MainActor (
            _ model: ChatModel, _ happened: String, _ before: String, _ said: @escaping @MainActor (String) -> Void
        ) async throws -> String

    let model: ChatModel, language: String, begun = Date()
    /// Before it listens: what it hears and speaks with is downloaded (how far that is) or read.
    private(set) var opens: Voice.Ear? = .starting
    private(set) var isSpeaking = false
    private(set) var isMuted = false
    /// What is being said, as it is heard.
    private(set) var hearing = ""
    /// How loud it is, the user or Kelp, as the pill draws it: the last few moments, newest last.
    private(set) var loudness = [Float](repeating: 0, count: Call.moments)
    static let moments = 14
    /// What was said waits for an answer.
    var isThinking: Bool { asking?.said != nil }

    /// An answer that is awaited.
    private final class Asking {
        let said: String?, news: [String]
        /// How many of its sentences were passed on. They went on speaking before the first: it isn't wanted any more.
        /// They spoke over one: the rest isn't said, but what it decided is done.
        var spoken = 0, isDropped = false, isSilent = false
        var task: Task<Void, Never>?
        init(said: String?, news: [String]) { (self.said, self.news) = (said, news) }
    }
    private var asking: Asking?
    @ObservationIgnored private let watched: Watched
    @ObservationIgnored private let line: Listening
    @ObservationIgnored private let speaker: Speaker
    @ObservationIgnored private let ended: @MainActor (Call, (any Error)?) -> Void
    @ObservationIgnored private var heard = CallHeard()
    /// The recognizer takes them to be through: the last word may still become final.
    @ObservationIgnored private var isPaused = false
    private(set) var speaking: String?
    /// What waits to be spoken, and what the user spoke over.
    @ObservationIgnored private var queue: [String] = []
    @ObservationIgnored private var unheard: [String] = []
    /// What happened that wasn't told yet.
    @ObservationIgnored private var news: [String] = []
    /// What was said in the call, for one who speaks that starts anew.
    @ObservationIgnored private var log: [String] = []
    /// It ends once the goodbye was said.
    @ObservationIgnored private var hangsUp = false
    @ObservationIgnored private var isOver = false
    /// How often in a row nobody spoke for the agent. After two it speaks for itself.
    @ObservationIgnored private var failures = 0
    /// How often the user heard how the work goes.
    @ObservationIgnored private var updates = 0
    @ObservationIgnored private var loud = 0
    @ObservationIgnored private var isDucked = false
    /// The last turn's end and question that were noted.
    @ObservationIgnored private var noted: (over: String?, question: String?) = (nil, nil)
    @ObservationIgnored private var listening: Task<Void, Never>?
    @ObservationIgnored private var quiet: Task<Void, Never>?
    @ObservationIgnored private var pace: Task<Void, Never>?

    /// The waits of a conversation. Tests have shorter ones.
    struct Waits {
        /// After the recognizer says that they are through: its last words may come a moment later.
        var paused = Duration.milliseconds(60)
        /// After the last word, when the recognizer doesn't say that they are through.
        var through = Duration.milliseconds(1500)
        /// After a thought was left open.
        var open = Duration.seconds(6)
        /// Of silence while the agent works, before the next word about it: the last one again and again.
        var work: [Duration] = [.seconds(20), .seconds(60), .seconds(180)]
    }
    @ObservationIgnored var waits = Waits()
    /// Gives the agent a message, at once or after its turn. Tests have a stand-in.
    @ObservationIgnored lazy var gives: @MainActor (String, Bool) async -> Bool = { [model] request, now in
        await model.send(request, words: request.hasPrefix("/"), now: now)
    }

    init(
        _ model: ChatModel, _ line: Listening, in language: String, speaker: @escaping Speaker,
        ended: @escaping @MainActor (Call, (any Error)?) -> Void
    ) {
        (self.model, self.line, self.language, self.speaker, self.ended) = (model, line, language, speaker, ended)
        watched = Watched(.conversation, in: model.app)
        noted = (model.isOver ? model.last?.id : nil, model.question)
    }

    func start() {
        listening = Task { [weak self, line] in
            do {
                for try await one in line.words { self?.take(one) }
                self?.end()
            } catch { self?.end(error) }
        }
        track(owner: self, now: false) { [weak self] in
            self?.place
        } changed: { [weak self] _ in
            self?.note()
        }
        // A chat on screen reads its conversation itself.
        watched.key = model.id
        track(owner: self) { [weak self] in
            (self?.model).map { model in
                Values(
                    model.app.latest(ConversationEvent.self, model.id)?.version, model.app.connections, model.isThrough)
            }
        } changed: { [weak self] in
            guard $0 != nil, let model = self?.model, model.field?.isOnScreen != true else { return }
            Task { await model.follow() }
        }
    }

    func end(_ error: (any Error)? = nil) {
        guard !isOver else { return }
        isOver = true
        for task in [listening, quiet, pace, asking?.task] { task?.cancel() }
        line.speaker?.stop()
        line.finish()
        watched.key = nil
        (asking, queue) = (nil, [])
        let app = model.app, id = model.id
        Task { await app.call(SessionHangUp(id: id)) }
        ended(self, error)
    }

    func mute() {
        isMuted.toggle()
        line.speaker?.mute(isMuted)
        if isMuted { through() }
    }

    /// What is being said ends, and what was to be said isn't.
    func hush() {
        asking?.isSilent = true
        unheard = [speaking].compactMap(\.self) + queue
        queue = []
        line.speaker?.stop()
    }

    // MARK: Hearing

    private func take(_ one: Listening.Word) {
        switch one {
        case .downloading(let part): opens = .downloading(part)
        case .ready:
            opens = nil
            begin()
        case .said(let text, let isFinal): hear(text, isFinal)
        case .pause(let isOver):
            isPaused = isOver > 0.5
            // A quarter of a second into the silence. Should they go on, the answer is dropped (`hear`).
            if isPaused, !hearing.isEmpty { wait(waits.paused) { $0.through() } }
        case .heard(let level):
            if !isSpeaking { show(isMuted ? 0 : level) }
            duck(level)
        case .spoke(let level): if isSpeaking { show(level) }
        }
    }
    private func show(_ level: Float) { loudness = loudness.dropFirst() + [level] }

    private func begin() {
        let turns = model.turns
        let asked = turns.last { $0.role == .user }?.text
        ask(
            CallWords.begins(
                project: model.app.projectName(model.session?.worktreeId), asked: asked,
                answer: model.turnNow.said.map(\.text).joined(separator: "\n\n"), language: language,
                works: model.working))
    }

    private func hear(_ text: String, _ isFinal: Bool) {
        let isNew = heard.hear(text, isFinal: isFinal)
        hearing = heard.words
        guard isNew, !hearing.isEmpty else { return }
        pace?.cancel()
        if !isFinal { isPaused = false }
        // They go on, so what they said before isn't all of it.
        if let asking, asking.spoken == 0 {
            asking.isDropped = true
            asking.task?.cancel()
            news = asking.news + news
            if let before = asking.said { heard.held = before }
            self.asking = nil
        }
        if isSpeaking, CallWords.interrupts(hearing) { hush() }
        wait(isPaused ? waits.paused : waits.through) { $0.through() }
    }

    /// They are through with what they say.
    private func through() {
        quiet?.cancel()
        guard !hearing.isEmpty else { return }
        let text = heard.take()
        hearing = ""
        var happened = [CallWords.said(text)]
        if !unheard.isEmpty { happened.insert(CallWords.cut(unheard.joined(separator: " ")), at: 0) }
        ask(happened.joined(separator: "\n"), said: text)
    }

    /// Someone who may be speaking over it makes it quieter, and it is as loud as before once that was nothing.
    private func duck(_ level: Float) {
        loud = level > 0.5 ? min(loud + 1, 12) : max(loud - 1, 0)
        let ducks = isSpeaking && (isDucked ? loud > 0 : loud > 3)
        guard ducks != isDucked else { return }
        isDucked = ducks
        line.speaker?.duck(ducks)
    }

    private func wait(_ time: Duration, then: @escaping @MainActor (Call) -> Void) {
        quiet?.cancel()
        quiet = Task { [weak self, model] in if await model.passed(time), let self { then(self) } }
    }

    // MARK: Answering

    /// Asks who speaks for the agent what to do about what happened, and does it. `said` is what the user said.
    private func ask(_ happened: String, said: String? = nil) {
        let before = asking?.task, told = news + [happened], log = log.suffix(30).joined(separator: "\n")
        self.log.append(said.map(CallWords.said) ?? happened)
        if said != nil { hangsUp = false }
        let asking = Asking(said: said, news: said == nil ? told : news)
        (self.asking, news) = (asking, [])
        guard failures < 2 else { return fail(asking) }
        asking.task = Task { [weak self, model, speaker] in
            await before?.value   // one they spoke over may have work for the agent at its end
            do {
                let all = try await speaker(
                    model, told.joined(separator: "\n"), log.isEmpty ? "" : "The call so far:\n" + log
                ) {
                    self?.read(asking, .init($0, isWhole: false))
                }
                guard !asking.isDropped else { return }
                self?.failures = 0
                self?.read(asking, .init(all, isWhole: true), isWhole: true)
            } catch {
                guard !asking.isDropped else { return }
                Logger.kelp("voice").error("who speaks for \(model.id): \(error)")
                self?.failures += 1
                self?.fail(asking)
            }
        }
    }

    private func read(_ asking: Asking, _ reply: CallReply, isWhole: Bool = false) {
        guard !asking.isDropped, !isOver, let action = reply.action else { return }
        let new = reply.sentences.dropFirst(asking.spoken)
        if !new.isEmpty, !asking.isSilent {
            if asking.spoken == 0 {
                hush()
                (unheard, asking.isSilent) = ([], false)
            }
            asking.spoken += new.count
            queue += new
        }
        if isWhole {
            if self.asking === asking { self.asking = nil }
            act(action, reply, asking.said)
        }
        speak()
    }

    private func act(_ action: CallReply.Action, _ reply: CallReply, _ said: String?) {
        switch action {
        case .wait:
            heard.held = said ?? ""
            wait(waits.open) { call in
                guard !call.heard.held.isEmpty else { return }
                let held = call.heard.take()
                call.ask(CallWords.said(held) + "\n" + CallWords.silent, said: held)
            }
        case .ignore:   // it was nothing, so what they spoke over is said after all
            queue = unheard + queue
            unheard = []
        case .quiet:
            if isSpeaking { hush() }
            unheard = []
        case .give, .change: if let said { give(reply.request(for: said), now: action == .change) }
        case .stop: Task { await model.stop() }
        case .bye: hangsUp = true
        case .answer, .say: break
        }
    }

    /// Nobody speaks for the agent, or not now: their words are for the agent itself, and its words for them.
    private func fail(_ asking: Asking) {
        if self.asking === asking { self.asking = nil }
        unheard = []
        if let said = asking.said { give(said, now: false) } else if let words = plain { queue += words }
        speak()
    }
    /// What there is to say in the agent's own words.
    private var plain: [String]? {
        if let question = model.question { return CallWords.short(question) }
        return model.isOver && log.count > 1 ? CallWords.short(model.turnNow.said.last?.text ?? "") : nil
    }

    private func give(_ request: String, now: Bool) {
        guard !model.needsClick else {
            queue = model.question.map(CallWords.short) ?? []
            return
        }
        updates = 0
        Task {
            guard await !gives(request, now) else { return }
            news.append(CallWords.notGiven)
            tell()
        }
    }

    // MARK: Speaking

    private func speak() {
        guard !isSpeaking, !isOver else { return }
        guard !queue.isEmpty else { return rest() }
        isSpeaking = true
        Task {
            while let next = queue.first, !isOver {
                queue.removeFirst()
                speaking = next
                let isHeard = await line.speaker?.say(next, in: CallWords.language(of: next, in: language)) == true
                speaking = nil
                if isHeard { log.append("You said: “\(next)”") }
            }
            isSpeaking = false
            duck(0)
            speak()
        }
    }

    private var isFree: Bool { opens == nil && hearing.isEmpty && !isSpeaking && asking == nil && !isOver }

    /// Nobody speaks: what happened meanwhile is told, or how the work goes after a while.
    private func rest() {
        guard isFree else { return }
        if hangsUp { return end() }
        if !news.isEmpty, heard.held.isEmpty { return tell() }
        pace?.cancel()
        guard model.working, failures < 2, !isMuted else { return }
        let wait = waits.work[min(updates, waits.work.count - 1)]
        pace = Task { [weak self, model] in
            guard await model.passed(wait), let self, isFree, heard.held.isEmpty, model.working else { return }
            updates += 1
            let since = model.workedSince.map { Int(Date().timeIntervalSince($0)) } ?? 0
            ask(CallWords.works(since, model.doing))
        }
    }

    // MARK: What the agent does

    private struct Place: Equatable {
        var isThere: Bool, over: String?, question: String?, works: Bool, status: AgentStatus?
    }
    private var place: Place {
        Place(
            isThere: model.session != nil, over: model.isOver && !model.working ? model.last?.id : nil,
            question: model.question, works: model.working,
            status: model.session?.status)
    }

    /// Notes what the user should hear: the end of the agent's turn, and what it asks.
    private func note() {
        let place = place
        guard place.isThere else { return end() }
        if place.question != noted.question {
            noted.question = place.question
            if let question = place.question {
                let command = model.needsClick ? model.session?.asksWhole ?? model.session?.summary : nil
                news.append(
                    command.map(CallWords.asksPermission) ?? CallWords.asks(question + model.choicesSaid))
            }
        }
        if let over = place.over, over != noted.over, place.question == nil {
            noted.over = over
            news.append(
                place.status == .error
                    ? CallWords.failed : CallWords.through(model.turnNow.said.last?.text ?? ""))
        }
        tell()
    }
    private func tell() {
        guard isFree, heard.held.isEmpty else { return }
        if news.isEmpty { return rest() }
        let last = news.removeLast()
        ask(last)
    }
}
