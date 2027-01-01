@testable import EditorKit

extension CodeEditor {
    /// One part of every editor's look, as Settings would change it.
    static func set<T>(_ part: WritableKeyPath<Look, T>, _ value: T) {
        var look = current
        look[keyPath: part] = value
        apply(look: look)
    }
}
