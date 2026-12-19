import Foundation
import OpenRUMCore
#if canImport(UIKit)
import UIKit
#endif

final class LifecycleTracker: @unchecked Sendable {
    private var tokens: [NSObjectProtocol] = []

    func start(
        onForeground: @escaping @Sendable () -> Void,
        onBackground: @escaping @Sendable () -> Void
    ) {
        #if canImport(UIKit) && !os(watchOS)
        let center = NotificationCenter.default
        let fg = center.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { _ in
            onForeground()
        }
        let bg = center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { _ in
            let app = UIApplication.shared
            var taskId: UIBackgroundTaskIdentifier = .invalid
            taskId = app.beginBackgroundTask(withName: "dev.openrum.flush") {
                if taskId != .invalid {
                    app.endBackgroundTask(taskId)
                    taskId = .invalid
                }
            }
            onBackground()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2.0) {
                if taskId != .invalid {
                    app.endBackgroundTask(taskId)
                    taskId = .invalid
                }
            }
        }
        tokens = [fg, bg]
        #endif
    }

    func stop() {
        let center = NotificationCenter.default
        for token in tokens {
            center.removeObserver(token)
        }
        tokens.removeAll()
    }
}
