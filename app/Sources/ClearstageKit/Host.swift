import Darwin
import Foundation

/// Facts about this machine and its processes that do not need any permission.
enum Host {
    static var bootTime: Date {
        var mib = [CTL_KERN, KERN_BOOTTIME]
        var value = timeval()
        var size = MemoryLayout<timeval>.stride
        guard sysctl(&mib, 2, &value, &size, nil, 0) == 0 else { return .distantPast }
        return date(value)
    }

    /// The kernel re-derives the boot time when the clock is adjusted, so compare loosely.
    static func isSameBoot(_ a: Date, _ b: Date) -> Bool { abs(a.timeIntervalSince(b)) < 60 }

    /// Nil when no live process has this pid.
    static func processStart(_ pid: pid_t) -> Date? {
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard pid > 0, sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0,
              info.kp_proc.p_pid == pid, Int32(info.kp_proc.p_stat) != SZOMB else { return nil }
        return date(info.kp_proc.p_starttime)
    }

    private static func date(_ t: timeval) -> Date {
        Date(timeIntervalSince1970: TimeInterval(t.tv_sec) + TimeInterval(t.tv_usec) / 1_000_000)
    }
}
