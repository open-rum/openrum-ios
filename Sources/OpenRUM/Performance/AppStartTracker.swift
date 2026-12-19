import Darwin
import Foundation
import OpenRUMCore

final class AppStartTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var coldStartReported = false
    private var warmStartBegin: Date?

    func recordColdStartIfNeeded(client: OpenRUMClient, now: Date = Date()) {
        lock.lock()
        guard !coldStartReported else {
            lock.unlock()
            return
        }
        coldStartReported = true
        lock.unlock()

        guard let start = Self.processStartDate() else { return }
        let elapsedMs = now.timeIntervalSince(start) * 1000.0
        // Guard against prewarmed iOS processes (> 60s before app launch).
        guard elapsedMs > 0 && elapsedMs < 60_000 else { return }
        client.captureMobileVital(name: .appStartCold, value: elapsedMs, timestamp: now)
    }

    func markWarmStartBegin(now: Date = Date()) {
        lock.lock()
        warmStartBegin = now
        lock.unlock()
    }

    func finishWarmStartIfNeeded(client: OpenRUMClient, now: Date = Date()) {
        lock.lock()
        let begin = warmStartBegin
        warmStartBegin = nil
        lock.unlock()

        guard let begin = begin else { return }
        let elapsedMs = now.timeIntervalSince(begin) * 1000.0
        guard elapsedMs > 0 && elapsedMs < 30_000 else { return }
        client.captureMobileVital(name: .appStartWarm, value: elapsedMs, timestamp: now)
    }

    static func processStartDate() -> Date? {
        var info = kinfo_proc()
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        var size = MemoryLayout<kinfo_proc>.stride
        let status = sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0)
        guard status == 0 else { return nil }
        let tv = info.kp_proc.p_starttime
        let seconds = TimeInterval(tv.tv_sec) + TimeInterval(tv.tv_usec) / 1_000_000.0
        return Date(timeIntervalSince1970: seconds)
    }
}
