import Foundation

public final class SessionManager: @unchecked Sendable {
    public static let defaultInactivityTimeout: TimeInterval = 30 * 60
    public static let defaultMaxDuration: TimeInterval = 24 * 60 * 60

    private static let anonymousUserKey = "dev.openrum.anonymous_user_id"

    private let lock = NSLock()
    private let defaults: UserDefaults
    private let inactivityTimeout: TimeInterval
    private let maxDuration: TimeInterval

    public let anonymousUserId: String
    private var sessionId: String
    private var pageId: String
    private var sessionStartedAt: Date
    private var backgroundedAt: Date?

    public init(
        defaults: UserDefaults = .standard,
        now: Date = Date(),
        inactivityTimeout: TimeInterval = SessionManager.defaultInactivityTimeout,
        maxDuration: TimeInterval = SessionManager.defaultMaxDuration
    ) {
        self.defaults = defaults
        self.inactivityTimeout = inactivityTimeout
        self.maxDuration = maxDuration

        if let existing = defaults.string(forKey: Self.anonymousUserKey), !existing.isEmpty {
            self.anonymousUserId = existing
        } else {
            let created = UUID().uuidString.lowercased()
            defaults.set(created, forKey: Self.anonymousUserKey)
            self.anonymousUserId = created
        }

        self.sessionId = UUID().uuidString.lowercased()
        self.pageId = UUID().uuidString.lowercased()
        self.sessionStartedAt = now
    }

    public func currentSessionId(now: Date = Date()) -> String {
        lock.lock()
        defer { lock.unlock() }
        rotateIfExpiredLocked(now: now)
        return sessionId
    }

    public func currentPageId() -> String {
        lock.lock()
        defer { lock.unlock() }
        return pageId
    }

    @discardableResult
    public func rotatePageId() -> String {
        lock.lock()
        defer { lock.unlock() }
        pageId = UUID().uuidString.lowercased()
        return pageId
    }

    public func didEnterBackground(now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        backgroundedAt = now
    }

    public func willEnterForeground(now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        if let bg = backgroundedAt, now.timeIntervalSince(bg) >= inactivityTimeout {
            rotateSessionLocked(now: now)
        } else {
            rotateIfExpiredLocked(now: now)
        }
        backgroundedAt = nil
    }

    private func rotateIfExpiredLocked(now: Date) {
        if now.timeIntervalSince(sessionStartedAt) >= maxDuration {
            rotateSessionLocked(now: now)
        }
    }

    private func rotateSessionLocked(now: Date) {
        sessionId = UUID().uuidString.lowercased()
        pageId = UUID().uuidString.lowercased()
        sessionStartedAt = now
    }
}
