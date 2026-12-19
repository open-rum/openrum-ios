import Foundation

public struct DSN: Equatable, Sendable {
    public let rawValue: String
    public let writeKey: String
    public let endpointURL: URL
    public let configURL: URL

    public init?(string: String) {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              let host = components.host, !host.isEmpty,
              let rawUser = components.user, !rawUser.isEmpty,
              components.password == nil || components.password?.isEmpty == true
        else {
            return nil
        }

        let path = components.path.isEmpty ? "/ingest/v1/envelope" : components.path
        guard path.hasSuffix("/envelope") else {
            return nil
        }

        var endpointComponents = URLComponents()
        endpointComponents.scheme = scheme
        endpointComponents.host = host
        endpointComponents.port = components.port
        endpointComponents.path = path

        var configComponents = URLComponents()
        configComponents.scheme = scheme
        configComponents.host = host
        configComponents.port = components.port
        configComponents.path = "/api/v1/sdk/config"

        guard let endpointURL = endpointComponents.url,
              let configURL = configComponents.url
        else {
            return nil
        }

        self.rawValue = trimmed
        self.writeKey = rawUser
        self.endpointURL = endpointURL
        self.configURL = configURL
    }
}
