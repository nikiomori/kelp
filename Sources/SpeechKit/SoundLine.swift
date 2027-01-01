import AVFoundation
import os

/// The Mac's microphone, and in a call its loudspeaker with it: what is played is taken out of what is heard, so the
/// microphone stays on while Kelp speaks and hears who speaks over it. Headphones put on or taken off, or ones that
/// change how they sound once their microphone is on, as AirPods do, don't end it: it goes on with what the Mac has
/// then. `@unchecked`: `queue` has all that changes.
public final class SoundLine: @unchecked Sendable {
    public struct NoMicrophone: Error {}
    /// What is heard: 16 kHz, mono, a twentieth of a second and more at a time.
    private let heard: @Sendable ([Float]) -> Void
    /// How loud Kelp is, as it is heard (`loudness`).
    private let played: @Sendable (Float) -> Void
    private let ended: @Sendable () -> Void
    private let speaks: Bool
    private let queue = DispatchQueue(label: "dev.kelp.sound", qos: .userInteractive)
    private var engine: AVAudioEngine?, player: AVAudioPlayerNode?, changes: (any NSObjectProtocol)?
    private var isOver = false, volume: Float = 1, hushes = 0
    private static let voice = AVAudioFormat(standardFormatWithSampleRate: Mouth.rate, channels: 1)
    private static let words = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)

    public init(
        speaks: Bool, heard: @escaping @Sendable ([Float]) -> Void,
        played: @escaping @Sendable (Float) -> Void = { _ in }, ended: @escaping @Sendable () -> Void
    ) {
        (self.speaks, self.heard, self.played, self.ended) = (speaks, heard, played, ended)
    }

    /// It takes up to half a second with the loudspeaker in it.
    public func start() async throws {
        try await withCheckedThrowingContinuation { done in
            queue.async { [self] in done.resume(with: Result { if !isOver { try run() } }) }
        }
    }

    private func run() throws {
        let engine = AVAudioEngine(), input = engine.inputNode
        if speaks {
            try input.setVoiceProcessingEnabled(true)
            // Music goes on nearly as loud as it was.
            input.voiceProcessingOtherAudioDuckingConfiguration = .init(
                enableAdvancedDucking: false, duckingLevel: .min)
        }
        let own = input.outputFormat(forBus: 0)
        guard own.sampleRate > 0, own.channelCount > 0,
            let mono = AVAudioFormat(standardFormatWithSampleRate: own.sampleRate, channels: 1),
            let converter = Self.words.flatMap({ AVAudioConverter(from: mono, to: $0) })
        else { throw NoMicrophone() }
        // CoreAudio calls it on a thread of its own.
        input.installTap(onBus: 0, bufferSize: 2048, format: own) { [heard] sound, _ in
            let sound = Self.converted(sound, by: converter)
            if !sound.isEmpty { heard(sound) }
        }
        if speaks {
            let player = AVAudioPlayerNode()
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: Self.voice)
            player.installTap(onBus: 0, bufferSize: 1200, format: nil) { [played] sound, _ in
                guard let samples = sound.floatChannelData?[0] else { return }
                played(Self.loudness(UnsafeBufferPointer(start: samples, count: Int(sound.frameLength))))
            }
            player.volume = volume
            self.player = player
        }
        changes = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in self?.again() }
        self.engine = engine
        engine.prepare()
        try engine.start()
        player?.play()
    }

    private func again() {
        queue.async { [self] in
            guard !isOver else { return }
            putAway()
            do { try run() } catch {
                log.error("the sound changed: \(error)")
                end()
            }
        }
    }

    public func stop() {
        queue.async { [self] in end() }
    }
    private func end() {
        guard !isOver else { return }
        isOver = true
        putAway()
        ended()
    }
    private func putAway() {
        hushes += 1   // what waits wasn't heard
        engine?.inputNode.removeTap(onBus: 0)
        player?.removeTap(onBus: 0)
        player?.stop()
        engine?.stop()
        changes.map(NotificationCenter.default.removeObserver)
        (engine, player, changes) = (nil, nil, nil)
    }

    // MARK: Speaking

    /// Plays `samples` (`Mouth.rate`) after those before. `done` says whether they were heard to their end.
    public func play(_ samples: [Float], done: (@Sendable (Bool) -> Void)? = nil) {
        queue.async { [self] in
            guard let player, engine?.isRunning == true, let sound = Self.sound(samples) else {
                return done?(false) ?? ()
            }
            let hushes = hushes
            player.scheduleBuffer(sound, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                guard let self, let done else { return }
                queue.async { done(hushes == self.hushes && !self.isOver) }
            }
        }
    }

    /// Nothing that waits is played.
    public func hush() {
        queue.async { [self] in
            hushes += 1
            player?.stop()
            player?.play()
        }
    }

    /// Quieter for as long as someone may be speaking over it.
    public func duck(_ on: Bool) {
        queue.async { [self] in
            volume = on ? 0.3 : 1
            player?.volume = volume
        }
    }

    // MARK: Samples

    private static func sound(_ samples: [Float]) -> AVAudioPCMBuffer? {
        // An empty one is never done.
        let samples = samples.isEmpty ? [0] : samples
        guard let voice,
            let sound = AVAudioPCMBuffer(pcmFormat: voice, frameCapacity: AVAudioFrameCount(samples.count)),
            let into = sound.floatChannelData?[0]
        else { return nil }
        sound.frameLength = sound.frameCapacity
        for (index, sample) in samples.enumerated() { into[index] = sample }
        return sound
    }

    /// The first channel at 16 kHz. With echoes taken out, the Mac's microphones come as one in the first of many.
    private static func converted(
        _ sound: AVAudioPCMBuffer, by converter: AVAudioConverter
    ) -> [Float] {
        let (mono, words) = (converter.inputFormat, converter.outputFormat)
        let room = AVAudioFrameCount(Double(sound.frameLength) * words.sampleRate / mono.sampleRate) + 64
        guard sound.frameLength > 0, let from = sound.floatChannelData?[0],
            let first = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: sound.frameLength),
            let into = first.floatChannelData?[0],
            let made = AVAudioPCMBuffer(pcmFormat: words, frameCapacity: room), let samples = made.floatChannelData?[0]
        else { return [] }
        first.frameLength = sound.frameLength
        into.update(from: from, count: Int(sound.frameLength))
        nonisolated(unsafe) var left: AVAudioPCMBuffer? = first   // asked for at once, on this thread
        converter.convert(to: made, error: nil) { _, status in
            defer { left = nil }
            status.pointee = left == nil ? .noDataNow : .haveData
            return left
        }
        return Array(UnsafeBufferPointer(start: samples, count: Int(made.frameLength)))
    }

    /// From 0 for silence to 1, as the ear has it: each 10 dB are as much again.
    public static func loudness(_ samples: some Collection<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        let power = samples.reduce(into: Float(0)) { $0 += $1 * $1 } / Float(samples.count)
        return min(1, max(0, (10 * log10(power + 1e-9) + 55) / 45))
    }
}
