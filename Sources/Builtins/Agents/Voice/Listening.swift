import AVFoundation
import KelpKit
import Speech
import os

/// The microphone while it is on: the words come as they are said, until it is turned off.
struct Listening: Sendable {
    enum Word: Sendable, Equatable {
        /// The Mac gets the language, which it does once.
        case downloading
        case ready
        /// What was heard since the last final words, which it takes the place of.
        case said(String, isFinal: Bool)
    }
    let words: AsyncThrowingStream<Word, any Error>
    /// Turns the microphone off. The words end once the last of them are final.
    let finish: @Sendable () -> Void

    /// The Mac's own recognizer, which needs no server and no account. Before macOS 26 there is none that gets its
    /// languages itself and asks for nothing but the microphone.
    @MainActor static var mac: (@MainActor (Locale) -> Listening)? {
        guard #available(macOS 26, *) else { return nil }
        return { on(in: $0) }
    }
}

enum VoiceTrouble: Error, Equatable {
    case denied, noMicrophone, unknownLanguage(String)

    var words: String {
        switch self {
        case .denied: String(localized: "Kelp isn’t allowed to use the microphone.")
        case .noMicrophone: String(localized: "This Mac has no microphone to listen with.")
        case .unknownLanguage(let name): String(localized: "This Mac can’t write down speech in \(name).")
        }
    }
}

@available(macOS 26, *)
extension Listening {
    private static func on(in locale: Locale) -> Listening {
        let (words, out) = AsyncThrowingStream<Word, any Error>.makeStream()
        let (sound, into) = AsyncStream<AnalyzerInput>.makeStream()
        let microphone = Microphone {
            into.yield(AnalyzerInput(buffer: $0))
        } ended: {
            into.finish()
        }
        let work = Task {
            defer { microphone.stop() }
            do {
                guard await AVCaptureDevice.requestAccess(for: .audio) else { throw VoiceTrouble.denied }
                let writer = try await Writer(locale)
                if let missing = try await AssetInventory.assetInstallationRequest(supporting: [writer.module]) {
                    out.yield(.downloading)
                    try await missing.downloadAndInstall()
                }
                let analyzer = SpeechAnalyzer(modules: [writer.module])
                guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [writer.module]) else {
                    throw VoiceTrouble.unknownLanguage(name(of: locale))
                }
                try await analyzer.prepareToAnalyze(in: format)
                async let written: Void = writer.write { out.yield(.said($0, isFinal: $1)) }
                try microphone.start(format)
                out.yield(.ready)
                if let end = try await analyzer.analyzeSequence(sound) {
                    try await analyzer.finalizeAndFinish(through: end)
                } else {
                    await analyzer.cancelAndFinishNow()
                }
                try await written
                out.finish()
            } catch {
                out.finish(throwing: error)
            }
        }
        out.onTermination = {
            microphone.stop()
            if case .cancelled = $0 { work.cancel() }
        }
        return Listening(words: words, finish: { microphone.stop() })
    }

    private static func name(of locale: Locale) -> String {
        Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
    }

    /// The newer recognizer hears better and sets commas; the one of the Mac's dictation knows more languages.
    private struct Writer: Sendable {
        let module: any SpeechModule
        let write: @Sendable (_ say: @Sendable (String, Bool) -> Void) async throws -> Void

        init(_ locale: Locale) async throws {
            if SpeechTranscriber.isAvailable, let known = await SpeechTranscriber.supportedLocale(equivalentTo: locale)
            {
                let speech = SpeechTranscriber(locale: known, preset: .progressiveTranscription)
                module = speech
                write = { for try await one in speech.results { $0(String(one.text.characters), one.isFinal) } }
            } else if let known = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
                let dictation = DictationTranscriber(locale: known, preset: .progressiveLongDictation)
                module = dictation
                write = { for try await one in dictation.results { $0(String(one.text.characters), one.isFinal) } }
            } else {
                throw VoiceTrouble.unknownLanguage(name(of: locale))
            }
        }
    }
}

/// The Mac's microphone, in the format the recognizer wants. Headphones put on or taken off, or ones that change how
/// they sound once their microphone is on, as AirPods do, don't end it: it goes on with the one the Mac has then.
/// `@unchecked`: the queue has all that changes.
private final class Microphone: @unchecked Sendable {
    private let queue = DispatchQueue(label: "dev.kelp.microphone")
    private let heard: @Sendable (AVAudioPCMBuffer) -> Void, ended: @Sendable () -> Void
    private var engine: AVAudioEngine?, isOver = false, changes: (any NSObjectProtocol)?

    init(heard: @escaping @Sendable (AVAudioPCMBuffer) -> Void, ended: @escaping @Sendable () -> Void) {
        (self.heard, self.ended) = (heard, ended)
    }

    func start(_ format: AVAudioFormat) throws {
        try queue.sync {
            if !isOver { try run(format) }   // else it was turned off while it got ready
        }
    }

    private func run(_ format: AVAudioFormat) throws {
        let engine = AVAudioEngine(), input = engine.inputNode, own = input.outputFormat(forBus: 0)
        guard own.sampleRate > 0, own.channelCount > 0, let converter = AVAudioConverter(from: own, to: format)
        else { throw VoiceTrouble.noMicrophone }
        // CoreAudio calls it on a thread of its own.
        input.installTap(onBus: 0, bufferSize: 4096, format: own) { [heard] sound, _ in
            if let sound = Self.converted(sound, by: converter) { heard(sound) }
        }
        changes = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in self?.again(format) }
        self.engine = engine
        engine.prepare()
        try engine.start()
    }

    private func again(_ format: AVAudioFormat) {
        queue.async { [self] in
            guard !isOver else { return }
            putAway()
            do { try run(format) } catch {
                Logger.kelp("voice").error("the microphone changed: \(error)")
                end()
            }
        }
    }

    func stop() {
        queue.async { [self] in end() }
    }

    private func end() {
        guard !isOver else { return }
        isOver = true
        putAway()
        ended()
    }

    private func putAway() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        changes.map(NotificationCenter.default.removeObserver)
        (engine, changes) = (nil, nil)
    }

    private static func converted(_ sound: AVAudioPCMBuffer, by converter: AVAudioConverter) -> AVAudioPCMBuffer? {
        let ratio = converter.outputFormat.sampleRate / sound.format.sampleRate
        let room = AVAudioFrameCount((Double(sound.frameLength) * ratio).rounded(.up)) + 16
        guard let made = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: room) else { return nil }
        nonisolated(unsafe) var left: AVAudioPCMBuffer? = sound   // asked for at once, on this thread
        var failed: NSError?
        converter.convert(to: made, error: &failed) { _, status in
            defer { left = nil }
            status.pointee = left == nil ? .noDataNow : .haveData
            return left
        }
        return failed == nil && made.frameLength > 0 ? made : nil
    }
}
