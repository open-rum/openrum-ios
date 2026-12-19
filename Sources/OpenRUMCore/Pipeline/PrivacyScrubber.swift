import Foundation

public struct PrivacyScrubber: Sendable {
    private static let sensitiveHeaders: Set<String> = [
        "authorization",
        "proxy-authorization",
        "cookie",
        "set-cookie",
        "x-api-key",
        "x-auth-token",
        "x-openrum-key",
        "x-csrf-token",
    ]

    private static let sensitiveQueryKeys: Set<String> = [
        "token",
        "access_token",
        "refresh_token",
        "api_key",
        "apikey",
        "password",
        "passwd",
        "secret",
        "auth",
        "key",
        "session",
    ]

    public init() {}

    public func scrubURL(_ rawURL: String) -> String {
        guard var components = URLComponents(string: rawURL) else {
            return String(rawURL.prefix(2048))
        }
        components.user = nil
        components.password = nil
        if let items = components.queryItems, !items.isEmpty {
            components.queryItems = items.map { item in
                if Self.sensitiveQueryKeys.contains(item.name.lowercased()) {
                    return URLQueryItem(name: item.name, value: "[REDACTED]")
                }
                return item
            }
        }
        return String((components.string ?? rawURL).prefix(2048))
    }

    public func filterHeaders(_ headers: [String: String], allowlist: [String]?) -> [String: String]? {
        guard let allowlist = allowlist, !allowlist.isEmpty else { return nil }
        let allowedLower = Set(allowlist.map { $0.lowercased() })
        var out: [String: String] = [:]
        for (key, value) in headers {
            let lower = key.lowercased()
            if Self.sensitiveHeaders.contains(lower) { continue }
            if allowedLower.contains(lower) {
                out[key] = value
            }
        }
        return sanitizeAttributes(out)
    }

    public func matchesTraceTarget(url: URL, targets: [String]) -> Bool {
        guard !targets.isEmpty, let host = url.host?.lowercased() else { return false }
        for target in targets {
            let clean = target.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if clean.isEmpty { continue }
            if host == clean || host.hasSuffix(".\(clean)") || url.absoluteString.lowercased().contains(clean) {
                return true
            }
        }
        return false
    }

    public func makeTraceparent() -> (header: String, traceId: String, spanId: String) {
        let traceId = randomHex(byteCount: 16)
        let spanId = randomHex(byteCount: 8)
        return ("00-\(traceId)-\(spanId)-01", traceId, spanId)
    }

    private func randomHex(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        for idx in 0..<byteCount {
            bytes[idx] = UInt8.random(in: 0...255)
        }
        if bytes.allSatisfy({ $0 == 0 }) {
            bytes[byteCount - 1] = 1
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}
