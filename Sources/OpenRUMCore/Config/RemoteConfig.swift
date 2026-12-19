import Foundation

public struct APICaptureRule: Codable, Equatable, Sendable {
    public let hostPattern: String?
    public let pathPrefix: String?
    public let methods: [String]?
    public let captureRequestHeaders: [String]?
    public let captureResponseHeaders: [String]?
    public let captureRequestBody: Bool?
    public let captureResponseBody: Bool?

    public init(
        hostPattern: String? = nil,
        pathPrefix: String? = nil,
        methods: [String]? = nil,
        captureRequestHeaders: [String]? = nil,
        captureResponseHeaders: [String]? = nil,
        captureRequestBody: Bool? = nil,
        captureResponseBody: Bool? = nil
    ) {
        self.hostPattern = hostPattern
        self.pathPrefix = pathPrefix
        self.methods = methods
        self.captureRequestHeaders = captureRequestHeaders
        self.captureResponseHeaders = captureResponseHeaders
        self.captureRequestBody = captureRequestBody
        self.captureResponseBody = captureResponseBody
    }
}

public struct RemoteConfig: Codable, Equatable, Sendable {
    public let eventSampleRate: Double?
    public let errorSampleRate: Double?
    public let apiSampleRate: Double?
    public let emergencySampleRate: Double?
    public let eventFields: [String]?
    public let apiCaptureRules: [APICaptureRule]?

    public init(
        eventSampleRate: Double? = nil,
        errorSampleRate: Double? = nil,
        apiSampleRate: Double? = nil,
        emergencySampleRate: Double? = nil,
        eventFields: [String]? = nil,
        apiCaptureRules: [APICaptureRule]? = nil
    ) {
        self.eventSampleRate = eventSampleRate
        self.errorSampleRate = errorSampleRate
        self.apiSampleRate = apiSampleRate
        self.emergencySampleRate = emergencySampleRate
        self.eventFields = eventFields
        self.apiCaptureRules = apiCaptureRules
    }

    public func supportsField(_ field: String) -> Bool {
        guard let fields = eventFields else { return true }
        return fields.contains(field)
    }
}

public final class RemoteConfigClient: @unchecked Sendable {
    private let dsn: DSN
    private let session: URLSession
    private let lock = NSLock()
    private var etag: String?
    private var currentConfig: RemoteConfig?

    public init(dsn: DSN, session: URLSession = .shared) {
        self.dsn = dsn
        self.session = session
    }

    public var config: RemoteConfig? {
        lock.lock()
        defer { lock.unlock() }
        return currentConfig
    }

    public func refresh(completion: (@Sendable (RemoteConfig?) -> Void)? = nil) {
        var request = URLRequest(url: dsn.configURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 10
        request.setValue(dsn.writeKey, forHTTPHeaderField: "X-OpenRUM-Key")
        lock.lock()
        if let etag = etag {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        lock.unlock()

        let task = session.dataTask(with: request) { [weak self] data, response, _ in
            guard let self = self, let http = response as? HTTPURLResponse else {
                completion?(nil)
                return
            }
            if http.statusCode == 304 {
                completion?(self.config)
                return
            }
            guard http.statusCode == 200, let data = data else {
                completion?(nil)
                return
            }
            if let decoded = try? JSONDecoder().decode(RemoteConfig.self, from: data) {
                self.lock.lock()
                self.currentConfig = decoded
                if let nextEtag = http.value(forHTTPHeaderField: "ETag") {
                    self.etag = nextEtag
                }
                self.lock.unlock()
                completion?(decoded)
            } else {
                completion?(nil)
            }
        }
        task.resume()
    }
}
