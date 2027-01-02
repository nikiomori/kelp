import AVFoundation
import Core
import KelpKit
import SpeechKit
import os

/// The microphone while it is on: the words come as they are said, until it is turned off. In a call Kelp speaks over
/// the same line.
struct Listening: Sendable {
    enum Word: Sendable, Equatable {
        /// What it hears with is downloaded, which is done once: how far it is, from 0 to 1.
        case downloading(Double)
        case ready
        /// What was heard since the last final words, which it takes the place of.
        case said(String, isFinal: Bool)
        /// Nobody speaks. How likely it is that they are through.
        case pause(isOver: Double)
        /// How loud it is before the microphone, and how loud Kelp speaks.
        case heard(Float), spoke(Float)
    }
    let words: AsyncThrowingStream<Word, any Error>
    /// Turns the microphone off. The words end once the last of them are final.
    let finish: @Sendable () -> Void
    var speaker: (any Speaking)?

    /// This Mac's microphone, in a language (`VoiceLanguage.code`). `names` are words to expect. Nothing said leaves
    /// the Mac.
    static func on(_ language: String, names: String, speaks: Bool) -> Listening {
        let (words, out) = AsyncThrowingStream<Word, any Error>.makeStream()
        let (sound, into) = AsyncStream<[Float]>.makeStream()
        let isMuted = OSAllocatedUnfairLock(initialState: false)
        let line = SoundLine(speaks: speaks) {
            if !isMuted.withLock({ $0 }) { into.yield($0) }
        } played: {
            out.yield(.spoke($0))
        } ended: {
            into.finish()
        }
        let speaker = speaks ? LineSpeaker(line: line, isMuted: isMuted) : nil
        let work = Task {
            defer { line.stop() }
            do {
                guard await AVCaptureDevice.requestAccess(for: .audio) else { throw VoiceTrouble.denied }
                guard let model = SpeechModel.ears(language)?.model else {
                    throw VoiceTrouble.unknownLanguage(language)
                }
                try await SpeechModel.fetch([model] + (speaks ? [.mouth] : []), in: Paths.root) {
                    out.yield(.downloading(Double($0) / Double(max(1, $1))))
                }
                let ears = try Ears(language, in: Paths.root) {
                    switch $0 {
                    case .said(let text, let isFinal): out.yield(.said(text, isFinal: isFinal))
                    case .pause(let isOver): out.yield(.pause(isOver: isOver))
                    }
                }
                ears.expect(names)
                try speaker?.open()
                do { try await line.start() } catch is SoundLine.NoMicrophone { throw VoiceTrouble.noMicrophone }
                out.yield(.ready)
                for await piece in sound {
                    ears.push(piece)
                    out.yield(.heard(SoundLine.loudness(piece)))
                }
                await withCheckedContinuation { done in ears.finish { done.resume() } }
                out.finish()
            } catch {
                out.finish(throwing: error)
            }
        }
        out.onTermination = {
            line.stop()
            if case .cancelled = $0 { work.cancel() }
        }
        return Listening(words: words, finish: { line.stop() }, speaker: speaker)
    }
}

/// Says words aloud, one text at a time.
protocol Speaking: Sendable {
    /// Returns once `words` were heard to their end, or false when they weren't.
    func say(_ words: String, in language: String) async -> Bool
    func stop()
    /// Speaks quieter for as long as someone may be speaking over it.
    func duck(_ on: Bool)
    /// What is said isn't heard.
    func mute(_ on: Bool)
}

/// Kelp's voice (`Mouth`) on the line it listens on, which takes it out of what is heard.
private final class LineSpeaker: Speaking {
    private let line: SoundLine, isMuted: OSAllocatedUnfairLock<Bool>
    private let mouth = OSAllocatedUnfairLock<Mouth?>(initialState: nil)
    private let stops = OSAllocatedUnfairLock(initialState: 0)

    init(line: SoundLine, isMuted: OSAllocatedUnfairLock<Bool>) { (self.line, self.isMuted) = (line, isMuted) }

    func open() throws {
        let made = try Mouth(in: Paths.root)
        mouth.withLock { $0 = made }
    }

    func say(_ words: String, in language: String) async -> Bool {
        guard let mouth = mouth.withLock({ $0 }) else { return false }
        let stop = stops.withLock { $0 }
        // Under the lock, so nothing is played after what stopped it.
        let plays = { @Sendable [line, stops] (sound: [Float], done: (@Sendable (Bool) -> Void)?) -> Bool in
            stops.withLock {
                guard $0 == stop else { return false }
                line.play(sound, done: done)
                return true
            }
        }
        do { try await mouth.say(words, in: language) { _ = plays($0, nil) } } catch {
            Logger.kelp("voice").error("speaking: \(error)")
            return false
        }
        return await withCheckedContinuation { heard in
            if !plays([], { heard.resume(returning: $0) }) { heard.resume(returning: false) }
        }
    }

    func stop() {
        mouth.withLock { $0 }?.stop()
        stops.withLock {
            $0 += 1
            line.hush()
        }
    }
    func duck(_ on: Bool) { line.duck(on) }
    func mute(_ on: Bool) { isMuted.withLock { $0 = on } }
}

enum VoiceTrouble: Error, Equatable {
    case denied, noMicrophone, unknownLanguage(String), noVoice(String)

    var words: String {
        switch self {
        case .denied: String(localized: "Kelp isn’t allowed to use the microphone.")
        case .noMicrophone: String(localized: "This Mac has no microphone to listen with.")
        case .unknownLanguage(let code): String(localized: "Kelp can’t write down speech in \(Self.name(code)).")
        case .noVoice(let code): String(localized: "Kelp can’t speak \(Self.name(code)) yet.")
        }
    }
    private static func name(_ code: String) -> String { ChatTranslation.name(.init(identifier: code)) }
}
