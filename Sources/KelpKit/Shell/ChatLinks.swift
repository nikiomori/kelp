import AppKit
import Core
import DesignKit

/// The chat Copy Link put on the clipboard, while the clipboard still holds it (`change`). Only this gives a chat away,
/// never the text of a link, which any page, file or agent can write.
struct CopiedChat {
    var id: String, change: Int
}

/// Giving a chat to another: Copy Link on the one, and the paste into the other that lets its agent read it.
extension AgentActions {
    @_spi(Window) public func copyLink(_ sid: String) {
        guard let chat = app.session(sid) else { return }
        copyText(ChatLink.text(title: chat.displayTitle, id: sid))
        app.workbench.copiedChat = CopiedChat(id: sid, change: NSPasteboard.general.changeCount)
    }

    /// Call as the clipboard is pasted into `reader`: a chat copied by its link becomes readable there.
    package func giveCopiedChat(to reader: String) async {
        guard let copied = app.workbench.copiedChat, copied.change == NSPasteboard.general.changeCount,
            let chat = app.sessions.first(where: { $0.goes(by: copied.id) }), chat.id != reader
        else { return }
        await app.call(SessionGive(id: chat.id, to: reader))
    }

    /// The chat a `kelp://session/` link names; nil for any other text, and for a chat that's gone.
    package func chat(linked link: String) -> Session? {
        guard let target = ChatLink.target(link) else { return nil }
        let found = app.sessions.filter { $0.goes(by: target) }
        return found.count == 1 ? found[0] : nil
    }
}
