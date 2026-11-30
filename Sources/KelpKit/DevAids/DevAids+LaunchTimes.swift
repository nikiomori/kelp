import Foundation

/// KELP_LAUNCH_TIMES=1 (debug builds): prints `LAUNCH <step> <ms>` at each step of a launch, in milliseconds since the
/// process started (the kernel's start time, so loading the binary counts too).
func launchMark(_ step: String) {
    #if DEBUG
        guard ProcessInfo.processInfo.environment["KELP_LAUNCH_TIMES"] != nil else { return }
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return }
        let start = info.kp_proc.p_un.__p_starttime
        let started = Double(start.tv_sec) + Double(start.tv_usec) / 1e6
        print("LAUNCH \(step) \(Int((Date().timeIntervalSince1970 - started) * 1000))")
        fflush(stdout)
    #endif
}
