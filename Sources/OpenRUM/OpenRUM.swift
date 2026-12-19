import Foundation
import OpenRUMCore

public struct OpenRUMLogger: Sendable {
    private let emit: @Sendable (LogLevel, String, String?, [String: String]?) -> Void

    init(emit: @escaping @Sendable (LogLevel, String, String?, [String: String]?) -> Void) {
        self.emit = emit
    }

    public func trace(_ message: String, logger: String? = nil, attributes: [String: String]? = nil) {
        emit(.trace, message, logger, attributes)
    }

    public func debug(_ message: String, logger: String? = nil, attributes: [String: String]? = nil) {
        emit(.debug, message, logger, attributes)
    }

    public func info(_ message: String, logger: String? = nil, attributes: [String: String]? = nil) {
        emit(.info, message, logger, attributes)
    }

    public func warn(_ message: String, logger: String? = nil, attributes: [String: String]? = nil) {
        emit(.warn, message, logger, attributes)
    }

    public func error(_ message: String, logger: String? = nil, attributes: [String: String]? = nil) {
        emit(.error, message, logger, attributes)
    }

    public func fatal(_ message: String, logger: String? = nil, attributes: [String: String]? = nil) {
        emit(.fatal, message, logger, attributes)
    }
}

public enum OpenRUM {
    private static let lock = NSLock()
    private static var client: OpenRUMClient?
    private static var deviceInfo: DeviceInfoProvider?
    private static var networkMonitor: NetworkMonitor?
    private static var lifecycleTracker: LifecycleTracker?
    private static var hangWatchdog: AppHangWatchdog?
    private static var metricKitObserver: MetricKitObserver?
    private static var oomDetector: OOMDetector?
    private static var systemBreadcrumbs: SystemBreadcrumbTracker?
    private static var appStartTracker: AppStartTracker?
    private static var frameTracker: FrameMetricsTracker?

    public static let logger = OpenRUMLogger { level, message, loggerName, attributes in
        activeClient?.captureLog(level: level, message: message, logger: loggerName, attributes: attributes)
    }

    public static var isStarted: Bool {
        activeClient != nil
    }

    @discardableResult
    public static func start(_ configure: (OpenRUMOptions) -> Void) -> Bool {
        let options = OpenRUMOptions()
        configure(options)
        return start(options: options)
    }

    @discardableResult
    public static func start(options: OpenRUMOptions) -> Bool {
        guard let dsn = DSN(string: options.dsn) else {
            return false
        }

        lock.lock()
        if client != nil {
            lock.unlock()
            return true
        }

        let infoProvider = DeviceInfoProvider()
        let cacheDir = FileEventQueue.defaultCacheDirectory()
        let queue = FileEventQueue(
            directory: cacheDir,
            maxFiles: options.maxQueueFiles,
            maxBytes: options.maxQueueBytes
        )
        let remoteConfig = RemoteConfigClient(dsn: dsn)
        let pkg = Bundle.main.bundleIdentifier ?? "app"

        let newClient = OpenRUMClient(
            dsn: dsn,
            options: options,
            queue: queue,
            remoteConfig: remoteConfig,
            defaultPage: PageContext(url: "app://\(pkg)/", route: "/"),
            deviceProvider: { infoProvider.deviceContext() },
            appProvider: { infoProvider.appContext() }
        )

        self.client = newClient
        self.deviceInfo = infoProvider
        OpenRUMURLProtocol.attach(client: newClient)

        // Register the main Mach thread for real main-thread hang backtrace capture.
        if Thread.isMainThread {
            MainThreadBacktrace.registerCurrentThreadAsMain()
        } else {
            DispatchQueue.main.async {
                MainThreadBacktrace.registerCurrentThreadAsMain()
            }
        }

        // Deliver any POSIX signal crash written during a previous dying process.
        let hadSignalCrash = SignalHandler.deliverPendingSignalCrash(cacheDirectory: cacheDir, to: newClient)

        let appCtx = infoProvider.appContext()
        let devCtx = infoProvider.deviceContext()
        let detector = OOMDetector(
            cacheDirectory: cacheDir,
            appVersion: "\(appCtx.versionName ?? "")(\(appCtx.versionCode ?? ""))",
            osVersion: devCtx.osVersion ?? ""
        )
        if options.enableOOMDetection {
            detector.checkPreviousLaunchAndStart(client: newClient, hadSignalCrash: hadSignalCrash)
        }
        self.oomDetector = detector

        if options.enableAutomaticCrashReporting {
            ExceptionHandler.install(client: newClient) {
                detector.markCrashDetected()
            }
            SignalHandler.install(cacheDirectory: cacheDir)
        }

        if options.enableAutomaticScreenTracking {
            ViewControllerTracker.start { route, title in
                OpenRUM.setScreen(route, title: title)
            }
        }

        let sysBreadcrumbs = SystemBreadcrumbTracker()
        if options.enableSystemBreadcrumbs || options.enableOOMDetection {
            sysBreadcrumbs.start(breadcrumbs: newClient.breadcrumbs) {
                detector.markCleanExit()
            }
        }
        self.systemBreadcrumbs = sysBreadcrumbs

        let monitor = NetworkMonitor()
        monitor.start { online, networkType in
            let previous = infoProvider.updateNetworkType(networkType)
            newClient.setOnline(online)
            if options.enableSystemBreadcrumbs, previous != "unknown", previous != networkType {
                newClient.breadcrumbs.add(
                    Breadcrumb(
                        category: "device.network",
                        message: "Network changed to \(networkType)",
                        level: .info
                    )
                )
            }
        }
        self.networkMonitor = monitor

        let startTracker = AppStartTracker()
        self.appStartTracker = startTracker

        let frames = FrameMetricsTracker(client: newClient)
        if options.enableMobileVitals {
            frames.start()
            DispatchQueue.main.async {
                startTracker.recordColdStartIfNeeded(client: newClient)
            }
        }
        self.frameTracker = frames

        if options.enableAppHangDetection {
            let watchdog = AppHangWatchdog(thresholdSeconds: options.hangThresholdSeconds, client: newClient)
            watchdog.start()
            self.hangWatchdog = watchdog
        }

        if options.enableMetricKit {
            self.metricKitObserver = MetricKitObserver(client: newClient)
        }

        let lifecycle = LifecycleTracker()
        lifecycle.start(
            onForeground: {
                infoProvider.updateInForeground(true)
                detector.markForeground(true)
                newClient.sessions.willEnterForeground()
                self.hangWatchdog?.setPaused(false)
                if options.enableMobileVitals {
                    startTracker.markWarmStartBegin()
                    DispatchQueue.main.async {
                        startTracker.finishWarmStartIfNeeded(client: newClient)
                    }
                }
            },
            onBackground: {
                infoProvider.updateInForeground(false)
                detector.markForeground(false)
                newClient.sessions.didEnterBackground()
                self.hangWatchdog?.setPaused(true)
                if options.enableMobileVitals {
                    frames.flushAndReset()
                }
                newClient.flush(sync: true)
            }
        )
        self.lifecycleTracker = lifecycle
        lock.unlock()
        return true
    }

