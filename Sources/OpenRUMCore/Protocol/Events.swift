import Foundation

public enum LogLevel: String, Codable, Sendable {
    case trace
    case debug
    case info
    case warn
    case error
    case fatal
}

public enum BreadcrumbLevel: String, Codable, Sendable {
    case debug
    case info
    case warning
    case error
}

public struct Breadcrumb: Codable, Equatable, Sendable {
    public let timestamp: String
    public let category: String
    public let message: String
    public let level: BreadcrumbLevel?
    public let data: [String: String]?

    public init(
        timestamp: Date = Date(),
        category: String,
        message: String,
        level: BreadcrumbLevel? = .info,
        data: [String: String]? = nil
    ) {
        self.timestamp = ISO8601Timestamp.format(timestamp)
        self.category = String(category.prefix(64))
        self.message = String(message.prefix(512))
        self.level = level
        self.data = data.flatMap { sanitizeAttributes($0) }
    }
}

public struct ErrorDetail: Codable, Equatable, Sendable {
    public let name: String
    public let message: String
    public let stack: String?
    public let handled: Bool
    public let mechanism: String?

    public init(
        name: String,
        message: String,
        stack: String? = nil,
        handled: Bool,
        mechanism: String? = nil
    ) {
        let safeName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = String((safeName.isEmpty ? "Error" : safeName).prefix(128))
        self.message = String(message.prefix(2048))
        self.stack = stack.map { String($0.prefix(65536)) }
        self.handled = handled
        self.mechanism = mechanism.map { String($0.prefix(64)) }
    }
}

public struct PageViewEvent: Codable, Equatable, Sendable {
    public let eventId: String
    public let type: String
    public let timestamp: String
    public let sampleRate: Double?
    public let navigationType: String

    enum CodingKeys: String, CodingKey {
        case eventId = "event_id"
        case type
        case timestamp
        case sampleRate = "sample_rate"
        case navigationType = "navigation_type"
    }

    public init(
        eventId: String = UUID().uuidString.lowercased(),
        timestamp: Date = Date(),
        sampleRate: Double? = nil,
        navigationType: String = "screen_change"
    ) {
        self.eventId = eventId
        self.type = "page_view"
        self.timestamp = ISO8601Timestamp.format(timestamp)
        self.sampleRate = sampleRate
        self.navigationType = navigationType
    }
}

public struct ErrorEvent: Codable, Equatable, Sendable {
    public let eventId: String
    public let type: String
    public let timestamp: String
    public let sampleRate: Double?
    public let error: ErrorDetail
    public let repeatCount: Int?
    public let sessionSampled: Bool?
    public let fingerprint: [String]?
    public let breadcrumbs: [Breadcrumb]?

    enum CodingKeys: String, CodingKey {
        case eventId = "event_id"
        case type
        case timestamp
        case sampleRate = "sample_rate"
        case error
        case repeatCount = "repeat_count"
        case sessionSampled = "session_sampled"
        case fingerprint
        case breadcrumbs
    }

    public init(
        eventId: String = UUID().uuidString.lowercased(),
        timestamp: Date = Date(),
        sampleRate: Double? = nil,
        error: ErrorDetail,
        repeatCount: Int? = nil,
        sessionSampled: Bool? = nil,
        fingerprint: [String]? = nil,
        breadcrumbs: [Breadcrumb]? = nil
    ) {
        self.eventId = eventId
        self.type = "error"
        self.timestamp = ISO8601Timestamp.format(timestamp)
        self.sampleRate = sampleRate
        self.error = error
        self.repeatCount = repeatCount.map { max(1, min(1_000_000, $0)) }
        self.sessionSampled = sessionSampled
        self.fingerprint = fingerprint.map { Array($0.prefix(10)).map { String($0.prefix(128)) } }
        self.breadcrumbs = breadcrumbs.map { Array($0.suffix(50)) }
    }
}

public struct APIRequestDetail: Codable, Equatable, Sendable {
    public let method: String
    public let url: String
    public let status: Int?
    public let durationMs: Double
    public let transferSize: Int?
    public let failure: String?
    public let requestHeaders: [String: String]?
    public let responseHeaders: [String: String]?
    public let requestBody: String?
    public let responseBody: String?

