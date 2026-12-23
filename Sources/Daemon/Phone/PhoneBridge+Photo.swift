import Core
import Foundation

// MARK: - A photo from the phone

extension PhoneBridge {
    /// A photo on its way from a phone, in parts: a call is at most `PhoneHTTP.bodyLimit` (the relay's limit too).
    struct Photo {
        var upload: String, agent: String, data = Data(), next = 0
    }
    /// The most a photo may be. The page sends a JPEG of at most 2048 pixels a side, well under it.
    static let photoLimit = 12 << 20

    /// Takes part `part` of `parts` of the photo `upload` for `session`. The parts come one after another; the last one
    /// saves the photo. With `keep` it answers with the words that name the photo in a message, which the page then
    /// sends with yours. Without (an older page) it types the path into the agent, as Kelp's own paste does.
    func photo(_ sent: JSONValue?, from device: String, to session: Session) async -> Reply {
        guard let upload = sent?["upload"]?.string, let part = sent?["part"]?.int, let parts = sent?["parts"]?.int,
            let data = sent?["data"]?.string.flatMap({ Data(base64URL: $0) }), (0..<parts).contains(part)
        else { return .failed(400, "Send {\"upload\", \"part\", \"parts\", \"data\"}.") }
        // Limit: the photo is kept on this Mac, where an agent in an SSH project can't open it; it goes to the host
        // once Kelp copies a paste there.
        guard conversations.host(of: session) == nil else {
            return .failed(409, "A photo reaches only agents on this Mac, not on a server.")
        }
        if part == 0 { photos[device] = Photo(upload: upload, agent: session.id) }
        guard var photo = photos[device], photo.upload == upload, photo.agent == session.id, photo.next == part,
            photo.data.count + data.count <= Self.photoLimit
        else {
            photos[device] = nil
            return .failed(400, "The photo didn't arrive whole. Try again.")
        }
        photo.data += data
        photo.next += 1
        guard part == parts - 1 else {
            photos[device] = photo
            return Reply(status: 204)
        }
        photos[device] = nil
        guard photo.data.starts(with: [0xFF, 0xD8, 0xFF]) else { return .failed(400, "Not a JPEG photo.") }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("kelp-\(UUID().uuidString.prefix(8)).jpg")
        do {
            try photo.data.write(to: url)
            if sent?["keep"]?.bool == true {
                // As Kelp's own chat names a file: Claude Code looks at the picture behind "@".
                let name = (session.agent == Session.claudeAgent ? "@" : "") + url.path
                return Reply(status: 200, body: .object(["name": .string(name)]))
            }
            // As a paste where the program takes pastes, so Claude Code attaches the picture and a leading "/" is
            // text. Typed straight to the program, not as the user's keys, so the phone's next reply sends it along.
            let path = ShellQuote.escapedPath(url.path) + " "
            let text = live[session.id]?.takesPastes == true ? "\u{1B}[200~" + path + "\u{1B}[201~" : path
            _ = try await call(SessionWrite(id: session.id, text: text))
        } catch { return .failed(error) }
        return Reply(status: 204)
    }
}
