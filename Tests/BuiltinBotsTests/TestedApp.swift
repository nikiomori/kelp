import Foundation
import Testing

@testable import AppTestKit
@testable import BuiltinBots
@_spi(Window) @testable import KelpKit

/// The shell and bots.
@objc(TestedApp) private final class TestedApp: NSObject, TestedFeatures {
    static let builtins = [Builtins.workbench, Builtins.appearance, Builtins.bots]
}

/// Tests that touch what the process has once (UserDefaults, the extensions folder, a menu bar): one at a time.
@Suite(.serialized) @MainActor struct OneAtATime {}
