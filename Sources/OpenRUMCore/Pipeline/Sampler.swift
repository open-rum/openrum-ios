import Foundation

public struct Sampler: Sendable {
    public init() {}

    /// Deterministic 32-bit FNV-1a session sampling in [0, 1].
    public func isSessionSampled(sessionId: String, rate: Double) -> Bool {
        let clamped = clampRate(rate)
        if clamped <= 0 { return false }
        if clamped >= 1 { return true }
        let hash = fnv1a32(sessionId)
        let normalized = Double(hash) / Double(UInt32.max)
        return normalized < clamped
    }

    public func effectiveRate(localRate: Double, remoteRate: Double?, emergencyRate: Double?) -> Double {
        let base = clampRate(remoteRate ?? localRate)
        if let emergency = emergencyRate {
            return min(base, clampRate(emergency))
        }
        return base
    }

    private func clampRate(_ rate: Double) -> Double {
        guard rate.isFinite else { return 1.0 }
        return max(0.0, min(1.0, rate))
    }

    public func fnv1a32(_ text: String) -> UInt32 {
        var hash: UInt32 = 2166136261
        for byte in text.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 16777619
        }
        return hash
    }
}
