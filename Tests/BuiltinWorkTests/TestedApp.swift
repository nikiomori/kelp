import Foundation
import Testing

@testable import AppTestKit
@testable import BuiltinWork
@_spi(Window) @testable import KelpKit

/// The shell and work map.
@objc(TestedApp) private final class TestedApp: NSObject, TestedFeatures {
    static let builtins = [Builtins.workbench, Builtins.appearance, Builtins.work]
}

/// Tests that touch what the process has once (UserDefaults, the extensions folder, a menu bar): one at a time.
@Suite(.serialized) @MainActor struct OneAtATime {}
