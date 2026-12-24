import Core
import Foundation
import os

/// How many tokens a model takes, from the list of models an agent keeps, for one whose chat says only how many it
/// used. A model that isn't in the list (the person's own server's) has none.
enum ModelWindows {
    /// By "provider/model".
    private static let read = StatMemo<[String: Int]>()

    /// Pi's list: its models by provider, in an array.
    static func pi(
        _ provider: String, _ model: String,
        in file: URL = AgentHome.root("pi").appendingPathComponent("models-store.json")
    ) -> Int? {
        struct Provider: Decodable {
            struct Model: Decodable { var id: String, contextWindow: Int? }
            var models: [Model]
        }
        return window(provider, model, in: file) { (all: [String: Provider]) in
            all.mapValues { $0.models.map { ($0.id, $0.contextWindow) } }
        }
    }

    /// Kilo's and OpenCode 1's: the list of models.dev, which each keeps in its own cache folder.
    static func modelsDev(_ provider: String, _ model: String, in file: URL) -> Int? {
        struct Provider: Decodable {
            struct Model: Decodable {
                struct Limit: Decodable { var context: Int? }
                var limit: Limit?
            }
            var models: [String: Model]
        }
        return window(provider, model, in: file) { (all: [String: Provider]) in
            all.mapValues { $0.models.map { ($0.key, $0.value.limit?.context) } }
        }
    }

    /// The folder agents keep their caches in.
    static let caches = URL(
        fileURLWithPath: ProcessInfo.processInfo.environment["XDG_CACHE_HOME"] ?? NSHomeDirectory() + "/.cache")

    /// The list that goes with the database of an agent's chats: "kilo.db" and ~/.cache/kilo/models.json.
    /// Limit: OpenCode 2 keeps its list packed in its database, for itself, and it isn't read.
    static func cache(for db: URL, in caches: URL) -> URL {
        caches.appendingPathComponent(db.deletingPathExtension().lastPathComponent + "/models.json")
    }

    private static func window<List: Decodable>(
        _ provider: String, _ model: String, in file: URL, _ models: (List) -> [String: [(String, Int?)]]
    ) -> Int? {
        read.value(file.path) {
            guard let data = Data(contentsIfAny: file),
                let list = Logger.kelp("usage").attempt(
                    "reading \(file.path)", { try JSONDecoder().decode(List.self, from: data) })
            else { return [:] }
            let all = models(list).flatMap { provider, models in models.map { (provider + "/" + $0.0, $0.1 ?? 0) } }
            return Dictionary(all) { first, _ in first }.filter { $0.value > 0 }
        }[provider + "/" + model]
    }
}
