import Foundation
import Testing
@testable import OpenRUM
@testable import OpenRUMCore

@Suite("OpenRUM Runtime", .serialized)
struct OpenRUMTests {
    @Test("OpenRUM.start validates DSN and toggles isStarted cleanly")
    func startValidatesDSN() {
        OpenRUM.close()
        defer { OpenRUM.close() }

        #expect(!OpenRUM.start { $0.dsn = "not-a-dsn" })
        #expect(!OpenRUM.isStarted)

        #expect(OpenRUM.start { options in
            options.dsn = "https://orr_pk_123@rum.example.com/ingest/v1/envelope"
            options.environment = "production"
            options.enableAutomaticCrashReporting = false
            options.enableAppHangDetection = false
            options.enableMetricKit = false
        })
        #expect(OpenRUM.isStarted)
        OpenRUM.close()
        #expect(!OpenRUM.isStarted)
    }

    @Test("OpenRUM.instrument is idempotent on URLSessionConfiguration")
    func instrumentIsIdempotent() {
        let config = URLSessionConfiguration.ephemeral
        OpenRUM.instrument(config)
        OpenRUM.instrument(config)
        let matches = (config.protocolClasses ?? []).filter { $0 == OpenRUMURLProtocol.self }
        #expect(matches.count == 1)
    }

    @Test("DeviceInfoProvider, AppStartTracker, and failure classifier")
    func deviceAndNetworkHelpers() {
        #expect(!DeviceInfoProvider.hardwareModel().isEmpty)
        #expect(AppStartTracker.processStartDate() != nil)
        #expect(OpenRUMURLProtocol.classifyFailure(status: 503, error: nil) == "http")
        #expect(OpenRUMURLProtocol.classifyFailure(status: 200, error: nil) == nil)
        #expect(OpenRUMURLProtocol.classifyFailure(status: nil, error: URLError(.timedOut)) == "timeout")
        #expect(OpenRUMURLProtocol.classifyFailure(status: nil, error: URLError(.cancelled)) == "abort")
    }

    @Test("SignalHandler converts pending raw crash marker into crash error envelope")
    func signalHandlerDeliversRawCrashMarker() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("openrum-sig-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let rawMarker = dir.appendingPathComponent("signal_crash.raw")
        try "SIGNAL:SIGSEGV\n0   ShopApp 0x0000000104a2b1c0 $s7ShopApp4MainyyF + 16\n".write(
            to: rawMarker,
            atomically: true,
            encoding: .utf8
        )

        let dsn = try #require(DSN(string: "https://orr_pk_sig@rum.example.com/ingest/v1/envelope"))
        let options = OpenRUMOptions()
        options.dsn = dsn.rawValue
        let queue = FileEventQueue(directory: dir)
        let client = OpenRUMClient(dsn: dsn, options: options, queue: queue)
        client.setOnline(false)

        SignalHandler.deliverPendingSignalCrash(cacheDirectory: dir, to: client)

        #expect(!FileManager.default.fileExists(atPath: rawMarker.path))
        let pending = queue.pendingFiles()
        #expect(pending.count == 1)
        #expect(pending[0].isCrash)
        let data = try #require(queue.readData(at: pending[0]))
        let envelope = try JSONDecoder().decode(Envelope.self, from: data)
        guard case .error(let errEvent) = envelope.events.first else {
            Issue.record("Expected error event")
            client.close()
            return
        }
        #expect(errEvent.error.name == "SIGSEGV")
        #expect(errEvent.error.mechanism == "ios.signal")
        #expect(!errEvent.error.handled)
        client.close()
    }
}