    enum CodingKeys: String, CodingKey {
        case method
        case url
        case status
        case durationMs = "duration_ms"
        case transferSize = "transfer_size"
        case failure
        case requestHeaders = "request_headers"
        case responseHeaders = "response_headers"
        case requestBody = "request_body"
        case responseBody = "response_body"
    }

    public init(
        method: String,
        url: String,
        status: Int? = nil,
        durationMs: Double,
        transferSize: Int? = nil,
        failure: String? = nil,
        requestHeaders: [String: String]? = nil,
        responseHeaders: [String: String]? = nil,
        requestBody: String? = nil,
        responseBody: String? = nil
    ) {
        let upper = method.uppercased()
        let allowed: Set<String> = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]
        self.method = allowed.contains(upper) ? upper : "GET"
        self.url = String(url.prefix(2048))
        self.status = status.map { max(0, min(599, $0)) }
        self.durationMs = max(0, min(3_600_000, durationMs))
        self.transferSize = transferSize.map { max(0, $0) }
        self.failure = failure
        self.requestHeaders = requestHeaders.flatMap { sanitizeAttributes($0) }
        self.responseHeaders = responseHeaders.flatMap { sanitizeAttributes($0) }
        self.requestBody = requestBody.map { String($0.prefix(8192)) }
        self.responseBody = responseBody.map { String($0.prefix(8192)) }
    }
}

public struct APIEvent: Codable, Equatable, Sendable {
    public let eventId: String
    public let type: String
    public let timestamp: String
    public let sampleRate: Double?
    public let request: APIRequestDetail

    enum CodingKeys: String, CodingKey {
        case eventId = "event_id"
        case type
        case timestamp
        case sampleRate = "sample_rate"
        case request
    }

    public init(
        eventId: String = UUID().uuidString.lowercased(),
        timestamp: Date = Date(),
        sampleRate: Double? = nil,
        request: APIRequestDetail
    ) {
        self.eventId = eventId
        self.type = "api"
        self.timestamp = ISO8601Timestamp.format(timestamp)
        self.sampleRate = sampleRate
        self.request = request
    }
}

public struct CustomEvent: Codable, Equatable, Sendable {
    public let eventId: String
    public let type: String
    public let timestamp: String
    public let sampleRate: Double?
    public let name: String
    public let attributes: [String: String]?
    public let measurements: [String: Double]?

    enum CodingKeys: String, CodingKey {
        case eventId = "event_id"
        case type
        case timestamp
        case sampleRate = "sample_rate"
        case name
        case attributes
        case measurements
    }

    public init(
        eventId: String = UUID().uuidString.lowercased(),
        timestamp: Date = Date(),
        sampleRate: Double? = nil,
        name: String,
        attributes: [String: String]? = nil,
        measurements: [String: Double]? = nil
    ) {
        let safeName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.eventId = eventId
        self.type = "custom"
        self.timestamp = ISO8601Timestamp.format(timestamp)
        self.sampleRate = sampleRate
        self.name = String((safeName.isEmpty ? "custom_event" : safeName).prefix(80))
        self.attributes = attributes.flatMap { sanitizeAttributes($0) }
        self.measurements = measurements.flatMap { sanitizeMeasurements($0) }
    }
}

public struct LogEvent: Codable, Equatable, Sendable {
    public let eventId: String
    public let type: String
    public let timestamp: String
    public let sampleRate: Double?
    public let level: LogLevel
    public let message: String
    public let logger: String?
    public let attributes: [String: String]?

    enum CodingKeys: String, CodingKey {
        case eventId = "event_id"
        case type
        case timestamp
        case sampleRate = "sample_rate"
        case level
        case message
        case logger
        case attributes
    }

    public init(
        eventId: String = UUID().uuidString.lowercased(),
        timestamp: Date = Date(),
        sampleRate: Double? = nil,
        level: LogLevel,
        message: String,
        logger: String? = nil,
        attributes: [String: String]? = nil
    ) {
        let safeMessage = message.isEmpty ? "(empty)" : message
        self.eventId = eventId
        self.type = "log"
        self.timestamp = ISO8601Timestamp.format(timestamp)
        self.sampleRate = sampleRate
        self.level = level
        self.message = String(safeMessage.prefix(4096))
        self.logger = logger.map { String($0.prefix(80)) }
        self.attributes = attributes.flatMap { sanitizeAttributes($0) }
    }
}

