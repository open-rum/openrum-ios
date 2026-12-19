import Foundation
import OpenRUMCore

/// `URLProtocol` instrumentation for recording `api` events and injecting W3C
/// `traceparent` headers into `URLSession` requests without global swizzling.
public final class OpenRUMURLProtocol: URLProtocol, URLSessionDataDelegate, @unchecked Sendable {
    private static let handledKey = "dev.openrum.urlprotocol.handled"
    private static let lock = NSLock()
    private static weak var activeClient: OpenRUMClient?

    private var internalSession: URLSession?
    private var dataTask: URLSessionDataTask?
    private var startTime: Date = Date()
    private var responseStatus: Int?
    private var transferSize: Int = 0
    private var responseHeaders: [String: String] = [:]

    static func attach(client: OpenRUMClient?) {
        lock.lock()
        activeClient = client
        lock.unlock()
    }

    private static var currentClient: OpenRUMClient? {
        lock.lock()
        defer { lock.unlock() }
        return activeClient
    }

    public override class func canInit(with request: URLRequest) -> Bool {
        guard URLProtocol.property(forKey: handledKey, in: request) == nil else {
            return false
        }
        guard let url = request.url, let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else {
            return false
        }
        // Never instrument OpenRUM's own ingest or config traffic.
        if let client = currentClient {
            if url.host == client.dsn.endpointURL.host &&
                (url.path == client.dsn.endpointURL.path || url.path == client.dsn.configURL.path) {
                return false
            }
        }
        return true
    }

    public override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        return request
    }

    public override func startLoading() {
        guard let mutable = (request as NSURLRequest).mutableCopy() as? NSMutableURLRequest else {
            return
        }
        URLProtocol.setProperty(true, forKey: Self.handledKey, in: mutable)
        startTime = Date()

        if let client = Self.currentClient, let url = mutable.url,
           client.scrubber.matchesTraceTarget(url: url, targets: client.options.tracePropagationTargets),
           mutable.value(forHTTPHeaderField: "traceparent") == nil {
            let trace = client.scrubber.makeTraceparent()
            mutable.setValue(trace.header, forHTTPHeaderField: "traceparent")
        }

        let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        internalSession = session
        let task = session.dataTask(with: mutable as URLRequest)
        dataTask = task
        task.resume()
    }

    public override func stopLoading() {
        dataTask?.cancel()
        dataTask = nil
        internalSession?.invalidateAndCancel()
        internalSession = nil
    }

    public func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        if let http = response as? HTTPURLResponse {
            responseStatus = http.statusCode
            var headers: [String: String] = [:]
            for (k, v) in http.allHeaderFields {
                headers[String(describing: k)] = String(describing: v)
            }
            responseHeaders = headers
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        completionHandler(.allow)
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        transferSize += data.count
        client?.urlProtocol(self, didLoad: data)
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let durationMs = max(0, Date().timeIntervalSince(startTime) * 1000.0)
        if let error = error {
            client?.urlProtocol(self, didFailWithError: error)
        } else {
            client?.urlProtocolDidFinishLoading(self)
        }

        if let rumClient = Self.currentClient, let url = request.url?.absoluteString {
            let failure = Self.classifyFailure(status: responseStatus, error: error)
            rumClient.captureAPI(
                method: request.httpMethod ?? "GET",
                url: url,
                status: responseStatus,
                durationMs: durationMs,
                transferSize: transferSize > 0 ? transferSize : nil,
                failure: failure
            )
        }

        internalSession?.finishTasksAndInvalidate()
        internalSession = nil
    }

    static func classifyFailure(status: Int?, error: Error?) -> String? {
        if let err = error as NSError? {
            if err.domain == NSURLErrorDomain {
                switch err.code {
                case NSURLErrorTimedOut:
                    return "timeout"
                case NSURLErrorCancelled:
                    return "abort"
                default:
                    return "network"
                }
            }
            return "network"
        }
        if let status = status, status >= 400 {
            return "http"
        }
        return nil
    }
}