    public static func instrument(_ configuration: URLSessionConfiguration) {
        var classes = configuration.protocolClasses ?? []
        if !classes.contains(where: { $0 == OpenRUMURLProtocol.self }) {
            classes.insert(OpenRUMURLProtocol.self, at: 0)
            configuration.protocolClasses = classes
        }
    }

    public static func setUser(_ id: String?) {
        activeClient?.setUser(id)
    }

    public static func setTag(_ key: String, value: String) {
        activeClient?.setTag(key, value: value)
    }

    public static func setScreen(_ route: String, title: String? = nil) {
        lock.lock()
        let detector = oomDetector
        lock.unlock()
        detector?.markScreen(route)
        activeClient?.setScreen(route: route, title: title)
    }

    public static func addBreadcrumb(
        category: String,
        message: String,
        level: BreadcrumbLevel = .info,
        data: [String: String]? = nil
    ) {
        activeClient?.breadcrumbs.add(
            Breadcrumb(category: category, message: message, level: level, data: data)
        )
    }

    public static func captureError(
        _ error: Error,
        handled: Bool = true,
        mechanism: String = "ios.handled"
    ) {
        let nsError = error as NSError
        activeClient?.captureError(
            name: "\(nsError.domain)(\(nsError.code))",
            message: error.localizedDescription,
            stack: Thread.callStackSymbols.joined(separator: "\n"),
            handled: handled,
            mechanism: mechanism
        )
    }

    public static func captureEvent(
        name: String,
        attributes: [String: String]? = nil,
        measurements: [String: Double]? = nil
    ) {
        activeClient?.captureEvent(name: name, attributes: attributes, measurements: measurements)
    }

    public static func flush() {
        activeClient?.flush(sync: false)
    }

    public static func close() {
        lock.lock()
        let current = client
        client = nil
        deviceInfo = nil
        let monitor = networkMonitor
        networkMonitor = nil
        let lifecycle = lifecycleTracker
        lifecycleTracker = nil
        let watchdog = hangWatchdog
        hangWatchdog = nil
        metricKitObserver = nil
        oomDetector = nil
        let sysBreadcrumbs = systemBreadcrumbs
        systemBreadcrumbs = nil
        appStartTracker = nil
        let frames = frameTracker
        frameTracker = nil
        lock.unlock()

        OpenRUMURLProtocol.attach(client: nil)
        ExceptionHandler.uninstall()
        ViewControllerTracker.stop()
        sysBreadcrumbs?.stop()
        monitor?.stop()
        lifecycle?.stop()
        watchdog?.stop()
        frames?.stop()
        current?.close()
    }

    private static var activeClient: OpenRUMClient? {
        lock.lock()
        defer { lock.unlock() }
        return client
    }
}
