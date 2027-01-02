import AppKit
import ServiceManagement
import Testing

@testable import AppTestKit
@_spi(Window) @testable import KelpKit

/// A stand-in for macOS's login items, so a test never registers the app it runs in. Turned on, it is `turnedOn`:
/// enabled, or waiting for approval in Login Items.
private final class StandIn: @unchecked Sendable {
    var status = SMAppService.Status.notRegistered, turnedOn = SMAppService.Status.enabled
    var refuses = false, asked: [Bool] = []
    var service: LoginItem.Service {
        LoginItem.Service(
            status: { self.status },
            set: { on in
                self.asked.append(on)
                if self.refuses { throw CocoaError(.featureUnsupported) }
                self.status = on ? self.turnedOn : .notRegistered
            })
    }
}

/// Open Kelp at login is off until turned on, and turns off again. When macOS waits for approval in Login Items, the
/// switch stays on (and the row says it waits). When macOS refuses, it stays as it was and a banner says so. The
/// cases share `LoginItem.service`, so they run one after the other.
@MainActor
@Test(
    .serialized,
    arguments: [
        (false, SMAppService.Status.enabled, [true, false]), (false, .requiresApproval, [true, false]),
        (true, .enabled, [false, false])
    ])
func openKelpAtLoginIsOffUntilTurnedOn(refuses: Bool, turnedOn: SMAppService.Status, after: [Bool]) async {
    _ = NSApplication.shared
    let standIn = StandIn(), real = LoginItem.service
    defer { LoginItem.service = real }
    LoginItem.service = standIn.service
    standIn.refuses = refuses
    standIn.turnedOn = turnedOn
    #expect(await LoginItem.status.isOn == false)
    let on = await LoginItem.set(true)
    #expect(on.isOn == after[0] && (on == .requiresApproval) == (turnedOn == .requiresApproval && !refuses))
    #expect(await LoginItem.set(false).isOn == after[1])
    #expect(standIn.asked == [true, false])
}
