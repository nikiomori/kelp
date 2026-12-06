import AppKit
import Testing

@testable import KelpKit

/// A stand-in for macOS's login items, so a test never registers the app it runs in.
private final class StandIn: @unchecked Sendable {
    var on = false, refuses = false, asked: [Bool] = []
    var service: LoginItem.Service {
        LoginItem.Service(
            isOn: { self.on },
            set: { on in
                self.asked.append(on)
                if self.refuses { throw CocoaError(.featureUnsupported) }
                self.on = on
            })
    }
}

/// Open Kelp at login is off until turned on, and turns off again. When macOS refuses, it stays as it was and a banner
/// says so. The cases share `LoginItem.service`, so they run one after the other.
@MainActor @Test(.serialized, arguments: [(false, [true, false]), (true, [false, false])])
func openKelpAtLoginIsOffUntilTurnedOn(refuses: Bool, after: [Bool]) async {
    _ = NSApplication.shared
    let standIn = StandIn(), real = LoginItem.service
    defer { LoginItem.service = real }
    LoginItem.service = standIn.service
    standIn.refuses = refuses
    #expect(await LoginItem.isOn == false)
    #expect(await LoginItem.set(true) == after[0])
    #expect(await LoginItem.set(false) == after[1])
    #expect(standIn.asked == [true, false])
}
