import Foundation

public final class OpenRUMClient: @unchecked Sendable {
    public let dsn: DSN
    public let options: OpenRUMOptions
    public let sessions: SessionManager
    public let breadcrumbs: BreadcrumbBuffer
    public let scrubber: PrivacyScrubber
    public let queue: FileEventQueue

    private let sampler: Sampler
    private let deduplicator: ErrorDeduplicator
    private let transport: EnvelopeTransport
    private let remoteConfig: RemoteConfigClient?

    private let workerQueue = DispatchQueue(label: "dev.openrum.worker", qos: .utility)
    private let stateLock = NSLock()

    private var userId: String?
    private var tags: [String: String] = [:]
    private var currentPage: PageContext
    private var deviceProvider: @Sendable () -> DeviceContext
    private var appProvider: @Sendable () -> AppContext

    private var pendingEvents: [OpenRUMEvent] = []
    private var isOnline: Bool = true
    private var backoffUntil: Date?
    private var closed: Bool = false
    private var flushTimer: DispatchSourceTimer?

    public init(
        dsn: DSN,
        options: OpenRUMOptions,
        sessions: SessionManager = SessionManager(),
        queue: FileEventQueue? = nil,
        transport: EnvelopeTransport? = nil,
        remoteConfig: RemoteConfigClient? = nil,
        defaultPage: PageContext = PageContext(url: "app://localhost/", route: "/"),
        deviceProvider: @escaping @Sendable () -> DeviceContext = { DeviceContext() },
        appProvider: @escaping @Sendable () -> AppContext = { AppContext() }
    ) {
        self.dsn = dsn
        self.options = options
        self.sessions = sessions
        self.breadcrumbs = BreadcrumbBuffer(capacity: 50)
        self.scrubber = PrivacyScrubber()
        self.sampler = Sampler()
        self.deduplicator = ErrorDeduplicator(windowSeconds: options.errorDedupeWindowSeconds)
        self.queue = queue ?? FileEventQueue(
            directory: FileEventQueue.defaultCacheDirectory(),
            maxFiles: options.maxQueueFiles,
            maxBytes: options.maxQueueBytes
        )
        self.transport = transport ?? HTTPTransport(dsn: dsn)
        self.remoteConfig = remoteConfig
        self.currentPage = defaultPage
        self.deviceProvider = deviceProvider
        self.appProvider = appProvider

        startFlushTimer()
        remoteConfig?.refresh()
        workerQueue.async { [weak self] in
            self?.drainDiskQueueLocked()
        }
    }

    deinit {
        close()
    }

    public func setUser(_ id: String?) {
        stateLock.lock()
        userId = id?.trimmingCharacters(in: .whitespacesAndNewlines)
        if userId?.isEmpty == true { userId = nil }
        stateLock.unlock()
    }

    public func setTag(_ key: String, value: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        stateLock.lock()
        tags[trimmed] = value
        stateLock.unlock()
    }

    public func setScreen(route: String, title: String? = nil, bundleId: String? = nil) {
        let cleanRoute = route.hasPrefix("/") ? route : "/\(route)"
        let pkg = bundleId ?? appProvider().packageName ?? "app"
        let uri = "app://\(pkg)\(cleanRoute)"
        sessions.rotatePageId()
        stateLock.lock()
        currentPage = PageContext(url: uri, route: cleanRoute, title: title)
        stateLock.unlock()

        breadcrumbs.add(Breadcrumb(category: "navigation", message: title ?? cleanRoute, level: .info))
        capture(.pageView(PageViewEvent(navigationType: "screen_change")))
    }

    public func setOnline(_ online: Bool) {
        stateLock.lock()
        let becameOnline = !isOnline && online
        isOnline = online
        stateLock.unlock()

        if becameOnline {
            workerQueue.async { [weak self] in
                self?.drainDiskQueueLocked()
            }
        }
    }

