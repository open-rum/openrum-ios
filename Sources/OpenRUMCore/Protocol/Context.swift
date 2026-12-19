import Foundation

public struct SDKInfo: Codable, Equatable, Sendable {
    public let name: String
    public let version: String

    public static let current = SDKInfo(name: "openrum-ios", version: "0.1.0")

    public init(name: String, version: String) {
        self.name = String(name.prefix(64))
        self.version = String(version.prefix(32))
    }
}

public struct PageContext: Codable, Equatable, Sendable {
    public let url: String
    public let route: String?
    public let title: String?
    public let referrer: String?

    public init(url: String, route: String? = nil, title: String? = nil, referrer: String? = nil) {
        self.url = String(url.prefix(2048))
        self.route = route.map { String($0.prefix(512)) }
        self.title = title.map { String($0.prefix(512)) }
        self.referrer = referrer.map { String($0.prefix(2048)) }
    }
}

public struct DeviceContext: Codable, Equatable, Sendable {
    public let manufacturer: String?
    public let model: String?
    public let osName: String?
    public let osVersion: String?
    public let deviceType: String?
    public let screenWidth: Int?
    public let screenHeight: Int?
    public let locale: String?
    public let networkType: String?

    enum CodingKeys: String, CodingKey {
        case manufacturer
        case model
        case osName = "os_name"
        case osVersion = "os_version"
        case deviceType = "device_type"
        case screenWidth = "screen_width"
        case screenHeight = "screen_height"
        case locale
        case networkType = "network_type"
    }

    public init(
        manufacturer: String? = "Apple",
        model: String? = nil,
        osName: String? = "iOS",
        osVersion: String? = nil,
        deviceType: String? = "mobile",
        screenWidth: Int? = nil,
        screenHeight: Int? = nil,
        locale: String? = nil,
        networkType: String? = "unknown"
    ) {
        self.manufacturer = manufacturer.map { String($0.prefix(64)) }
        self.model = model.map { String($0.prefix(64)) }
        self.osName = osName.map { String($0.prefix(32)) }
        self.osVersion = osVersion.map { String($0.prefix(32)) }
        self.deviceType = deviceType
        self.screenWidth = screenWidth.map { max(0, min(16384, $0)) }
        self.screenHeight = screenHeight.map { max(0, min(16384, $0)) }
        self.locale = locale.map { String($0.prefix(32)) }
        self.networkType = networkType
    }
}

public struct AppContext: Codable, Equatable, Sendable {
    public let packageName: String?
    public let versionName: String?
    public let versionCode: String?
    public let buildType: String?
    public let mappingUUID: String?
    public let inForeground: Bool?

    enum CodingKeys: String, CodingKey {
        case packageName = "package_name"
        case versionName = "version_name"
        case versionCode = "version_code"
        case buildType = "build_type"
        case mappingUUID = "mapping_uuid"
        case inForeground = "in_foreground"
    }

    public init(
        packageName: String? = nil,
        versionName: String? = nil,
        versionCode: String? = nil,
        buildType: String? = nil,
        mappingUUID: String? = nil,
        inForeground: Bool? = nil
    ) {
        self.packageName = packageName.map { String($0.prefix(128)) }
        self.versionName = versionName.map { String($0.prefix(64)) }
        self.versionCode = versionCode.map { String($0.prefix(32)) }
        self.buildType = buildType.map { String($0.prefix(32)) }
        self.mappingUUID = mappingUUID.map { String($0.prefix(64)) }
        self.inForeground = inForeground
    }
}

public struct TraceContext: Codable, Equatable, Sendable {
    public let traceId: String
    public let spanId: String?

    enum CodingKeys: String, CodingKey {
        case traceId = "trace_id"
        case spanId = "span_id"
    }

    public init(traceId: String, spanId: String? = nil) {
        self.traceId = traceId
        self.spanId = spanId
    }
}

public struct EnvelopeContext: Codable, Equatable, Sendable {
    public let environment: String
    public let release: String?
    public let dist: String?
    public let sessionId: String
    public let pageId: String
    public let anonymousUserId: String
    public let userId: String?
    public let page: PageContext
    public let device: DeviceContext?
    public let app: AppContext?
    public let trace: TraceContext?
    public let tags: [String: String]?

    enum CodingKeys: String, CodingKey {
        case environment
        case release
        case dist
        case sessionId = "session_id"
        case pageId = "page_id"
        case anonymousUserId = "anonymous_user_id"
        case userId = "user_id"
        case page
        case device
        case app
        case trace
        case tags
    }

    public init(
        environment: String,
        release: String? = nil,
        dist: String? = nil,
        sessionId: String,
        pageId: String,
        anonymousUserId: String,
        userId: String? = nil,
        page: PageContext,
        device: DeviceContext? = nil,
        app: AppContext? = nil,
        trace: TraceContext? = nil,
        tags: [String: String]? = nil
    ) {
        self.environment = String(environment.prefix(64))
        self.release = release.map { String($0.prefix(128)) }
        self.dist = dist.map { String($0.prefix(64)) }
        self.sessionId = sessionId
        self.pageId = pageId
        self.anonymousUserId = String(anonymousUserId.prefix(128))
        self.userId = userId.map { String($0.prefix(128)) }
        self.page = page
        self.device = device
        self.app = app
        self.trace = trace
        self.tags = tags.flatMap { sanitizeAttributes($0) }
    }
}
