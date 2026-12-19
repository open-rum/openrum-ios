import Darwin
import Foundation
import OpenRUMCore

final class AppHangWatchdog: @unchecked Sendable {
    private let thresholdSeconds: TimeInterval
    private weak var client: OpenRUMClient?
    private let queue = DispatchQueue(label: "dev.openrum.watchdog", qos: .utility)
    private let lock = NSLock()
    private var timer: DispatchSourceTimer?
    private var paused: Bool = false
    private var lastReportedHangAt: Date = .distantPast

    init(thresholdSeconds: TimeInterval, client: OpenRUMClient) {
        self.thresholdSeconds = max(1.0, thresholdSeconds)
        self.client = client
    }

    func start() {
        lock.lock()
        defer { lock.unlock() }
        guard timer == nil else { return }

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + thresholdSeconds, repeating: thresholdSeconds)
        timer.setEventHandler { [weak self] in
            self?.probeMainThread()
        }
        timer.resume()
        self.timer = timer
    }

    func setPaused(_ value: Bool) {
        lock.lock()
        paused = value
        lock.unlock()
    }

    func stop() {
        lock.lock()
        let current = timer
        timer = nil
        lock.unlock()
        current?.cancel()
    }

    private func probeMainThread() {
        lock.lock()
        let isPaused = paused
        lock.unlock()
        guard !isPaused, !Self.isDebuggerAttached() else { return }

        let semaphore = DispatchSemaphore(value: 0)
        DispatchQueue.main.async {
            semaphore.signal()
        }

        let result = semaphore.wait(timeout: .now() + thresholdSeconds)
        guard result == .timedOut else { return }

        let now = Date()
        lock.lock()
        let shouldReport = now.timeIntervalSince(lastReportedHangAt) >= max(thresholdSeconds * 2, 10.0)
        if shouldReport { lastReportedHangAt = now }
        lock.unlock()

        if shouldReport {
            let mainStack = MainThreadBacktrace.captureMainThreadStack()
                ?? Thread.callStackSymbols.joined(separator: "\n")
            client?.captureError(
                name: "AppHang",
                message: String(format: "Main thread unresponsive for %.1fs", thresholdSeconds),
                stack: mainStack,
                handled: true,
                mechanism: "ios.app_hang",
                timestamp: now
            )
        }
    }

    static func isDebuggerAttached() -> Bool {
        var info = kinfo_proc()
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        var size = MemoryLayout<kinfo_proc>.stride
        let status = sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0)
        guard status == 0 else { return false }
        return (info.kp_proc.p_flag & P_TRACED) != 0
    }
}
