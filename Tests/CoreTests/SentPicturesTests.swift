import Core
import Foundation
import Testing

/// A message begins with the pictures sent with it, each a file there is: "{}" is the folder they are in.
@Test(
    arguments: [
        ("{}/a.png Look", ["{}/a.png"], "Look"), (#"{}/b\ c.JPG "#, ["{}/b c.JPG"], ""),
        (#"@"{}/b c.JPG" @{}/a.png Look at {}/a.png"#, ["{}/b c.JPG", "{}/a.png"], "Look at {}/a.png"),
        // A photo goes as a copy made on this Mac, so one that is only on a server stays words.
        ("{}/photo.HEIC {}/a.png Look", ["{}/photo.HEIC", "{}/a.png"], "Look"),
        ("/tmp/kelp-501/paste/x.heic Look", [], "/tmp/kelp-501/paste/x.heic Look"),
        ("{}/a.png\n\nLook", ["{}/a.png"], "Look"), ("{}/notes.txt {}/a.png Look", [], "{}/notes.txt {}/a.png Look"),
        ("/logo.png doesn't load", [], "/logo.png doesn't load"), ("{}/a.pngx Look", [], "{}/a.pngx Look"),
        ("/tmp/kelp-501/paste/a.png Look", ["/tmp/kelp-501/paste/a.png"], "Look"), ("Look", [], "Look"),
        // A Mac with a 12-hour clock puts a narrow space before AM, which nothing escapes.
        ("{}/at\\ 9.41\u{202F}AM.png Look", ["{}/at 9.41\u{202F}AM.png"], "Look"),
        ("@\"{}/at 9.41\u{202F}AM.png\" Look", ["{}/at 9.41\u{202F}AM.png"], "Look")
    ] as [(String, [String], String)])
func aMessageBeginsWithItsPictures(message: String, files: [String], words: String) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for name in ["a.png", "b c.JPG", "photo.HEIC", "notes.txt", "at 9.41\u{202F}AM.png"] {
        try Data().write(to: folder.appendingPathComponent(name))
    }
    func at(_ text: String) -> String { text.replacingOccurrences(of: "{}", with: folder.path) }
    let sent = SentPictures(at(message))
    #expect(sent.files == files.map(at) && sent.words == at(words))
}
