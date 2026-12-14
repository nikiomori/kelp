import AppKit
import Core
import DesignKit
import KelpKit

// The pages of the chat in front (`Workbench.agentInFront`, which stays while one of them is open): in full ink, while
// the rest of the list goes grey.
extension ArtifactsPanel {
    /// The pages among `items` that `chat` made, edited, read or answered on. Nil when there are none, and then the
    /// list looks as it does with no chat.
    nonisolated static func used(_ items: [ArtifactItem], by chat: Session?) -> Set<String>? {
        guard let chat else { return nil }
        let touched = Set(chat.pages ?? [])
        let used = items.filter { $0.session == chat.id || touched.contains($0.target) }.map(\.target)
        return used.isEmpty ? nil : Set(used)
    }

    /// Repaints the rows when another chat comes in front, the chat uses another page, or the theme changes.
    func followChat() {
        track(owner: self) { [app] in
            let chat = app.workbench.agentInFront
            return Values(chat?.id, chat?.pages, SidebarInk.of(app))
        } changed: { [weak self] _ in
            self?.paint(written: true)
        }
    }

    /// How loud the row is. A row stands for every page of its title. The open page and one an agent works on now are
    /// never grey.
    func look(_ row: Int) -> ArtifactCell.Look {
        guard let used = Self.used(items, by: app.workbench.agentInFront), let (item, earlier) = item(at: row) else {
            return .plain
        }
        let loud =
            ([item] + earlier).contains { used.contains($0.target) } || table.isRowSelected(row)
            || !PageAgents.on(item.target, app).isEmpty || ArtifactActions.writing(item, app)
        return loud ? .used : .quiet
    }

    /// Colours the rows that stand. When the workspace changes, its chat is in front before its pages are listed, and
    /// the old rows stay as they are until then.
    func paint(written: Bool) {
        guard listed == app.workbench.workspaceId else { return }
        let ink = SidebarInk.of(app)
        table.enumerateAvailableRowViews { view, row in
            (view.view(atColumn: 0) as? ArtifactCell)?.show(look(row), ink, written: written)
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) { paint(written: false) }
}
