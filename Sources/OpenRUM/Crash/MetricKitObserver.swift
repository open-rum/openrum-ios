import Foundation
import OpenRUMCore
#if canImport(MetricKit) && os(iOS)
import MetricKit

final class MetricKitObserver: NSObject, MXMetricManagerSubscriber {
    private weak var client: OpenRUMClient?

    init(client: OpenRUMClient) {
        self.client = client
        super.init()
        MXMetricManager.shared.add(self)
    }

    deinit {
        MXMetricManager.shared.remove(self)
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        guard let client = client else { return }
        for payload in payloads {
            let ts = payload.timeStampEnd
            if let crashes = payload.crashDiagnostics {
                for crash in crashes {
                    let stack = String(data: crash.callStackTree.jsonRepresentation(), encoding: .utf8)
                    let name = crash.exceptionType.map { "MXCrash(\($0))" } ?? "MXCrashDiagnostic"
                    let message = crash.terminationReason ?? "MetricKit crash diagnostic"
                    client.captureError(
                        name: name,
                        message: message,
                        stack: stack,
                        handled: false,
                        mechanism: "ios.metrickit.crash",
                        timestamp: ts
                    )
                }
            }
            if let hangs = payload.hangDiagnostics {
                for hang in hangs {
                    let stack = String(data: hang.callStackTree.jsonRepresentation(), encoding: .utf8)
                    let ms = hang.hangDuration.converted(to: .milliseconds).value
                    client.captureError(
                        name: "AppHang",
                        message: String(format: "Main thread hung for %.0f ms (MetricKit)", ms),
                        stack: stack,
                        handled: true,
                        mechanism: "ios.metrickit.hang",
                        timestamp: ts
                    )
                }
            }
        }
    }
}
#else
final class MetricKitObserver {
    init(client: OpenRUMClient) { _ = client }
}
#endif
