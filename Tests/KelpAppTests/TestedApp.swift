import Foundation
import Testing

@testable import AppTestKit
@testable import KelpApp
@_spi(Window) @testable import KelpKit

/// Every feature, as Kelp has: for what only shows with several of them, or the whole window.
@objc(TestedApp) private final class TestedApp: NSObject, TestedFeatures {
    static let builtins = Builtins.all
}

/// Tests that touch what the process has once (UserDefaults, the extensions folder, a menu bar): one at a time.
@Suite(.serialized) @MainActor struct OneAtATime {}
/// Tests whose views are handed an app of their own (each `AppRig` makes one): they run alongside the rest.
@MainActor struct AppOfItsOwn {}
