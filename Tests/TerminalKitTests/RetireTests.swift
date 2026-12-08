import AppKit
import GhosttyKit
import TestSupport
import Testing

@testable import TerminalKit

/// A terminal closed after its program ended, its reader still behind it: a busy Mac can leave the reader unrun for a
/// while, so neither the exit nor a quiet moment says it's done. Here the reader is held while the program prints more
/// titles than the mailbox holds and ends, and let go only after 2 s of quiet has freed the surface: the reader then
/// posts into a mailbox nothing empties while the free waits for it (as on CI, where the app stopped for good).
@Test @MainActor func closingATerminalWithItsReaderBehindLeavesTheAppRunning() async throws {
    try await takeTerminal()
    defer { terminalTaken = false }
    let finished = DispatchSemaphore(value: 0)
    defer { finished.signal() }
    Thread.detachNewThread {
        if finished.wait(timeout: .now() + 45 * testSlowness) == .timedOut {
            fatalError("closing a terminal held the main thread")
        }
    }
    let dir = tmp().appendingPathComponent("kelp-behind-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    // 80 titles, 960 bytes: one write the pty takes whole (about 1 KB at its speed), so the program can end while they
    // wait in Ghostty's buffers for the reader; a session leader's exit waits until its output has been read.
    try String(repeating: "\u{1b}]0;a title\u{07}", count: 80).write(
        to: dir.appendingPathComponent("titles"), atomically: true, encoding: .utf8)
    try "echo READY; while [ ! -e go ]; do sleep 0.05; done; cat titles".write(
        to: dir.appendingPathComponent("titles.sh"), atomically: true, encoding: .utf8)
    var v: GhosttyTerminalView? = GhosttyTerminalView(command: "/bin/sh titles.sh", cwd: dir.path)
    let surface = try #require(v?.surface)
    let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 300), styleMask: [.titled], backing: .buffered, defer: false
    )
    w.contentView = NSView(frame: w.contentLayoutRect)
    try w.contentView?.addSubview(#require(v))
    w.orderFront(nil)
    defer { w.orderOut(nil) }
    #expect(try await waitFor(15) { v?.visibleText.contains("READY") == true })   // idle: the reader waits for output
    // Its own reader only: another's, stopped mid-parse, could hold a lock this one's run needs. Other terminals start
    // and retire while this waits (the Secure Input tests don't take turns), so it waits until its reader, there since
    // READY, is the only one.
    var only: [pthread_t] = []
    try #require(
        await waitFor(30) {
            only = readers()
            return only.count == 1
        })
    let held = pthread_mach_thread_np(only[0])
    thread_suspend(held)
    FileManager.default.createFile(atPath: dir.appendingPathComponent("go").path, contents: nil)
    #expect(try await waitFor(15) { ghostty_surface_process_exited(surface) })
    autoreleasepool {
        v?.removeFromSuperview()
        v = nil
    }
    // Let go once 2 s of quiet has freed it: from a thread of its own, as the free holds this one.
    DispatchQueue.global().asyncAfter(deadline: .now() + 3) { thread_resume(held) }
    #expect(try await waitFor(15) { GhosttyRuntime.shared.retiring == 0 })
}

/// Ghostty's readers, the threads that parse what programs print.
private func readers() -> [pthread_t] {
    var threads: thread_act_array_t?
    var count: mach_msg_type_number_t = 0
    guard task_threads(mach_task_self_, &threads, &count) == KERN_SUCCESS, let threads else { return [] }
    defer {
        for index in 0..<Int(count) { mach_port_deallocate(mach_task_self_, threads[index]) }
        vm_deallocate(
            mach_task_self_, vm_address_t(UInt(bitPattern: threads)),
            vm_size_t(Int(count) * MemoryLayout<thread_act_t>.stride))
    }
    return (0..<Int(count)).compactMap { index in
        guard let thread = pthread_from_mach_thread_np(threads[index]) else { return nil }
        var name = [CChar](repeating: 0, count: 64)
        pthread_getname_np(thread, &name, name.count)
        return strcmp(name, "io-reader") == 0 ? thread : nil
    }
}
