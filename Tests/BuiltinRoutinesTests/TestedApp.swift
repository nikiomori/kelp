import Foundation

@testable import AppTestKit
@testable import BuiltinRoutines
@_spi(Window) @testable import KelpKit

/// The shell and routines.
@objc(TestedApp) private final class TestedApp: NSObject, TestedFeatures {
    static let builtins = [Builtins.workbench, Builtins.appearance, Builtins.routines]
}
