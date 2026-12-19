import Foundation
import OpenRUMCore

final class ExceptionHandler {
    private static let lock = NSLock()
    private static var previousHandler: (@convention(c) (NSException) -> Void)?
    private static weak var activeClient: OpenRUMClient?
    private static var installed = false

    static func install(client: OpenRUMClient) {
        lock.lock()
        activeClient = client
        if !installed {
            installed = true
            previousHandler = NSGetUncaughtExceptionHandler()
            NSSetUncaughtExceptionHandler { exception in
                ExceptionHandler.handle(exception)
            }
        }
        lock.unlock()
    }

    static func uninstall() {
        lock.lock()
        activeClient = nil
        if installed {
            NSSetUncaughtExceptionHandler(previousHandler)
            previousHandler = nil
            installed = false
        }
        lock.unlock()
    }

    private static func handle(_ exception: NSException) {
        lock.lock()
        let client = activeClient
        let prev = previousHandler
        lock.unlock()

        let stack = exception.callStackSymbols.joined(separator: "\n")
        client?.captureError(
            name: exception.name.rawValue,
            message: exception.reason ?? exception.name.rawValue,
            stack: stack,
            handled: false,
            mechanism: "ios.ns_exception",
            timestamp: Date()
        )
        prev?(exception)
    }
}
