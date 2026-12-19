import Foundation

public struct QueuedEnvelopeFile: Equatable, Sendable {
    public let url: URL
    public let isCrash: Bool
    public let sizeBytes: Int
}

public final class FileEventQueue: @unchecked Sendable {
    private let lock = NSLock()
    private let directory: URL
    private let maxFiles: Int
    private let maxBytes: Int
    private let fileManager: FileManager

    public init(
        directory: URL,
        maxFiles: Int = 100,
        maxBytes: Int = 10 * 1024 * 1024,
        fileManager: FileManager = .default
    ) {
        self.directory = directory
        self.maxFiles = max(1, maxFiles)
        self.maxBytes = max(4096, maxBytes)
        self.fileManager = fileManager
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public static func defaultCacheDirectory() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("openrum", isDirectory: true)
    }

    @discardableResult
    public func enqueue(data: Data, isCrash: Bool, timestamp: Date = Date()) -> URL? {
        lock.lock()
        defer { lock.unlock() }

        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let ms = Int64(timestamp.timeIntervalSince1970 * 1000)
        let prefix = isCrash ? "crash" : "batch"
        let filename = "\(prefix)_\(ms)_\(UUID().uuidString.lowercased()).json"
        let target = directory.appendingPathComponent(filename)

        do {
            try data.write(to: target, options: .atomic)
            enforceLimitsLocked()
            return target
        } catch {
            return nil
        }
    }

    /// Returns crash files first (oldest first), followed by regular batches (oldest first).
    public func pendingFiles() -> [QueuedEnvelopeFile] {
        lock.lock()
        defer { lock.unlock() }
        return listFilesLocked()
    }

    public func readData(at file: QueuedEnvelopeFile) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return try? Data(contentsOf: file.url)
    }

    public func remove(_ file: QueuedEnvelopeFile) {
        lock.lock()
        defer { lock.unlock() }
        try? fileManager.removeItem(at: file.url)
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        for item in listFilesLocked() {
            try? fileManager.removeItem(at: item.url)
        }
    }

    private func listFilesLocked() -> [QueuedEnvelopeFile] {
        guard let urls = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let items: [QueuedEnvelopeFile] = urls.compactMap { url in
            let name = url.lastPathComponent
            guard name.hasSuffix(".json"), (name.hasPrefix("crash_") || name.hasPrefix("batch_")) else {
                return nil
            }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return QueuedEnvelopeFile(url: url, isCrash: name.hasPrefix("crash_"), sizeBytes: size)
        }

        return items.sorted { lhs, rhs in
            if lhs.isCrash != rhs.isCrash {
                return lhs.isCrash
            }
            return lhs.url.lastPathComponent < rhs.url.lastPathComponent
        }
    }

    private func enforceLimitsLocked() {
        var items = listFilesLocked()
        var totalBytes = items.reduce(0) { $0 + $1.sizeBytes }

        // Evict oldest regular batch files first; only touch crash files if crashes alone exceed limits.
        while items.count > maxFiles || totalBytes > maxBytes {
            if let batchIdx = items.firstIndex(where: { !$0.isCrash }) {
                let victim = items.remove(at: batchIdx)
                totalBytes -= victim.sizeBytes
                try? fileManager.removeItem(at: victim.url)
            } else if let crashVictim = items.first {
                items.removeFirst()
                totalBytes -= crashVictim.sizeBytes
                try? fileManager.removeItem(at: crashVictim.url)
            } else {
                break
            }
        }
    }
}
