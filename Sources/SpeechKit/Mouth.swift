import Foundation
import KelpVoice
import os

/// Speaks, with Pokka: a neural voice that runs on this Mac.
/// `@unchecked`: the library is called on `queue` only.
public final class Mouth: @unchecked Sendable {
    /// What it makes: samples a second, mono.
    public static let rate = 24_000.0
    private let queue = DispatchQueue(label: "dev.kelp.mouth", qos: .userInteractive)
    private let mouth: OpaquePointer
    /// Raised by `stop`: what was asked for before it isn't spoken on.
    private let stops = OSAllocatedUnfairLock(initialState: 0)

    /// Reads the model, which takes a twentieth of a second.
    public init(in root: URL) throws {
        let folder = SpeechModel.mouth.place(in: root).path
        mouth = try SpeechFailure.reason { kelp_mouth_load(folder, $0, $1) }
    }
    deinit { kelp_mouth_free(mouth) }

    /// Makes the sound of `words`, many times faster than it is heard. `made` gets each piece as it is there. Returns
    /// once all of it is made, or it was stopped.
    public func say(_ words: String, in language: String, made: @escaping @Sendable ([Float]) -> Void) async throws {
        guard let voice = SpeechModel.voice(language) else {
            throw SpeechFailure(errorDescription: "no voice for \(language)")
        }
        let words = language == "ja" ? Kana.reading(words) : words
        let speech = Speech(made: made, stop: stops.withLock { $0 }, stops: stops)
        try await withCheckedThrowingContinuation { done in
            queue.async { [self] in
                done.resume(with: Result { try say(words, language, voice, speech) })
            }
        }
    }

    public func stop() { stops.withLock { $0 += 1 } }

    private struct Speech: Sendable {
        let made: @Sendable ([Float]) -> Void, stop: Int, stops: OSAllocatedUnfairLock<Int>
        var isOver: Bool { stops.withLock { $0 } != stop }
    }
    private func say(_ words: String, _ language: String, _ voice: String, _ speech: Speech) throws {
        guard !speech.isOver else { return }
        _ = try withUnsafePointer(to: speech) { speech in
            try SpeechFailure.reason { reason, room -> Bool? in
                // It calls back on this thread and is through with `speech` when it returns.
                let took = kelp_mouth_say(
                    mouth, words, language, voice, UnsafeMutableRawPointer(mutating: speech),
                    { speech, samples, count in
                        guard let speech = speech?.assumingMemoryBound(to: Speech.self).pointee else { return false }
                        speech.made(Array(UnsafeBufferPointer(start: samples, count: count)))
                        return !speech.isOver
                    }, reason, room)
                return took ? true : nil
            }
        }
    }
}
