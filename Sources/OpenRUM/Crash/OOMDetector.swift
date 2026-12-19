import Foundation
import OpenRUMCore

/// Detects probable Foreground Out-Of-Memory (FOOM / Watchdog Termination) kills
/// by persisting lightweight app lifecycle state across launches.
///
/// When the previous launch ended while in the foreground without a clean termination,
/// without a recorded crash (NSException/POSIX signal), without a debugger attached,
/// and without an OS or app version upgrade, OpenRUM reports a `WatchdogTermination`
/// error event (`mechanism = "ios.oom"`) on the next launch.
final class OOMDetector: @unchecked Sendable {
    struct PersistedState: Codable, Equatable {
        var inForeground: Bool
        var cleanExit: Bool
        var didCrash: Bool
        var debuggerAttached: Bool
        var appVersion: String
        var osVersion: String
        var lastScreen: String
        var lastActiveAt: Date
    }

    private let lock = NSLock()
    private let fileURL: URL
    private var state: PersistedState

    init(
        cacheDirectory: URL,
        appVersion: String,
        osVersion: String,
        debuggerAttached: Bool = AppHangWatchdog.isDebuggerAttached(),
        now: Date = Date()
    ) {
        self.fileURL = cacheDirectory.appendingPathComponent("app_state.json")
        self.state = PersistedState(
            inForeground: true,
            cleanExit: false,
            didCrash: false,
            debuggerAttached: debuggerAttached,
            appVersion: appVersion,
            osVersion: osVersion,
            lastScreen: "/",
            lastActiveAt: now
        )
    }

    /// Evaluates the previous launch's persisted state, reports a probable FOOM if detected,
    /// and immediately writes the fresh state for the current launch.
    @discardableResult
    func checkPreviousLaunchAndStart(client: OpenRUMClient, hadSignalCrash: Bool = false) -> Bool {
        lock.lock()
        let previous = loadStateLocked()
        let current = state
        saveStateLocked(current)
        lock.unlock()

        guard let prev = previous else { return false }
        let probableOOM = Self.isProbableFOOM(
            previous: prev,
            currentAppVersion: current.appVersion,
            currentOSVersion: current.osVersion,
            hadSignalCrash: hadSignalCrash
        )
        if probableOOM {
            client.captureError(
                name: "WatchdogTermination",
                message: "The application was terminated by the OS while in the foreground (probable OOM on \(prev.lastScreen))",
                stack: nil,
                handled: false,
                mechanism: "ios.oom",
                timestamp: prev.lastActiveAt
            )
        }
        return probableOOM
    }

    static func isProbableFOOM(
        previous: PersistedState,
        currentAppVersion: String,
        currentOSVersion: String,
        hadSignalCrash: Bool
    ) -> Bool {
        guard previous.inForeground,
              !previous.cleanExit,
              !previous.didCrash,
              !previous.debuggerAttached,
              !hadSignalCrash
        else {
            return false
        }
        // App or OS upgrades force-terminate the app normally; never misclassify as OOM.
        if previous.appVersion != currentAppVersion || previous.osVersion != currentOSVersion {
            return false
        }
        return true
    }

    func markForeground(_ inForeground: Bool, now: Date = Date()) {
        lock.lock()
        state.inForeground = inForeground
        state.lastActiveAt = now
        saveStateLocked(state)
        lock.unlock()
    }

    func markScreen(_ route: String, now: Date = Date()) {
        lock.lock()
        state.lastScreen = route
        state.lastActiveAt = now
        saveStateLocked(state)
        lock.unlock()
    }

    func markCleanExit(now: Date = Date()) {
        lock.lock()
        state.cleanExit = true
        state.inForeground = false
        state.lastActiveAt = now
        saveStateLocked(state)
        lock.unlock()
    }

    func markCrashDetected() {
        lock.lock()
        state.didCrash = true
        saveStateLocked(state)
        lock.unlock()
    }

    private func loadStateLocked() -> PersistedState? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(PersistedState.self, from: data)
    }

    private func saveStateLocked(_ value: PersistedState) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: fileURL, options: .atomic)
    }
}