    public func captureError(
        name: String,
        message: String,
        stack: String? = nil,
        handled: Bool = true,
        mechanism: String = "ios.handled",
        timestamp: Date = Date()
    ) {
        if handled {
            guard let count = deduplicator.record(
                name: name,
                message: message,
                mechanism: mechanism,
                stack: stack,
                now: timestamp
            ) else {
                return
            }
            let detail = ErrorDetail(name: name, message: message, stack: stack, handled: true, mechanism: mechanism)
            let event = ErrorEvent(
                timestamp: timestamp,
                error: detail,
                repeatCount: count > 1 ? count : nil,
                breadcrumbs: breadcrumbs.snapshot()
            )
            capture(.error(event))
        } else {
            let detail = ErrorDetail(name: name, message: message, stack: stack, handled: false, mechanism: mechanism)
            let event = ErrorEvent(
                timestamp: timestamp,
                error: detail,
                breadcrumbs: breadcrumbs.snapshot()
            )
            writeCrashSynchronously(event: event, timestamp: timestamp)
        }
    }

    public func captureEvent(
        name: String,
        attributes: [String: String]? = nil,
        measurements: [String: Double]? = nil,
        timestamp: Date = Date()
    ) {
        let event = CustomEvent(
            timestamp: timestamp,
            name: name,
            attributes: attributes,
            measurements: measurements
        )
        capture(.custom(event))
    }

    public func captureLog(
        level: LogLevel,
        message: String,
        logger: String? = nil,
        attributes: [String: String]? = nil,
        timestamp: Date = Date()
    ) {
        let event = LogEvent(
            timestamp: timestamp,
            level: level,
            message: message,
            logger: logger,
            attributes: attributes
        )
        capture(.log(event))
    }

    public func captureAPI(
        method: String,
        url: String,
        status: Int? = nil,
        durationMs: Double,
        transferSize: Int? = nil,
        failure: String? = nil,
        requestHeaders: [String: String]? = nil,
        responseHeaders: [String: String]? = nil,
        requestBody: String? = nil,
        responseBody: String? = nil,
        timestamp: Date = Date()
    ) {
        let scrubbedURL = scrubber.scrubURL(url)
        let detail = APIRequestDetail(
            method: method,
            url: scrubbedURL,
            status: status,
            durationMs: durationMs,
            transferSize: transferSize,
            failure: failure,
            requestHeaders: requestHeaders,
            responseHeaders: responseHeaders,
            requestBody: requestBody,
            responseBody: responseBody
        )
        capture(.api(APIEvent(timestamp: timestamp, request: detail)))
    }

    public func captureMobileVital(
        name: MobileVitalName,
        value: Double,
        delta: Double? = nil,
        timestamp: Date = Date()
    ) {
        if let cfg = remoteConfig?.config, !cfg.supportsField("mobile_vital") {
            return
        }
        let rating = MobileVitalMetric.rating(for: name, value: value)
        let metric = MobileVitalMetric(name: name, value: value, delta: delta, rating: rating)
        capture(.mobileVital(MobileVitalEvent(timestamp: timestamp, metric: metric)))
    }

    public func capture(_ rawEvent: OpenRUMEvent) {
        guard !isClosed else { return }
        guard shouldSample(rawEvent) else { return }

        let event: OpenRUMEvent
        if let hook = options.beforeSend {
            guard let transformed = hook(rawEvent) else { return }
            event = transformed
        } else {
            event = rawEvent
        }

        workerQueue.async { [weak self] in
            guard let self = self, !self.isClosed else { return }
            self.pendingEvents.append(event)
            if self.pendingEvents.count >= max(1, self.options.maxBatchSize) || event.isHighPriority {
                self.flushLocked()
            }
        }
    }

