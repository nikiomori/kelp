import CryptoKit
import Foundation
import TestSupport
import Testing
import os

@testable import SpeechKit

// What Kelp hears and speaks with. The models themselves are downloads, so they are tried only where a folder with them
// is named: KELP_SPEECH=<folder>, filled as Kelp's home is.

/// The recognizer's events as the chat's field takes them.
@Test func eventsOfTheRecognizerAreWords() {
    let events = #"""
        [{"type":"commit","words":[{"text":"Fix","start":0,"end":1},{"text":"it.","start":1,"end":2}]},
         {"type":"partial","open":[{"text":"Then"}],"tail":[{"text":"pu"},{"text":"sh...","join":true}]},
         {"type":"eou","at":3.1,"p":0.93},{"type":"replace","words":[]}]
        """#
    #expect(
        Ears.read(Data(events.utf8)) == [
            .said(" Fix it.", isFinal: true), .said(" Then push", isFinal: false), .pause(isOver: 0.93)
        ])
    #expect(Ears.read(Data("{}".utf8)).isEmpty)
}

@Test func everyLanguageHasItsModel() throws {
    for language in SpeechModel.earLanguages.values.joined() {
        let model = try #require(SpeechModel.ears(language)?.model)
        #expect(model.files.count == 2, "\(language)")
        #expect(
            model.files.allSatisfy { $0.bytes > 1_000_000 && $0.sha256.count == 64 && $0.from.contains("/resolve/") })
    }
    #expect(SpeechModel.ears("zh")?.language == "zh-Hans" && SpeechModel.ears("xx") == nil)
    for language in ["en", "ru", "de", "es", "ja", "zh"] {   // Kelp's own
        #expect(SpeechModel.voice(language) != nil && SpeechModel.ears(language) != nil, "\(language)")
    }
    let voices = SpeechModel.mouth.files.map(\.name)
    #expect(voices.contains("voices/presets/en-us-f.safetensors") && voices.contains("voices/presets/zh.safetensors"))
}

/// A file is used only as it was when Kelp was made, and is there only once it is whole.
@Test func aDownloadIsCheckedAndUnpacked() throws {
    let root = tmp(), plain = Data("words of a model, many words".utf8)
    let raw = try (plain as NSData).compressed(using: .zlib) as Data
    // With a name in its header, as gzip writes it, and eight bytes of checks at its end.
    let packed = Data([0x1F, 0x8B, 8, 8, 0, 0, 0, 0, 0, 3]) + Data("a.tzf".utf8) + [0] + raw + Data(count: 8)
    let sum = SHA256.hash(data: packed).map { String(format: "%02x", $0) }.joined()
    let file = SpeechModel.File(name: "a.tzf.gz", from: "", bytes: packed.count, sha256: sum, unpacks: true)
    let model = SpeechModel(files: [file], folder: "ears"), came = tmp().appendingPathComponent("came")
    try (packed + [1]).write(to: came)
    #expect(throws: URLError.self) { try model.keep(came, file, in: root) }
    #expect(!model.isHere(in: root))
    try packed.write(to: came)
    try model.keep(came, file, in: root)
    #expect(try Data(contentsOf: model.file("a.tzf", in: root)) == plain && model.isHere(in: root))
    #expect(throws: CocoaError.self) { try SpeechModel.unpacked(plain) }
}

@Test func aModelThatIsNotThereIsSaidSo() {
    let root = tmp()
    #expect(throws: SpeechFailure.self) { try Ears("en", in: root) { _ in } }
    #expect(throws: SpeechFailure.self) { try Mouth(in: root) }
}

/// Kanji are read, particles are said as they sound, and other words stay.
@Test func japaneseIsReadInKana() {
    #expect(Kana.reading("変更は終わりました。") == "ヘンコウワオワリました。")
    #expect(Kana.reading("GitHubを見て") == "GitHubオミて" && Kana.reading("") == "")
}

@Test func silenceHasNoLoudness() {
    #expect(SoundLine.loudness([Float](repeating: 0, count: 100)) == 0)
    #expect(SoundLine.loudness([Float](repeating: 0.1, count: 100)) > 0.5 && SoundLine.loudness([]) == 0)
}

private let models = ProcessInfo.processInfo.environment["KELP_SPEECH"].map { URL(fileURLWithPath: $0) }

/// What one says the other hears: both engines as the app runs them.
@Test(
    .enabled(if: models != nil),
    arguments: [
        ("en", "Two of the tests fail now. Shall I fix them?"), ("ru", "Два теста теперь падают. Починить их?"),
        ("de", "Ich habe die Datei umbenannt."), ("es", "He cambiado el botón y ahora fallan dos pruebas."),
        ("ja", "ボタンの名前を変更しました。"), ("zh", "我改了按钮的名字。")
    ])
func theyUnderstandEachOther(language: String, words: String) async throws {
    let root = try #require(models), sound = OSAllocatedUnfairLock(initialState: [Float]())
    try await Mouth(in: root).say(words, in: language) { piece in sound.withLock { $0 += piece } }
    let heard = OSAllocatedUnfairLock(initialState: [Ears.Heard]())
    let ears = try Ears(language, in: root) { one in heard.withLock { $0.append(one) } }
    // Two of every three samples: good enough for a voice, whose 24 kHz have little above 8. Then a second of silence.
    let all = sound.withLock { $0 }
    let slow = (0..<all.count * 2 / 3).map { all[$0 * 3 / 2] } + [Float](repeating: 0, count: 16_000)
    for start in stride(from: 0, to: slow.count, by: 1600) {
        ears.push(Array(slow[start..<min(start + 1600, slow.count)]))
    }
    await withCheckedContinuation { done in ears.finish { done.resume() } }
    let text = heard.withLock { $0 }.reduce(into: "") { if case .said(let words, true) = $1 { $0 += words } }
    let letters = { (text: String) in text.lowercased().filter { $0.isLetter || $0.isWhitespace } }
    #expect(letters(text).trimmingCharacters(in: .whitespaces) == letters(words))
    // It tells that they are through, by how they say it: surely where the voice speaks most naturally.
    guard ["en", "ru"].contains(language) else { return }
    #expect(heard.withLock { $0 }.contains { if case .pause(let over) = $0 { over > 0.5 } else { false } })
}

/// A voice that is told to stop makes no more.
@Test(.enabled(if: models != nil)) func aVoiceStops() async throws {
    let mouth = try Mouth(in: #require(models)), made = OSAllocatedUnfairLock(initialState: 0)
    try await mouth.say(String(repeating: "This goes on and on. ", count: 30), in: "en") { piece in
        made.withLock { $0 += piece.count }
        mouth.stop()
    }
    #expect(made.withLock { $0 } < 5 * Int(Mouth.rate))
}
