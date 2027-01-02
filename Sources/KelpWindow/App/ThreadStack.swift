import Foundation
@_spi(Window) import KelpKit

/// A thread whose stack can be read from another one, at once and with no other program's help.
struct ThreadStack: Sendable {
    private let port: thread_t
    private let top: UInt

    /// The thread this is called on.
    static func current() -> ThreadStack {
        let me = pthread_self()
        return ThreadStack(port: pthread_mach_thread_np(me), top: UInt(bitPattern: pthread_get_stackaddr_np(me)))
    }

    /// What the thread is in now, the innermost call first: a line each with the program or library, the function, and
    /// the place in the file for `atos`. Limit: a function that keeps no frame pointer isn't in it.
    func calls() -> [String] {
        let room = 1 << 20   // the innermost part of a stack deeper than this
        let copy = UnsafeMutableRawBufferPointer.allocate(byteCount: room, alignment: 16)
        defer { copy.deallocate() }
        guard let base = copy.baseAddress, let at = stopped(copying: room, to: base) else { return [] }
        var found = [at.pc], frame = at.fp
        // A frame is where the caller's frame is, then where the call returns to.
        while frame >= at.sp, frame % 8 == 0, frame - at.sp + 16 <= at.copied, found.count < 512 {
            let offset = Int(frame - at.sp)
            // The bits over 47 aren't the address's: its signature, or the mark of an async function's frame.
            let caller = copy.load(fromByteOffset: offset, as: UInt.self) & 0x7FFF_FFFF_FFFF
            found.append(copy.load(fromByteOffset: offset + 8, as: UInt.self) & 0x7FFF_FFFF_FFFF)
            guard caller > frame else { break }
            frame = caller
        }
        return found.filter { $0 != 0 }.map(Self.name)
    }

    /// Stops the thread while its registers and stack are copied. Nothing else may run in between: the thread can hold
    /// a lock (memory's, the loader's) that any more than these calls would wait for, for good.
    private func stopped(copying room: Int, to copy: UnsafeMutableRawPointer) -> (
        pc: UInt, fp: UInt, sp: UInt, copied: UInt
    )? {
        #if arch(arm64)
            var state = arm_thread_state64_t()
            let flavor = ARM_THREAD_STATE64
        #else
            var state = x86_thread_state64_t()
            let flavor = x86_THREAD_STATE64
        #endif
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: state) / MemoryLayout<natural_t>.size)
        let words = Int(count)
        return withUnsafeMutablePointer(to: &state) { state in
            state.withMemoryRebound(to: natural_t.self, capacity: words) { raw in
                guard thread_suspend(port) == KERN_SUCCESS else { return nil }
                let got = thread_get_state(port, flavor, raw, &count)
                #if arch(arm64)
                    let (pc, fp, sp) = (UInt(state.pointee.__pc), UInt(state.pointee.__fp), UInt(state.pointee.__sp))
                #else
                    let (pc, fp, sp) = (UInt(state.pointee.__rip), UInt(state.pointee.__rbp), UInt(state.pointee.__rsp))
                #endif
                let copied = got == KERN_SUCCESS && sp < top ? min(top - sp, UInt(room)) : 0
                if copied > 0, let from = UnsafeRawPointer(bitPattern: sp) { memcpy(copy, from, Int(copied)) }
                thread_resume(port)
                return copied > 0 ? (pc, fp, sp, copied) : nil
            }
        }
    }

    private static func name(_ address: UInt) -> String {
        var info = Dl_info()
        guard dladdr(UnsafeRawPointer(bitPattern: address), &info) != 0, let file = info.dli_fname else {
            return "0x" + String(address, radix: 16)
        }
        let image = (String(cString: file) as NSString).lastPathComponent
        let function = info.dli_sname.map { String(cString: $0) } ?? "?"
        return "\(image)  \(function)  +0x\(String(address - UInt(bitPattern: info.dli_fbase), radix: 16))"
    }
}
