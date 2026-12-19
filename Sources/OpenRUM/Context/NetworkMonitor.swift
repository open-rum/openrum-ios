import Foundation
#if canImport(Network)
import Network
#endif

final class NetworkMonitor: @unchecked Sendable {
    #if canImport(Network)
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "dev.openrum.network", qos: .utility)
    #endif

    func start(onChange: @escaping @Sendable (_ isOnline: Bool, _ networkType: String) -> Void) {
        #if canImport(Network)
        monitor.pathUpdateHandler = { path in
            let online = path.status == .satisfied
            let type: String
            if !online {
                type = "none"
            } else if path.usesInterfaceType(.wifi) {
                type = "wifi"
            } else if path.usesInterfaceType(.cellular) {
                type = "cellular"
            } else if path.usesInterfaceType(.wiredEthernet) {
                type = "ethernet"
            } else {
                type = "unknown"
            }
            onChange(online, type)
        }
        monitor.start(queue: queue)
        #endif
    }

    func stop() {
        #if canImport(Network)
        monitor.cancel()
        #endif
    }
}
