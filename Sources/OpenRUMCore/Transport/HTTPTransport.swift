import Foundation

public enum TransportResult: Equatable, Sendable {
    case accepted
    case drop(statusCode: Int)
    case retry(delaySeconds: TimeInterval, hardStop: Bool)
}

public protocol EnvelopeTransport: Sendable {
    func send(_ payload: Data) -> TransportResult
}

public final class HTTPTransport: EnvelopeTransport, @unchecked Sendable {
    private let dsn: DSN
    private let session: URLSession
    private let lock = NSLock()
    private var consecutiveFailures: Int = 0
    private let maxBackoffSeconds: TimeInterval = 60.0

    public init(dsn: DSN, session: URLSession? = nil) {
        self.dsn = dsn
        if let session = session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 15
            config.timeoutIntervalForResource = 30
            self.session = URLSession(configuration: config)
        }
    }

    public func send(_ payload: Data) -> TransportResult {
        var request = URLRequest(url: dsn.endpointURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(dsn.writeKey, forHTTPHeaderField: "X-OpenRUM-Key")

        if payload.count >= 256, let compressed = Gzip.compress(payload) {
            request.httpBody = compressed
            request.setValue("gzip", forHTTPHeaderField: "Content-Encoding")
        } else {
            request.httpBody = payload
        }

        let semaphore = DispatchSemaphore(value: 0)
        var outcome: TransportResult = .retry(delaySeconds: nextBackoff(), hardStop: false)

        let task = session.dataTask(with: request) { [weak self] _, response, error in
            defer { semaphore.signal() }
            guard let self = self else { return }

            if error != nil {
                outcome = .retry(delaySeconds: self.nextBackoff(), hardStop: false)
                return
            }

            guard let http = response as? HTTPURLResponse else {
                outcome = .retry(delaySeconds: self.nextBackoff(), hardStop: false)
                return
            }

            let pressure = http.value(forHTTPHeaderField: "X-OpenRUM-Storage-Pressure")?.lowercased()
            let hardStop = pressure == "hard-stop"

            switch http.statusCode {
            case 200...299:
                self.resetBackoff()
                outcome = .accepted
            case 429, 500...599:
                let retryAfter = Self.parseRetryAfter(http.value(forHTTPHeaderField: "Retry-After"))
                let delay = max(retryAfter ?? 0, self.nextBackoff())
                outcome = .retry(delaySeconds: min(self.maxBackoffSeconds, delay), hardStop: hardStop)
            case 400...499:
                // Client validation / auth rejection: do not loop forever on bad payloads.
                self.resetBackoff()
                outcome = .drop(statusCode: http.statusCode)
            default:
                outcome = .retry(delaySeconds: self.nextBackoff(), hardStop: hardStop)
            }
        }
        task.resume()
        _ = semaphore.wait(timeout: .now() + 20)
        return outcome
    }

    private func resetBackoff() {
        lock.lock()
        consecutiveFailures = 0
        lock.unlock()
    }

    private func nextBackoff() -> TimeInterval {
        lock.lock()
        consecutiveFailures += 1
        let attempt = consecutiveFailures
        lock.unlock()
        let raw = pow(2.0, Double(min(attempt - 1, 6)))
        return min(maxBackoffSeconds, raw)
    }

    public static func parseRetryAfter(_ header: String?) -> TimeInterval? {
        guard let raw = header?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if let seconds = TimeInterval(raw), seconds >= 0 {
            return seconds
        }
        return nil
    }
}
