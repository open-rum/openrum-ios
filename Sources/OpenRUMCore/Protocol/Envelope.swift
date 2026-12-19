import Foundation

public struct Envelope: Codable, Equatable, Sendable {
    public let schemaVersion: String
    public let sentAt: String
    public let sdk: SDKInfo
    public let context: EnvelopeContext
    public let events: [OpenRUMEvent]

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case sentAt = "sent_at"
        case sdk
        case context
        case events
    }

    public init(
        sentAt: Date = Date(),
        sdk: SDKInfo = .current,
        context: EnvelopeContext,
        events: [OpenRUMEvent]
    ) {
        self.schemaVersion = "1.0"
        self.sentAt = ISO8601Timestamp.format(sentAt)
        self.sdk = sdk
        self.context = context
        self.events = Array(events.prefix(100))
    }

    public func encodeJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

public enum ISO8601Timestamp {
    public static func format(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }
}

public func sanitizeAttributes(_ input: [String: String]) -> [String: String]? {
    guard !input.isEmpty else { return nil }
    var out: [String: String] = [:]
    out.reserveCapacity(min(20, input.count))
    for key in input.keys.sorted() {
        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { continue }
        let safeKey = String(trimmedKey.prefix(64))
        let safeVal = String((input[key] ?? "").prefix(512))
        out[safeKey] = safeVal
        if out.count == 20 { break }
    }
    return out.isEmpty ? nil : out
}

public func sanitizeMeasurements(_ input: [String: Double]) -> [String: Double]? {
    guard !input.isEmpty else { return nil }
    var out: [String: Double] = [:]
    out.reserveCapacity(min(20, input.count))
    for key in input.keys.sorted() {
        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty, let value = input[key], value.isFinite else { continue }
        out[String(trimmedKey.prefix(64))] = value
        if out.count == 20 { break }
    }
    return out.isEmpty ? nil : out
}
