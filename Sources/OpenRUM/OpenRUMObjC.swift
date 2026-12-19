import Foundation
import OpenRUMCore

/// Objective-C bridge for mixed Objective-C / Swift iOS applications.
/// Example in Objective-C:
/// ```objc
/// OpenRUMOptions *options = [[OpenRUMOptions alloc] init];
/// options.dsn = @"https://YOUR_KEY@rum.example.com/ingest/v1/envelope";
/// options.environment = @"production";
/// [OpenRUMSDK startWithOptions:options];
/// ```
@objc(OpenRUMSDK)
@objcMembers
public final class OpenRUMObjC: NSObject {
    @discardableResult
    public static func start(options: OpenRUMOptions) -> Bool {
        OpenRUM.start(options: options)
    }

    public static var isStarted: Bool {
        OpenRUM.isStarted
    }

    public static func instrument(_ configuration: URLSessionConfiguration) {
        OpenRUM.instrument(configuration)
    }

    public static func setUser(_ userId: String?) {
        OpenRUM.setUser(userId)
    }

    public static func setTag(_ key: String, value: String) {
        OpenRUM.setTag(key, value: value)
    }

    public static func setScreen(_ route: String, title: String? = nil) {
        OpenRUM.setScreen(route, title: title)
    }

    public static func addBreadcrumb(category: String, message: String, data: [String: String]? = nil) {
        OpenRUM.addBreadcrumb(category: category, message: message, data: data)
    }

    public static func captureError(_ error: NSError, handled: Bool = true) {
        OpenRUM.captureError(error, handled: handled)
    }

    public static func captureEvent(
        name: String,
        attributes: [String: String]? = nil,
        measurements: [String: NSNumber]? = nil
    ) {
        let mapped = measurements?.mapValues { $0.doubleValue }
        OpenRUM.captureEvent(name: name, attributes: attributes, measurements: mapped)
    }

    public static func logInfo(_ message: String, logger: String? = nil, attributes: [String: String]? = nil) {
        OpenRUM.logger.info(message, logger: logger, attributes: attributes)
    }

    public static func logWarn(_ message: String, logger: String? = nil, attributes: [String: String]? = nil) {
        OpenRUM.logger.warn(message, logger: logger, attributes: attributes)
    }

    public static func logError(_ message: String, logger: String? = nil, attributes: [String: String]? = nil) {
        OpenRUM.logger.error(message, logger: logger, attributes: attributes)
    }

    public static func flush() {
        OpenRUM.flush()
    }

    public static func close() {
        OpenRUM.close()
    }
}
