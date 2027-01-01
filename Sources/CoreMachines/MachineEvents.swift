import Core
import Foundation

public struct MachinesEvent: RPCEvent, Equatable {
    public static let name = "event.machines"
    public var machines: [VMInfo]
    public init(machines: [VMInfo]) { self.machines = machines }
}

/// What runs in a machine. nil while the machine isn't running.
public struct MachineEvent: RPCEvent, Equatable {
    public static let name = "event.machine"
    public var name: String, detail: VMDetail?
    public init(name: String, detail: VMDetail?) {
        self.name = name
        self.detail = detail
    }
}
