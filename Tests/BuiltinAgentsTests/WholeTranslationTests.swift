import Foundation
import Testing

@testable import AppTestKit
@testable import BuiltinAgents

private func capitals(_ line: AttributedString) -> AttributedString {
    line.runs.reduce(into: AttributedString()) { whole, run in
        let words = String(line[run.range].characters)
        let code = run.inlinePresentationIntent?.contains(.code) == true
        whole += AttributedString(code ? words : words.uppercased(), attributes: run.attributes)
    }
}

/// Texts are translated whole, all about the words as it was. What can't be is left out, what needn't be stays.
@Test func textsAreTranslatedWhole() async {
    let english = "The **queue** is fixed, see `Queue.swift`.\n\n- It keeps the order", mine = ["en-US", "ru-US"]
    let russian = "Очередь починена, все тесты проходят."
    let german = "Die Warteschlange ist jetzt repariert und alle Tests laufen wieder ohne Fehler durch."
    let texts = [english, russian, german]
    let (made, lacks) = await ChatTranslation.whole(texts, by: { lines, _ in lines.map(capitals) }, mine)
    #expect(made[english] == "THE **QUEUE** IS FIXED, SEE `Queue.swift`.\n\n- IT KEEPS THE ORDER")
    #expect(made[russian] == russian && made[german] == german.uppercased() && !lacks)

    let missing = await ChatTranslation.whole(texts, by: { _, _ in throw ChatTranslation.Missing() }, mine)
    #expect(missing.made == [russian: russian, german: german] && missing.lacks)
    let odd = await ChatTranslation.whole([german], by: { _, _ in throw ChatTranslation.Missing() }, mine)
    #expect(odd.made == [german: german] && !odd.lacks, "only English is worth a download")
    let failed = await ChatTranslation.whole(texts, by: { _, _ in throw CocoaError(.fileReadUnknown) }, mine)
    #expect(failed.made == [russian: russian] && !failed.lacks)
    #expect(await ChatTranslation.whole(texts, by: { lines, _ in lines }, ["en-US"]).made.isEmpty, "read in English")

    let sentences = ChatTranslation.sentences(ChatMarkdown.blocks(english))
    let known = Dictionary(uniqueKeysWithValues: sentences.map { ($0, capitals($0)) })
    let before = await ChatTranslation.whole(
        texts, by: { _, _ in throw CocoaError(.fileReadUnknown) }, mine, known: known)
    #expect(before.made == [english: made[english], russian: russian], "translated before, on the chat's page")
    let stopped = Task {
        await ChatTranslation.whole(
            texts,
            by: { lines, _ in
                withUnsafeCurrentTask { $0?.cancel() }
                return lines.map(capitals)
            }, mine)
    }
    #expect(await stopped.value.made.count == 1)
}
