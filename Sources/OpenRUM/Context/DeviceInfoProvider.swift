import Foundation
import MachO
import OpenRUMCore
#if canImport(UIKit)
import UIKit
#endif

final class DeviceInfoProvider: @unchecked Sendable {
    private let lock = NSLock()
    private var networkType: String = "unknown"
    private var inForeground: Bool = true
    private let cachedModel: String
    private let cachedMappingUUID: String?

    init() {
        self.cachedModel = Self.hardwareModel()
        self.cachedMappingUUID = Self.mainBinaryUUID()
    }

    @discardableResult
    func updateNetworkType(_ type: String) -> String {
        lock.lock()
        let previous = networkType
        networkType = type
        lock.unlock()
        return previous
    }

    func updateInForeground(_ foreground: Bool) {
        lock.lock()
        inForeground = foreground
        lock.unlock()
    }

    func deviceContext() -> DeviceContext {
        lock.lock()
        let net = networkType
        lock.unlock()

        let locale = Locale.current.identifier.replacingOccurrences(of: "_", with: "-")

        #if canImport(UIKit) && !os(watchOS)
        let osVersion = UIDevice.current.systemVersion
        let osName = UIDevice.current.systemName
        let deviceType: String
        switch UIDevice.current.userInterfaceIdiom {
        case .pad: deviceType = "tablet"
        case .tv: deviceType = "tv"
        case .mac: deviceType = "desktop"
        default: deviceType = "mobile"
        }
        let bounds = UIScreen.main.nativeBounds
        return DeviceContext(
            manufacturer: "Apple",
            model: cachedModel,
            osName: osName,
            osVersion: osVersion,
            deviceType: deviceType,
            screenWidth: Int(bounds.width),
            screenHeight: Int(bounds.height),
            locale: locale,
            networkType: net
        )
        #else
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return DeviceContext(
            manufacturer: "Apple",
            model: cachedModel,
            osName: "macOS",
            osVersion: "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)",
            deviceType: "desktop",
            locale: locale,
            networkType: net
        )
        #endif
    }

    func appContext() -> AppContext {
        lock.lock()
        let fg = inForeground
        lock.unlock()

        let info = Bundle.main.infoDictionary
        let packageName = Bundle.main.bundleIdentifier ?? "unknown.app"
        let versionName = info?["CFBundleShortVersionString"] as? String
        let versionCode = info?["CFBundleVersion"] as? String

        #if DEBUG
        let buildType = "debug"
        #else
        let buildType = "release"
        #endif

        return AppContext(
            packageName: packageName,
            versionName: versionName,
            versionCode: versionCode,
            buildType: buildType,
            mappingUUID: cachedMappingUUID,
            inForeground: fg
        )
    }

    static func hardwareModel() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let mirror = Mirror(reflecting: systemInfo.machine)
        let identifier = mirror.children.reduce(into: "") { acc, element in
            guard let value = element.value as? Int8, value != 0 else { return }
            acc.append(Character(UnicodeScalar(UInt8(value))))
        }
        return identifier.isEmpty ? "Apple" : identifier
    }

    /// Reads the LC_UUID load command of the main executable image for dSYM matching.
    static func mainBinaryUUID() -> String? {
        guard let header = _dyld_get_image_header(0) else { return nil }
        let is64Bit = header.pointee.magic == MH_MAGIC_64 || header.pointee.magic == MH_CIGAM_64
        let headerSize = is64Bit ? MemoryLayout<mach_header_64>.size : MemoryLayout<mach_header>.size
        var cmdPtr = UnsafeRawPointer(header).advanced(by: headerSize)

        for _ in 0..<header.pointee.ncmds {
            let cmd = cmdPtr.assumingMemoryBound(to: load_command.self).pointee
            if cmd.cmd == LC_UUID {
                let uuidCmd = cmdPtr.assumingMemoryBound(to: uuid_command.self).pointee
                let uuid = UUID(uuid: uuidCmd.uuid)
                return uuid.uuidString
            }
            if cmd.cmdsize == 0 { break }
            cmdPtr = cmdPtr.advanced(by: Int(cmd.cmdsize))
        }
        return nil
    }
}
