import Foundation

@objc(OpenRUMOptions)
@objcMembers
public final class OpenRUMOptions: NSObject, @unchecked Sendable {
    public var dsn: String = ""
    public var environment: String = "production"
    @objc(releaseName) public var release: String?
    public var dist: String?
    public var sampleRate: Double = 1.0
    public var errorSampleRate: Double = 1.0
    public var apiSampleRate: Double = 1.0
    public var flushIntervalSeconds: TimeInterval = 5.0
    public var maxBatchSize: Int = 30
    public var maxQueueFiles: Int = 100
    public var maxQueueBytes: Int = 10 * 1024 * 1024
    public var errorDedupeWindowSeconds: TimeInterval = 10.0
    public var hangThresholdSeconds: TimeInterval = 2.0
    public var enableAutomaticCrashReporting: Bool = true
    public var enableAppHangDetection: Bool = true
    public var enableOOMDetection: Bool = true
    public var enableMetricKit: Bool = true
    public var enableMobileVitals: Bool = true
    public var enableAutomaticScreenTracking: Bool = false
    public var enableSystemBreadcrumbs: Bool = true
    public var tracePropagationTargets: [String] = []
    @nonobjc public var beforeSend: (@Sendable (OpenRUMEvent) -> OpenRUMEvent?)?
    public var debug: Bool = false

    public override init() {
        super.init()
    }
}
