import Core
import Foundation
import TestSupport
import Testing

@testable import AppTestKit
@_spi(Window) @testable import KelpKit

extension OneAtATime {
    /// What `kelp ext reload` reads back: each load of the extensions is counted, and an extension that runs commands
    /// and was never allowed is published as waiting.
    @Test func aReloadIsCountedAndAnExtensionNeverAllowedWaits() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let folder = ExtensionRegistry.userDir.appendingPathComponent("t-wait-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try #"{"id":"t.wait","name":"W","contributes":{"commands":[{"title":"Hi","run":"./hi.sh"}]}}"#.write(
            to: folder.appendingPathComponent("extension.json"), atomically: true, encoding: .utf8)
        try "echo hi".write(to: folder.appendingPathComponent("hi.sh"), atomically: true, encoding: .utf8)
        rig.app.connected = true
        await rig.app.uiState.load()
        let reg = rig.app.extensions
        reg.asked.insert(ExtensionFiles.extensionDigest(folder))   // no question 3 s later, which would wait for a click
        reg.reload()
        let loads = reg.revision
        #expect(
            try await waitFor {
                let shown = try await rig.client.call(UIStateGet())
                return shown.extensionLoads == loads && shown.extensions?.first { $0.id == "t.wait" }?.waiting == true
            })
        let git = try await rig.client.call(UIStateGet()).extensions?.first { $0.builtin }
        #expect(git != nil && git?.waiting == nil)
    }
}
