import Core

/// Who `gh` is signed in as, which says whose PRs are "yours" and whose review is asked for. It is asked once a run.
@MainActor
package enum Viewer {
    /// As last asked; nil until then, or when not signed in.
    package private(set) static var login: String?
    package static func get(_ app: AppModel) async -> String? {
        if let login { return login }
        // When not signed in, it's asked again next time, and the list says why.
        login = await app.quiet(GitHubStatus())?.user
        return login
    }
}
