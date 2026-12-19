import Foundation
import OpenRUMCore
#if canImport(QuartzCore) && canImport(UIKit)
import QuartzCore

final class FrameMetricsTracker: NSObject {
    private weak var client: OpenRUMClient?
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private var totalFrames: Int = 0
    private var slowFrames: Int = 0
    private var frozenFrames: Int = 0

    init(client: OpenRUMClient) {
        self.client = client
        super.init()
    }

    func start() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.displayLink == nil else { return }
            let link = CADisplayLink(target: self, selector: #selector(self.onFrame(_:)))
            link.add(to: .main, forMode: .common)
            self.displayLink = link
        }
    }

    func flushAndReset() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.totalFrames > 0 else { return }
            let total = Double(self.totalFrames)
            let slowRate = Double(self.slowFrames) / total
            let frozenRate = Double(self.frozenFrames) / total
            self.totalFrames = 0
            self.slowFrames = 0
            self.frozenFrames = 0
            self.lastTimestamp = 0

            self.client?.captureMobileVital(name: .slowFrameRate, value: slowRate)
            self.client?.captureMobileVital(name: .frozenFrameRate, value: frozenRate)
        }
    }

    func stop() {
        DispatchQueue.main.async { [weak self] in
            self?.displayLink?.invalidate()
            self?.displayLink = nil
            self?.lastTimestamp = 0
        }
    }

    @objc private func onFrame(_ link: CADisplayLink) {
        defer { lastTimestamp = link.timestamp }
        guard lastTimestamp > 0 else { return }

        let actualDuration = link.timestamp - lastTimestamp
        let expectedDuration = max(0.004, link.targetTimestamp - link.timestamp)
        totalFrames += 1

        if actualDuration >= 0.700 {
            frozenFrames += 1
            slowFrames += 1
        } else if actualDuration > expectedDuration * 1.15 {
            slowFrames += 1
        }
    }
}
#else
final class FrameMetricsTracker {
    init(client: OpenRUMClient) { _ = client }
    func start() {}
    func flushAndReset() {}
    func stop() {}
}
#endif
