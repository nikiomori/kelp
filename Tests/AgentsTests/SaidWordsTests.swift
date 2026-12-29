import Testing

@testable import Agents

/// What the file has of a turn's words isn't left to show, whatever space is between them.
@Test(
    arguments: [
        (["One.Two."], "One.\n\nTwo.", []), (["One.Two."], "One.", ["One.Two."]),   // two texts of one message
        (["One.\nTwo.", "Three."], "One. Two.", ["Three."])
    ] as [([String], String, [String])])
func whatTheFileHasIsntLeftToShow(said: [String], written: String, left: [String]) {
    #expect(SaidWords.left(of: said, in: written, drawn: false, over: false) == left)
}

/// A paragraph is whole once another begins, and together they are the text again.
@Test(
    arguments: [
        ("", [""]),
        ("One.\n\nTwo.\nMore\n\nThree", ["One.", "Two.\nMore", "Three"]),
        ("One.\n\n\n\nTwo.", ["One.\n\n", "Two."]),
        // A block of code is one, also while it is written.
        ("Look:\n\n```swift\na\n\nb\n```\n\nDone.", ["Look:", "```swift\na\n\nb\n```", "Done."]),
        ("Look:\n\n~~~\na\n\nb", ["Look:", "~~~\na\n\nb"]),
        // An item has what is indented under it.
        ("1. Open it\n\n   and wait\n\n2. Close it", ["1. Open it\n\n   and wait", "2. Close it"])
    ])
func aParagraphIsWholeOnceAnotherBegins(text: String, paragraphs: [String]) {
    #expect(SaidWords.paragraphs(text) == paragraphs)
    #expect(paragraphs.joined(separator: "\n\n") == text)
}