public enum MobileVitalName: String, Codable, Sendable {
    case appStartCold = "APP_START_COLD"
    case appStartWarm = "APP_START_WARM"
    case ttid = "TTID"
    case ttfd = "TTFD"
    case slowFrameRate = "SLOW_FRAME_RATE"
    case frozenFrameRate = "FROZEN_FRAME_RATE"
}

public enum VitalRating: String, Codable, Sendable {
    case good
    case needsImprovement = "needs-improvement"
    case poor
}

public struct MobileVitalMetric: Codable, Equatable, Sendable {
    public let name: MobileVitalName
    public let value: Double
    public let delta: Double?
    public let rating: VitalRating

    public init(name: MobileVitalName, value: Double, delta: Double? = nil, rating: VitalRating) {
        self.name = name
        self.value = max(0, value)
        self.delta = delta
        self.rating = rating
    }

    public static func rating(for name: MobileVitalName, value: Double) -> VitalRating {
        switch name {
        case .appStartCold:
            return value <= 1500 ? .good : (value <= 3000 ? .needsImprovement : .poor)
        case .appStartWarm, .ttid:
            return value <= 500 ? .good : (value <= 1200 ? .needsImprovement : .poor)
        case .ttfd:
            return value <= 1000 ? .good : (value <= 2500 ? .needsImprovement : .poor)
        case .slowFrameRate:
            return value <= 0.05 ? .good : (value <= 0.15 ? .needsImprovement : .poor)
        case .frozenFrameRate:
            return value <= 0.005 ? .good : (value <= 0.02 ? .needsImprovement : .poor)
        }
    }
}

public struct MobileVitalEvent: Codable, Equatable, Sendable {
    public let eventId: String
    public let type: String
    public let timestamp: String
    public let sampleRate: Double?
    public let metric: MobileVitalMetric

    enum CodingKeys: String, CodingKey {
        case eventId = "event_id"
        case type
        case timestamp
        case sampleRate = "sample_rate"
        case metric
    }

    public init(
        eventId: String = UUID().uuidString.lowercased(),
        timestamp: Date = Date(),
        sampleRate: Double? = nil,
        metric: MobileVitalMetric
    ) {
        self.eventId = eventId
        self.type = "mobile_vital"
        self.timestamp = ISO8601Timestamp.format(timestamp)
        self.sampleRate = sampleRate
        self.metric = metric
    }
}

public enum OpenRUMEvent: Equatable, Sendable {
    case pageView(PageViewEvent)
    case error(ErrorEvent)
    case api(APIEvent)
    case custom(CustomEvent)
    case log(LogEvent)
    case mobileVital(MobileVitalEvent)

    public var isHighPriority: Bool {
        switch self {
        case .error: return true
        default: return false
        }
    }
}

extension OpenRUMEvent: Codable {
    enum TypeKey: String, CodingKey {
        case type
    }

    public func encode(to encoder: Encoder) throws {
        switch self {
        case .pageView(let e): try e.encode(to: encoder)
        case .error(let e): try e.encode(to: encoder)
        case .api(let e): try e.encode(to: encoder)
        case .custom(let e): try e.encode(to: encoder)
        case .log(let e): try e.encode(to: encoder)
        case .mobileVital(let e): try e.encode(to: encoder)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: TypeKey.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "page_view": self = .pageView(try PageViewEvent(from: decoder))
        case "error": self = .error(try ErrorEvent(from: decoder))
        case "api": self = .api(try APIEvent(from: decoder))
        case "custom": self = .custom(try CustomEvent(from: decoder))
        case "log": self = .log(try LogEvent(from: decoder))
        case "mobile_vital": self = .mobileVital(try MobileVitalEvent(from: decoder))
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type,
                in: container,
                debugDescription: "Unsupported OpenRUM event type: \(type)"
            )
        }
    }
}
