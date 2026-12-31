import Core
import Foundation
import Testing

@testable import AgentData

// The chats of the agents that keep them all in one database, listed for ⌘P without their agents'.

private func listed(_ chats: [ListedChat]) -> [String] {
    chats.map { "\($0.file.fragment ?? "-") \($0.folder) \($0.title) \(Int($0.at.timeIntervalSince1970))" }
}

@Test(arguments: ["session_v2", "session"])
func openCodesChatsAreListed(table: String) throws {
    let db = try chatDatabase(
        "opencode.db",
        """
        CREATE TABLE \(table) (id TEXT, parent_id TEXT, directory TEXT, title TEXT, time_updated INTEGER);
        INSERT INTO \(table) VALUES ('ses_1', NULL, '/p', 'Upload queue', 5000), ('ses_2', 'ses_1', '/p', 'Its', 6000);
        """)
    #expect(listed(OpenCodeChat.chats(in: db)) == ["ses_1 /p Upload queue 5"])
}

@Test func hermesChatsAreListed() throws {
    let db = try chatDatabase(
        "state.db",
        """
        CREATE TABLE sessions (id TEXT, source TEXT, cwd TEXT, title TEXT, last_activity_at REAL);
        INSERT INTO sessions VALUES ('a_1', 'cli', '/p', NULL, 7.5), ('a_2', 'telegram', '/p', 'Phone', 8);
        """)
    #expect(listed(HermesChat.chats(in: db)) == ["a_1 /p  7"])
}

@Test func crushsChatsAreListedByProject() throws {
    let id = "0b5cf1c0-7c1a-4c63-9a4e-0a5f6d1f2a3b"
    let db = try chatDatabase(
        "crush.db",
        """
        CREATE TABLE sessions (id TEXT, parent_session_id TEXT, title TEXT, updated_at INTEGER);
        INSERT INTO sessions VALUES ('\(id)', NULL, 'Retry delays', 9), ('\(id)$$c1', '\(id)', 'Its', 9);
        """)
    let root = db.deletingLastPathComponent()
    let list = ["projects": [["path": "/p", "data_dir": root.path], ["path": "/gone", "data_dir": "/gone/.crush"]]]
    try JSONSerialization.data(withJSONObject: list).write(to: root.appendingPathComponent("projects.json"))
    #expect(listed(CrushChat.chats(root: root)) == ["\(id) /p Retry delays 9"])
}
