import Foundation
import OpenRUMCore
#if canImport(UIKit) && !os(watchOS)
import UIKit

/// Automatically records low-memory warnings and app lifecycle transitions as breadcrumbs.
final class SystemBreadcrumbTracker {
    private var tokens: [NSObjectProtocol] = []

    func start(
        breadcrumbs: BreadcrumbBuffer,
        onWillTerminate: @escaping () -> Void
    ) {
        let center = NotificationCenter.default

        let mem = center.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { _ in
            breadcrumbs.add(
                Breadcrumb(
                    category: "device.memory",
                    message: "Application received memory warning",
                    level: .warning
                )
            )
        }

        let active = center.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { _ in
            breadcrumbs.add(
                Breadcrumb(
                    category: "app.lifecycle",
                    message: "Application became active",
                    level: .info
                )
            )
        }

        let bg = center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { _ in
            breadcrumbs.add(
                Breadcrumb(
                    category: "app.lifecycle",
                    message: "Application entered background",
                    level: .info
                )
            )
        }

        let terminate = center.addObserver(
            forName: UIApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { _ in
            onWillTerminate()
        }

        tokens = [mem, active, bg, terminate]
    }

    func stop() {
        let center = NotificationCenter.default
        for token in tokens {
            center.removeObserver(token)
        }
        tokens.removeAll()
    }
}
#else
final class SystemBreadcrumbTracker {
    func start(breadcrumbs: BreadcrumbBuffer, onWillTerminate: @escaping () -> Void) {
        _ = breadcrumbs
        _ = onWillTerminate
    }
    func stop() {}
}
#endif
