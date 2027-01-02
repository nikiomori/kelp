import Foundation
import Testing

@testable import AppTestKit
@testable import BuiltinDatabases
@_spi(Window) @testable import KelpKit

/// The shell and databases.
@objc(TestedApp) private final class TestedApp: NSObject, TestedFeatures {
    static let builtins = [Builtins.workbench, Builtins.appearance, Builtins.databases]
}

/// Tests that touch what the process has once (UserDefaults, the extensions folder, a menu bar): one at a time.
@Suite(.serialized) @MainActor struct OneAtATime {}
/// Tests whose views are handed an app of their own (each `AppRig` makes one): they run alongside the rest.
@MainActor struct AppOfItsOwn {}
