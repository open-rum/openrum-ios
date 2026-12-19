import Foundation
import OpenRUMCore
#if canImport(UIKit) && !os(watchOS)
import ObjectiveC.runtime
import UIKit

/// Opt-in lightweight `UIViewController.viewDidAppear(_:)` swizzling that emits
/// `screen_change` page views while ignoring private UIKit/SwiftUI container controllers.
final class ViewControllerTracker {
    private static let lock = NSLock()
    private static var swizzled = false
    private static var enabled = false
    private static var onScreen: ((String, String?) -> Void)?

    private static let ignoredPrefixes = [
        "UI",
        "_UI",
        "SF",
        "AV",
        "MF",
        "CN",
        "PH",
        "PK",
        "SK",
        "WK",
        "_TtGC7SwiftUI",
        "SwiftUI.",
    ]

    static func start(onScreen: @escaping (String, String?) -> Void) {
        lock.lock()
        self.onScreen = onScreen
        self.enabled = true
        if !swizzled {
            swizzled = true
            swizzleViewDidAppear()
        }
        lock.unlock()
    }

    static func stop() {
        lock.lock()
        self.enabled = false
        self.onScreen = nil
        lock.unlock()
    }

    static func shouldTrack(className: String) -> Bool {
        for prefix in ignoredPrefixes {
            if className.hasPrefix(prefix) {
                return false
            }
        }
        return !className.isEmpty
    }

    private static func swizzleViewDidAppear() {
        let originalSelector = #selector(UIViewController.viewDidAppear(_:))
        let swizzledSelector = #selector(UIViewController.openrum_viewDidAppear(_:))
        guard let originalMethod = class_getInstanceMethod(UIViewController.self, originalSelector),
              let swizzledMethod = class_getInstanceMethod(UIViewController.self, swizzledSelector)
        else {
            return
        }
        method_exchangeImplementations(originalMethod, swizzledMethod)
    }

    fileprivate static func handleDidAppear(_ viewController: UIViewController) {
        lock.lock()
        let isEnabled = enabled
        let callback = onScreen
        lock.unlock()
        guard isEnabled, let callback = callback else { return }

        let fullName = NSStringFromClass(type(of: viewController))
        let shortName = fullName.split(separator: ".").last.map(String.init) ?? fullName
        guard shouldTrack(className: shortName) && shouldTrack(className: fullName) else {
            return
        }
        callback("/\(shortName)", viewController.title ?? shortName)
    }
}

private extension UIViewController {
    @objc func openrum_viewDidAppear(_ animated: Bool) {
        openrum_viewDidAppear(animated)
        ViewControllerTracker.handleDidAppear(self)
    }
}
#else
final class ViewControllerTracker {
    static func start(onScreen: @escaping (String, String?) -> Void) { _ = onScreen }
    static func stop() {}
    static func shouldTrack(className: String) -> Bool { !className.isEmpty }
}
#endif
