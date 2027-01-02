import Foundation
import KelpVoice
import os

let log = Logger(subsystem: "dev.kelp", category: "voice")

/// Something went wrong in the library under `Ears` or `Mouth`, in its own words.
public struct SpeechFailure: LocalizedError {
    public let errorDescription: String?

    /// Calls `work` with room for the library's reason, and throws that when nothing comes of it.
    static func reason<T>(_ work: (UnsafeMutablePointer<CChar>, Int) -> T?) throws -> T {
        var room = [CChar](repeating: 0, count: 512)
        let made = room.withUnsafeMutableBufferPointer { room in room.baseAddress.flatMap { work($0, room.count) } }
        if let made { return made }
        let why = room.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        throw SpeechFailure(errorDescription: String(decoding: why, as: UTF8.self))
    }
}

/// Writes down what is said, as it is said, with TinyASR: on this Mac, in one language.
/// `@unchecked`: the library is called on `queue` only.
public final class Ears: @unchecked Sendable {
    public enum Heard: Sendable, Equatable {
        /// What was heard since the last final words, with the space before it. Words that aren't final change.
        case said(String, isFinal: Bool)
        /// Nobody speaks now. How likely it is, from 0 to 1, that they are through with what they wanted to say.
        case pause(isOver: Double)
    }
    private let queue = DispatchQueue(label: "dev.kelp.ears", qos: .userInteractive)
    private let models: OpaquePointer, session: OpaquePointer
    private let heard: @Sendable (Heard) -> Void

    /// Reads the model, which takes a tenth of a second.
    public init(_ language: String, in root: URL, heard: @escaping @Sendable (Heard) -> Void) throws {
        guard let (model, code) = SpeechModel.ears(language),
            let name = model.files.map(\.kept).first(where: { $0.hasSuffix(".tzf") })
        else { throw SpeechFailure(errorDescription: "no model for \(language)") }
        let words = model.file(name, in: root).path, speech = model.file("silero_vad.onnx", in: root).path
        models = try SpeechFailure.reason { tinyasr_load_file(words, speech, $0, $1) }
        // The fast cores, as its maker measured: with the slow ones it waits for those.
        tinyasr_set_threads(models, UInt32(min(4, max(1, ProcessInfo.processInfo.activeProcessorCount / 2))))
        do {
            session = try SpeechFailure.reason { [models] in tinyasr_session_new(models, code, nil, 0, 0, $0, $1) }
        } catch {
            tinyasr_free(models)
            throw error
        }
        self.heard = heard
    }
    deinit {
        tinyasr_session_free(session)
        tinyasr_free(models)
    }

    /// Takes names it should know: of the project, its files and what the chat is about.
    public func expect(_ names: String) {
        queue.async { [self] in tinyasr_session_set_context(session, names, nil, nil, 0) }
    }

    /// Takes the next piece of sound: 16 kHz, mono.
    public func push(_ sound: [Float]) {
        queue.async { [self] in tell(tinyasr_session_push(session, sound, sound.count)) }
    }

    /// The last words are final once `done` is called. Nothing more may be pushed.
    public func finish(done: @escaping @Sendable () -> Void) {
        queue.async { [self] in
            tell(tinyasr_session_finish(session))
            done()
        }
    }

    private func tell(_ events: UnsafePointer<CChar>?) {
        guard let events else { return }
        Self.read(Data(bytes: events, count: strlen(events))).forEach(heard)
    }

    static func read(_ events: Data) -> [Heard] {
        struct Word: Decodable { var text: String, join: Bool? }
        struct Event: Decodable { var type: String, words: [Word]?, open: [Word]?, tail: [Word]?, p: Double? }
        func text(_ words: [Word]) -> String {
            var text = words.reduce(into: "") { $0 += ($1.join == true ? "" : " ") + $1.text }
            // It ends with dots where they seem to go on. They are no one's words.
            while text.hasSuffix("...") { text.removeLast(3) }
            return text
        }
        let all: [Event]
        do { all = try JSONDecoder().decode([Event].self, from: events) } catch {
            log.error("reading what was heard: \(error)")
            return []
        }
        return all.compactMap { event in
            switch event.type {
            case "commit": .said(text(event.words ?? []), isFinal: true)
            case "partial": .said(text((event.open ?? []) + (event.tail ?? [])), isFinal: false)
            case "eou": .pause(isOver: event.p ?? 0)
            default: nil
            }
        }
    }
}
