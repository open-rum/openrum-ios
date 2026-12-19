import Foundation
import Testing
@testable import OpenRUMCore

private final class MockTransport: EnvelopeTransport, @unchecked Sendable {
    private let lock = NSLock()
    var received: [Data] = []
    var nextResult: TransportResult = .accepted

    func send(_ payload: Data) -> TransportResult {
        lock.lock()
        received.append(payload)
        let res = nextResult
        lock.unlock()
        return res
    }
}

private final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

@Suite("OpenRUMCore")
struct OpenRUMCoreTests {
    @Test("DSN parsing and validation")
    func dsnParsingAndValidation() {
        let dsn = DSN(string: "https://orr_pk_123@rum.example.com:8443/ingest/v1/envelope")
        #expect(dsn != nil)
        #expect(dsn?.writeKey == "orr_pk_123")
        #expect(dsn?.endpointURL.absoluteString == "https://rum.example.com:8443/ingest/v1/envelope")
        #expect(dsn?.configURL.absoluteString == "https://rum.example.com:8443/api/v1/sdk/config")

        #expect(DSN(string: "") == nil)
        #expect(DSN(string: "https://rum.example.com/ingest/v1/envelope") == nil)
        #expect(DSN(string: "ftp://key@rum.example.com/ingest/v1/envelope") == nil)
        #expect(DSN(string: "https://key@rum.example.com/wrong/path") == nil)
    }