    /// Synchronously writes a single crash envelope to disk without performing network I/O.
    public func writeCrashSynchronously(event: ErrorEvent, timestamp: Date = Date()) {
        let context = buildContext(now: timestamp)
        let envelope = Envelope(sentAt: timestamp, context: context, events: [.error(event)])
        guard let data = try? envelope.encodeJSON() else { return }
        queue.enqueue(data: data, isCrash: true, timestamp: timestamp)
    }

    public func flush(sync: Bool = false) {
        if sync {
            workerQueue.sync {
                self.flushLocked()
            }
        } else {
            workerQueue.async { [weak self] in
                self?.flushLocked()
            }
        }
    }

    public func close() {
        stateLock.lock()
        if closed {
            stateLock.unlock()
            return
        }
        closed = true
        stateLock.unlock()

        flushTimer?.cancel()
        flushTimer = nil
        workerQueue.sync {
            self.persistPendingLocked()
        }
    }

    public func buildContext(now: Date = Date()) -> EnvelopeContext {
        stateLock.lock()
        let uid = userId
        let currentTags = tags
        let page = currentPage
        stateLock.unlock()

        let device = deviceProvider()
        let app = appProvider()

        return EnvelopeContext(
            environment: options.environment,
            release: options.release ?? app.versionName,
            dist: options.dist ?? app.versionCode,
            sessionId: sessions.currentSessionId(now: now),
            pageId: sessions.currentPageId(),
            anonymousUserId: sessions.anonymousUserId,
            userId: uid,
            page: page,
            device: device,
            app: app,
            tags: currentTags.isEmpty ? nil : currentTags
        )
    }

    private var isClosed: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return closed
    }

    private func shouldSample(_ event: OpenRUMEvent) -> Bool {
        let sessionId = sessions.currentSessionId()
        let cfg = remoteConfig?.config
        let rate: Double
        switch event {
        case .error(let e) where !e.error.handled:
            return true
        case .error:
            rate = sampler.effectiveRate(
                localRate: options.errorSampleRate,
                remoteRate: cfg?.errorSampleRate,
                emergencyRate: cfg?.emergencySampleRate
            )
        case .api:
            rate = sampler.effectiveRate(
                localRate: options.apiSampleRate,
                remoteRate: cfg?.apiSampleRate,
                emergencyRate: cfg?.emergencySampleRate
            )
        default:
            rate = sampler.effectiveRate(
                localRate: options.sampleRate,
                remoteRate: cfg?.eventSampleRate,
                emergencyRate: cfg?.emergencySampleRate
            )
        }
        return sampler.isSessionSampled(sessionId: sessionId, rate: rate)
    }

    private func startFlushTimer() {
        let interval = max(1.0, options.flushIntervalSeconds)
        let timer = DispatchSource.makeTimerSource(queue: workerQueue)
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler { [weak self] in
            self?.flushLocked()
        }
        timer.resume()
        flushTimer = timer
    }

    private func persistPendingLocked() {
        guard !pendingEvents.isEmpty else { return }
        let batch = pendingEvents
        pendingEvents.removeAll(keepingCapacity: true)
        let envelope = Envelope(context: buildContext(), events: batch)
        if let data = try? envelope.encodeJSON() {
            queue.enqueue(data: data, isCrash: false)
        }
    }

    private func flushLocked() {
        persistPendingLocked()
        drainDiskQueueLocked()
    }

    private func drainDiskQueueLocked() {
        stateLock.lock()
        let online = isOnline
        let until = backoffUntil
        stateLock.unlock()

        guard online else { return }
        if let until = until, Date() < until {
            return
        }

        for file in queue.pendingFiles() {
            guard let data = queue.readData(at: file) else {
                queue.remove(file)
                continue
            }
            switch transport.send(data) {
            case .accepted, .drop:
                queue.remove(file)
            case .retry(let delay, let hardStop):
                stateLock.lock()
                backoffUntil = Date().addingTimeInterval(hardStop ? max(delay, 30.0) : delay)
                stateLock.unlock()
                return
            }
        }
    }
}
