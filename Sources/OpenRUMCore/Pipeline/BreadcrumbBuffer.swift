import Foundation

public final class BreadcrumbBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private let capacity: Int
    private var items: [Breadcrumb] = []

    public init(capacity: Int = 50) {
        self.capacity = max(1, min(50, capacity))
    }

    public func add(_ breadcrumb: Breadcrumb) {
        lock.lock()
        defer { lock.unlock() }
        if items.count >= capacity {
            items.removeFirst(items.count - capacity + 1)
        }
        items.append(breadcrumb)
    }

    public func snapshot() -> [Breadcrumb] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        items.removeAll(keepingCapacity: true)
    }
}
