import Core
import Foundation
import Testing

/// The first of the Mac's languages that isn't English, without its region.
@Test(
    arguments: [
        ([], nil), (["en-US"], nil), (["en-US", "ru-US"], "ru"), (["ru-RU", "en-GB"], "ru"),
        (["en", "zh-Hans-CN"], "zh-Hans")
    ] as [([String], String?)])
func aChatIsReadInALanguageBesideEnglish(mine: [String], to: String?) {
    #expect(
        ChatLanguage.reading(mine)?.maximalIdentifier
            == to.map { Locale.Language(identifier: $0).maximalIdentifier })
}

/// A chat's own switch, then where the switch was last put, for chats started since.
@Test(
    arguments: [
        (nil, nil, false), (.object(["a": true]), nil, true), (.object(["b": true]), nil, false),
        (nil, .object(["on": true, "since": 99]), true), (nil, .object(["on": true, "since": 101]), false),
        (nil, .object(["on": false, "since": 99]), false),
        (.object(["a": true]), .object(["on": false, "since": 99]), true)
    ] as [(JSONValue?, JSONValue?, Bool)])
func aChatShowsInTheReadersLanguage(chats: JSONValue?, new: JSONValue?, shows: Bool) {
    let started = Date(timeIntervalSince1970: 100)
    #expect(ChatLanguage.translates("a", started: started, chats: chats, new: new) == shows)
}