    @Test("Envelope V1 JSON serialization matches schema keys")
    func envelopeV1Serialization() throws {
        let context = EnvelopeContext(
            environment: "production",
            release: "2.4.0",
            dist: "20400",
            sessionId: "11111111-1111-4111-8111-111111111111",
            pageId: "22222222-2222-4222-8222-222222222222",
            anonymousUserId: "anon-ios-1",
            userId: "user-42",
            page: PageContext(url: "app://com.example.shop/orders/123", route: "/orders/:id", title: "Order"),
            device: DeviceContext(
                manufacturer: "Apple",
                model: "iPhone16,2",
                osName: "iOS",
                osVersion: "18.2",
                deviceType: "mobile",
                screenWidth: 1290,
                screenHeight: 2796,
                locale: "zh-CN",
                networkType: "wifi"
            ),
            app: AppContext(
                packageName: "com.example.shop",
                versionName: "2.4.0",
                versionCode: "20400",
                buildType: "release",
                mappingUUID: "A1B2C3D4-E5F6-4789-8012-3456789ABCDE",
                inForeground: true
            )
        )
        let events: [OpenRUMEvent] = [
            .pageView(PageViewEvent(navigationType: "screen_change")),
            .mobileVital(MobileVitalEvent(metric: MobileVitalMetric(name: .appStartCold, value: 640.5, rating: .good))),
            .custom(CustomEvent(name: "checkout_completed", attributes: ["currency": "CNY"], measurements: ["amount": 199.0])),
        ]
        let envelope = Envelope(context: context, events: events)
        let data = try envelope.encodeJSON()
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])

        #expect(json["schema_version"] as? String == "1.0")
        let sdk = json["sdk"] as? [String: Any]
        #expect(sdk?["name"] as? String == "openrum-ios")
        let ctx = json["context"] as? [String: Any]
        let device = ctx?["device"] as? [String: Any]
        #expect(device?["os_name"] as? String == "iOS")
        #expect(device?["model"] as? String == "iPhone16,2")
        let decoded = try JSONDecoder().decode(Envelope.self, from: data)
        #expect(decoded.events.count == 3)
    }

    @Test("SessionManager rotates after 30m background inactivity and 24h max duration")
    func sessionManagerRotates() throws {
        let suiteName = "dev.openrum.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let manager = SessionManager(defaults: defaults, now: t0, inactivityTimeout: 1800, maxDuration: 86400)
        let s0 = manager.currentSessionId(now: t0)

        manager.didEnterBackground(now: t0.addingTimeInterval(60))
        manager.willEnterForeground(now: t0.addingTimeInterval(300))
        #expect(manager.currentSessionId(now: t0.addingTimeInterval(300)) == s0)

        manager.didEnterBackground(now: t0.addingTimeInterval(300))
        manager.willEnterForeground(now: t0.addingTimeInterval(300 + 1801))
        let s1 = manager.currentSessionId(now: t0.addingTimeInterval(2101))
        #expect(s1 != s0)

        let s2 = manager.currentSessionId(now: t0.addingTimeInterval(2101 + 86401))
        #expect(s2 != s1)

        let secondLaunch = SessionManager(defaults: defaults, now: t0)
        #expect(secondLaunch.anonymousUserId == manager.anonymousUserId)
    }

    @Test("Sampler is deterministic and honors emergency rate")
    func samplerDeterministic() {
        let sampler = Sampler()
        let first = sampler.isSessionSampled(sessionId: "11111111-1111-4111-8111-111111111111", rate: 0.5)
        let second = sampler.isSessionSampled(sessionId: "11111111-1111-4111-8111-111111111111", rate: 0.5)
        #expect(first == second)
        #expect(!sampler.isSessionSampled(sessionId: "abc", rate: 0.0))
        #expect(sampler.isSessionSampled(sessionId: "abc", rate: 1.0))
        #expect(sampler.effectiveRate(localRate: 0.8, remoteRate: 0.5, emergencyRate: 0.1) == 0.1)
    }

    @Test("ErrorDeduplicator folds identical errors within window")
    func errorDeduplicatorFolds() {
        let dedupe = ErrorDeduplicator(windowSeconds: 10)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        #expect(dedupe.record(name: "Err", message: "Boom", mechanism: "ios", stack: "f1\nf2", now: t0) == 1)
        #expect(dedupe.record(name: "Err", message: "Boom", mechanism: "ios", stack: "f1\nf2", now: t0.addingTimeInterval(2)) == nil)
        #expect(dedupe.record(name: "Err", message: "Boom", mechanism: "ios", stack: "f1\nf2", now: t0.addingTimeInterval(5)) == nil)
        #expect(dedupe.record(name: "Err", message: "Boom", mechanism: "ios", stack: "f1\nf2", now: t0.addingTimeInterval(12)) == 3)
    }

    @Test("BreadcrumbBuffer caps at configured capacity")
    func breadcrumbBufferCaps() {
        let buffer = BreadcrumbBuffer(capacity: 3)
        for i in 1...5 {
            buffer.add(Breadcrumb(category: "ui", message: "step \(i)"))
        }
        #expect(buffer.snapshot().map(\.message) == ["step 3", "step 4", "step 5"])
    }

    @Test("PrivacyScrubber redacts secrets and generates W3C traceparent")
    func privacyScrubberRedacts() {
        let scrubber = PrivacyScrubber()
        let scrubbed = scrubber.scrubURL("https://user:pass@api.example.com/v1/orders?token=secret123&page=2")
        #expect(!scrubbed.contains("secret123"))
        #expect(!scrubbed.contains("user:pass"))
        #expect(scrubbed.contains("page=2"))

        let filtered = scrubber.filterHeaders(
            ["Authorization": "Bearer abc", "X-Request-Id": "req-1", "Cookie": "sid=1"],
            allowlist: ["Authorization", "X-Request-Id", "Cookie"]
        )
        #expect(filtered == ["X-Request-Id": "req-1"])

        let trace = scrubber.makeTraceparent()
        #expect(trace.traceId.count == 32)
        #expect(trace.spanId.count == 16)
        #expect(trace.header == "00-\(trace.traceId)-\(trace.spanId)-01")
    }

    @Test("FileEventQueue prioritizes crashes and evicts regular batches first")
    func fileEventQueuePriority() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("openrum-queue-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let queue = FileEventQueue(directory: dir, maxFiles: 3, maxBytes: 1024 * 1024)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        queue.enqueue(data: Data("{\"b\":1}".utf8), isCrash: false, timestamp: t0)
        queue.enqueue(data: Data("{\"c\":1}".utf8), isCrash: true, timestamp: t0.addingTimeInterval(1))
        queue.enqueue(data: Data("{\"b\":2}".utf8), isCrash: false, timestamp: t0.addingTimeInterval(2))
        queue.enqueue(data: Data("{\"b\":3}".utf8), isCrash: false, timestamp: t0.addingTimeInterval(3))

        let pending = queue.pendingFiles()
        #expect(pending.count == 3)
        #expect(pending[0].isCrash)
        #expect(!pending[1].isCrash)
        #expect(!pending[2].isCrash)
    }

    @Test("Gzip compress and decompress round-trip")
    func gzipRoundTrip() throws {
        let input = Data(String(repeating: "{\"event\":\"checkout\",\"ok\":true}", count: 40).utf8)
        let compressed = try #require(Gzip.compress(input))
        #expect(compressed.count < input.count)
        #expect(Gzip.decompress(compressed) == input)
    }

    @Test("HTTPTransport sends gzip, honors Retry-After, hard-stop, and drops 400")
    func httpTransportBehavior() throws {
        let dsn = try #require(DSN(string: "https://orr_pk_test@rum.example.com/ingest/v1/envelope"))
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: config)
        let transport = HTTPTransport(dsn: dsn, session: session)

        var seenKey: String?
        var seenEncoding: String?
        StubURLProtocol.handler = { req in
            seenKey = req.value(forHTTPHeaderField: "X-OpenRUM-Key")
            seenEncoding = req.value(forHTTPHeaderField: "Content-Encoding")
            let res = HTTPURLResponse(url: req.url!, statusCode: 202, httpVersion: nil, headerFields: nil)!
            return (res, Data())
        }
        let payload = Data(String(repeating: "a", count: 512).utf8)
        #expect(transport.send(payload) == .accepted)
        #expect(seenKey == "orr_pk_test")
        #expect(seenEncoding == "gzip")

        StubURLProtocol.handler = { req in
            let res = HTTPURLResponse(
                url: req.url!,
                statusCode: 429,
                httpVersion: nil,
                headerFields: [
                    "Retry-After": "12",
                    "X-OpenRUM-Storage-Pressure": "hard-stop",
                ]
            )!
            return (res, Data())
        }
        #expect(transport.send(payload) == .retry(delaySeconds: 12, hardStop: true))

        StubURLProtocol.handler = { req in
            let res = HTTPURLResponse(url: req.url!, statusCode: 400, httpVersion: nil, headerFields: nil)!
            return (res, Data())
        }
        #expect(transport.send(payload) == .drop(statusCode: 400))
    }

    @Test("OpenRUMClient delivers screens and custom events end-to-end")
    func clientEndToEndDelivery() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("openrum-client-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let dsn = try #require(DSN(string: "https://orr_pk_live@rum.example.com/ingest/v1/envelope"))
        let options = OpenRUMOptions()
        options.dsn = dsn.rawValue
        options.environment = "production"
        let transport = MockTransport()
        let queue = FileEventQueue(directory: dir)
        let client = OpenRUMClient(dsn: dsn, options: options, queue: queue, transport: transport)

        client.setUser("user-99")
        client.setScreen(route: "/checkout", title: "Checkout", bundleId: "com.example.shop")
        client.captureEvent(name: "purchase", attributes: ["currency": "USD"], measurements: ["amount": 49.9])
        client.flush(sync: true)

        #expect(transport.received.count >= 1)
        let envelope = try JSONDecoder().decode(Envelope.self, from: transport.received[0])
        #expect(envelope.context.userId == "user-99")
        #expect(envelope.context.page.url == "app://com.example.shop/checkout")
        client.close()
    }
}
