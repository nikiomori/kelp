import Core
import Observation

/// A session by itself (`AppModel.session(_:)`), nil while the list has none of that id.
@MainActor @Observable
final class OneSession {
    var now: Session?
    init(_ now: Session?) { self.now = now }
}
