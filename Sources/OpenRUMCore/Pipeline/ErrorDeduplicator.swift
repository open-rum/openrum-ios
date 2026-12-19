import Foundation

public final class ErrorDeduplicator: @unchecked Sendable {
    private struct Entry {
        var firstSeen: Date
        var count: Int
    }

    private let lock = NSLock()
    private let windowSeconds: TimeInterval
    private var seen: [String: Entry] = [:]

    public init(windowSeconds: TimeInterval = 10.0) {
        self.windowSeconds = max(0, windowSeconds)
    }

    /// Returns `nil` when folded into an active dedupe window, or the count to emit
    /// when a new window starts (emitting `1` for a fresh error).
    public func record(name: String, message: String, mechanism: String?, stack: String?, now: Date = Date()) -> Int? {
        guard windowSeconds > 0 else { return 1 }
        let topFrame = stack?
            .split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true)
            .first
            .map(String.init) ?? ""
        let key = "\(name)|\(message)|\(mechanism ?? "")|\(topFrame)"

        lock.lock()
        defer { lock.unlock() }

        pruneExpiredLocked(now: now)

        if var entry = seen[key], now.timeIntervalSince(entry.firstSeen) < windowSeconds {
            entry.count += 1
            seen[key] = entry
            return nil
        }

        let previousCount = seen[key]?.count ?? 0
        seen[key] = Entry(firstSeen: now, count: 1)
        return max(1, previousCount > 1 ? previousCount : 1)
    }

    private func pruneExpiredLocked(now: Date) {
        if seen.count > 128 {
            seen = seen.filter { now.timeIntervalSince($0.value.firstSeen) < windowSeconds * 2 }
        }
    }
}
