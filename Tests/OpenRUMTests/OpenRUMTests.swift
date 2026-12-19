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

    @Test("OOMDetector flags foreground unclean exits and ignores clean exits, crashes, and upgrades")
    func oomDetectorHeuristics() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("openrum-oom-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let dsn = try #require(DSN(string: "https://orr_pk_oom@rum.example.com/ingest/v1/envelope"))
        let options = OpenRUMOptions()
        options.dsn = dsn.rawValue
        let queue = FileEventQueue(directory: dir)
        let client = OpenRUMClient(dsn: dsn, options: options, queue: queue)
        client.setOnline(false)

        // First launch: stays in foreground, never marks clean exit -> simulated OS kill.
        let launch1 = OOMDetector(cacheDirectory: dir, appVersion: "1.0(1)", osVersion: "18.2", debuggerAttached: false)
        #expect(!launch1.checkPreviousLaunchAndStart(client: client, hadSignalCrash: false))
        launch1.markScreen("/checkout")

        // Second launch with same app/OS version: detects probable FOOM!
        let launch2 = OOMDetector(cacheDirectory: dir, appVersion: "1.0(1)", osVersion: "18.2", debuggerAttached: false)
        #expect(launch2.checkPreviousLaunchAndStart(client: client, hadSignalCrash: false))

        let pending = queue.pendingFiles()
        #expect(pending.count == 1)
        let data = try #require(queue.readData(at: pending[0]))
        let envelope = try JSONDecoder().decode(Envelope.self, from: data)
        guard case .error(let oomEvent) = envelope.events.first else {
            Issue.record("Expected OOM error event")
            client.close()
            return
        }
        #expect(oomEvent.error.name == "WatchdogTermination")
        #expect(oomEvent.error.mechanism == "ios.oom")
        #expect(oomEvent.error.message.contains("/checkout"))

        // Clean exit must not trigger FOOM on next launch.
        launch2.markCleanExit()
        let launch3 = OOMDetector(cacheDirectory: dir, appVersion: "1.0(1)", osVersion: "18.2", debuggerAttached: false)
        #expect(!launch3.checkPreviousLaunchAndStart(client: client, hadSignalCrash: false))

        // App upgrade must not trigger FOOM even if previous exit was unclean.
        let launch4 = OOMDetector(cacheDirectory: dir, appVersion: "1.1(2)", osVersion: "18.2", debuggerAttached: false)
        #expect(!launch4.checkPreviousLaunchAndStart(client: client, hadSignalCrash: false))
        client.close()
    }

    @Test("ObjC bridge starts, configures, and closes cleanly")
    func objcBridgeLifecycle() {
        OpenRUMObjC.close()
        defer { OpenRUMObjC.close() }

        let options = OpenRUMOptions()
        options.dsn = "https://orr_pk_objc@rum.example.com/ingest/v1/envelope"
        options.environment = "production"
        options.enableAutomaticCrashReporting = false
        options.enableAppHangDetection = false
        options.enableOOMDetection = false
        options.enableMetricKit = false

        #expect(OpenRUMObjC.start(options: options))
        #expect(OpenRUMObjC.isStarted)
        OpenRUMObjC.setUser("objc-user")
        OpenRUMObjC.setTag("lang", value: "objc")
        OpenRUMObjC.setScreen("/objc", title: "ObjC Screen")
        OpenRUMObjC.captureEvent(name: "objc_tap", attributes: ["btn": "buy"], measurements: ["amount": NSNumber(value: 19.9)])
        OpenRUMObjC.close()
        #expect(!OpenRUMObjC.isStarted)
    }

    @Test("ViewControllerTracker filters UIKit/SwiftUI system classes")
    func viewControllerFilter() {
        #expect(ViewControllerTracker.shouldTrack(className: "CheckoutViewController"))
        #if canImport(UIKit)
        #expect(!ViewControllerTracker.shouldTrack(className: "UINavigationController"))
        #expect(!ViewControllerTracker.shouldTrack(className: "_UIInputWindowController"))
        #endif
    }
}
