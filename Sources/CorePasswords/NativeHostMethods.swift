import Core
import Foundation

// A browser extension's app on this Mac: the app registers a helper with the browsers it knows ("native messaging"),
// and Kelp's browser has kelpd run it as they do.

/// Starts the helper registered as `name`, for the extension `caller`: `chrome-extension://<id>/`, or a Firefox
/// add-on's id. `id` is the caller's own name for this run, so what the helper says (`NativeHostEvent`) can't come
/// before the window knows whose it is. It throws when no app registered one that lets this extension in.
public struct NativeHostOpen: InternalMethod {
    public static let name = "nativeHost.open"
    public typealias Result = Done
    public var id: String, name: String, caller: String
    public init(id: String, name: String, caller: String) {
        self.id = id
        self.name = name
        self.caller = caller
    }
}

/// Sends a running helper a message, which is JSON of any kind as text. It throws once the helper has ended.
public struct NativeHostSend: InternalMethod {
    public static let name = "nativeHost.send"
    public typealias Result = Done
    public var id: String, message: String
    public init(id: String, message: String) {
        self.id = id
        self.message = message
    }
}

/// Ends a helper, once it has read what it was sent.
public struct NativeHostClose: InternalMethod {
    public static let name = "nativeHost.close"
    public typealias Result = Done
    public var id: String
    public init(id: String) { self.id = id }
}

/// What a helper said, as JSON text, sent to the window that started it. With no message, the helper has ended. A
/// helper ends with the window's connection too.
public struct NativeHostEvent: RPCEvent, Equatable {
    public static let name = "event.nativeHost"
    public var id: String, message: String?
    public init(id: String, message: String?) {
        self.id = id
        self.message = message
    }
}
