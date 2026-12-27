import Core
import Foundation
import SQLite3

/// What OpenBot keeps of the user's bots, all in one database: a row per bot in `projection_agents`, with the thread
/// its chat is. Only bots whose Local scripts switch is on in OpenBot are read; of the others, their names.
public enum OpenBot {
    static let file = "openbot.db", defaults = "openbot-agent-defaults-v1.json"
    /// OpenBot's data folder.
    public static var root: URL {
        ProcessInfo.processInfo.environment["KELP_OPENBOT"].map { URL(fileURLWithPath: $0) }
            ?? URL.applicationSupportDirectory.appendingPathComponent("OpenBot")
    }

    /// One bot and what it does now.
    public struct Look: Sendable, Equatable {
        public var bot: Bot
        /// Its chat (`OpenBotChat`), and the folder it works in.
        public var chat: URL, folder: String?
        /// A turn runs in its chat, or a message waits for one. What only a job waits for is that job's.
        public var works = false
        /// The turn that runs is this one's, and so is what the bot asks to go on with it.
        public var holds = false
        /// The last turn that ended in its chat.
        public var last: Turn?
        /// Its last answer was looked at in OpenBot.
        public var seen = false
        /// What agents asked of it, each a look of its own at the same bot, and the session such a job is.
        public var jobs: [Look] = [], job: String?
    }
    /// What an agent asked of a bot: the session it is in Kelp, and the ids of the messages sent for it, oldest first
    /// (`projection_deliveries`).
    public struct Job: Codable, Sendable, Equatable {
        public var session: String, bot: String, sent: [String] = []
        /// Its chat is closed, so nobody waits for what comes of it.
        public var over: Bool?
        public init(session: String, bot: String, sent: [String] = []) {
            self.session = session
            self.bot = bot
            self.sent = sent
        }
    }
    public struct Turn: Sendable, Equatable {
        public var id: String
        /// What it said at the end, and why it failed. Neither: it was stopped, or a routine had nothing to report.
        public var answer: String?, failure: String?
    }

    /// Changes whenever something in the database does, or the switch for all bots.
    public static func version(of root: URL) -> String {
        [file, file + "-wal", defaults].map { name in
            var info = stat()
            guard stat(root.appendingPathComponent(name).path, &info) == 0 else { return "" }
            return "\(info.st_size) \(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)"
        }.joined(separator: " ")
    }

    /// The bots in OpenBot's order: those a local program may talk to, and those it may not (yet).
    public struct Found: Sendable, Equatable {
        public var looks: [Look] = [], others: [Bot] = []
        /// One of them works, whichever.
        public var busy = false
    }

    /// The bots, with what `jobs` came to: none without OpenBot. nil when its files can't be read.
    public static func found(in root: URL, jobs: [Job] = []) -> Found? {
        let db = root.appendingPathComponent(file)
        guard FileManager.default.fileExists(atPath: db.path) else { return Found() }
        let kept = FileManager.default.contents(atPath: root.appendingPathComponent(defaults).path)
        // Never changed there, it has no file. One that is no JSON says nothing of who may.
        guard let own = JSONL.object(kept ?? Data("{}".utf8)) else { return nil }
        let all = own["allowAutomation"] as? Bool ?? false
        return AgentDatabases.copied(db) { copy in
            var looks: [Look] = [], others: [Bot] = [], busy = false
            let given = OpenBotChat.list(jobs.flatMap(\.sent)), theirs = OpenBotChat.turns(only: given)
            let sql = """
                SELECT a.agent_json, a.thread_id, t.active_turn_id IS NOT NULL AND t.active_turn_id NOT IN \(theirs),
                 EXISTS (SELECT 1 FROM projection_deliveries
                  WHERE recipient_agent_id = a.agent_id AND delivery_id NOT IN \(given)
                   AND status IN \(OpenBotChat.going)),
                 (SELECT json_group_array(json_object('id', routine_id, 'name', name)) FROM projection_agent_routines
                  WHERE agent_id = a.agent_id)
                FROM projection_agents a LEFT JOIN projection_threads t ON t.thread_id = a.thread_id
                ORDER BY a.sort_order, a.agent_id
                """
            let read = AgentDatabases.query(copy, sql) { st in
                guard let own = JSONL.object(AgentDatabases.blob(st, 0)), own["hiddenAt"] == nil,
                    let id = own["id"] as? String, let name = own["name"] as? String
                else { return }
                let holds = AgentDatabases.int(st, 2) == 1, works = holds || AgentDatabases.int(st, 3) == 1
                busy = busy || works
                guard own["allowAutomation"] as? Bool ?? all else {
                    return others.append(Bot(id: id, name: name, color: color(own)))
                }
                guard let chat = OpenBotChat.url(AgentDatabases.text(st, 1), in: db) else { return }
                let routines = JSONL.object(Data(#"{"all":\#(AgentDatabases.text(st, 4))}"#.utf8))?["all"]
                var bot = Bot(id: id, name: name, title: own["title"] as? String, color: color(own))
                bot.model = own["model"] as? String
                bot.routines = (routines as? [[String: String]] ?? []).compactMap { one in
                    one["id"].flatMap { id in one["name"].map { .init(id: id, name: $0) } }
                }
                looks.append(
                    Look(
                        bot: bot, chat: chat, folder: own["workspacePath"] as? String,
                        works: works, holds: holds))
            }
            guard read else { return nil }
            for index in looks.indices {
                (looks[index].last, looks[index].seen) = OpenBotChat.last(looks[index].chat, but: theirs, in: copy)
                looks[index].jobs = jobs.filter { $0.bot == looks[index].bot.id && $0.over != true }.map {
                    OpenBotChat.look(at: $0, of: looks[index], in: copy)
                }
            }
            return Found(looks: looks, others: others, busy: busy)
        } ?? nil
    }

    /// The color a bot has in OpenBot: its own, or one of its hue.
    private static func color(_ own: [String: Any]) -> String? {
        if let color = own["avatarColor"] as? String { return color }
        guard let hue = (own["avatarHue"] as? NSNumber)?.doubleValue else { return nil }
        // HSL with a saturation of 0.45 and a lightness of 0.5, dark enough for a white letter.
        let parts = [0.0, 8, 4].map { shift -> Int in
            let place = (shift + hue / 30).truncatingRemainder(dividingBy: 12)
            return Int((0.5 - 0.225 * max(-1, min(place - 3, 9 - place, 1))) * 255)
        }
        return String(format: "#%02x%02x%02x", parts[0], parts[1], parts[2])
    }
}
