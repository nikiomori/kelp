import Foundation

@testable import AppTestKit
@testable import BuiltinMachines
@testable import KelpKit

/// The shell and machines.
@objc(TestedApp) private final class TestedApp: NSObject, TestedFeatures {
    static let builtins = [Builtins.workbench, Builtins.appearance, Builtins.machines]
}
