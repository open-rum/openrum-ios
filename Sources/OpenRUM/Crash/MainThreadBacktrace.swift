import Darwin
import Foundation

/// Captures a backtrace of a target Mach thread (typically the main thread during an App Hang)
/// by briefly suspending it, reading its register state, walking the frame pointer chain,
/// resuming it immediately, and formatting addresses via `dladdr()`.
enum MainThreadBacktrace {
    private static let lock = NSLock()
    private static var mainMachThread: thread_t = 0

    static func registerCurrentThreadAsMain() {
        let tid = mach_thread_self()
        lock.lock()
        mainMachThread = tid
        lock.unlock()
    }

    static func captureMainThreadStack(maxFrames: Int = 48) -> String? {
        lock.lock()
        let target = mainMachThread
        lock.unlock()
        guard target != 0 else { return nil }
        // Never suspend ourselves.
        if target == mach_thread_self() {
            return Thread.callStackSymbols.joined(separator: "\n")
        }

        let pcs = captureProgramCounters(thread: target, maxFrames: maxFrames)
        guard !pcs.isEmpty else { return nil }
        return formatBacktrace(addresses: pcs)
    }

    private static func captureProgramCounters(thread: thread_t, maxFrames: Int) -> [UInt64] {
        guard thread_suspend(thread) == KERN_SUCCESS else { return [] }
        defer { _ = thread_resume(thread) }

        var pcs: [UInt64] = []
        pcs.reserveCapacity(maxFrames)

        #if arch(arm64)
        var state = arm_thread_state64_t()
        var count = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<UInt32>.size)
        let kr = withUnsafeMutablePointer(to: &state) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                thread_get_state(thread, ARM_THREAD_STATE64, rebound, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return [] }

        let pc = state.__pc
        let lr = state.__lr
        var fp = state.__fp
        if pc != 0 { pcs.append(pc) }
        if lr != 0 && lr != pc { pcs.append(lr) }

        var depth = 0
        while fp != 0 && depth < maxFrames && pcs.count < maxFrames {
            // Frame pointer must be 8-byte aligned and in a valid user-space range.
            guard (fp & 0x7) == 0, fp > 0x10000 else { break }
            var frame: (UInt64, UInt64) = (0, 0)
            var outSize: vm_size_t = 0
            let readStatus = withUnsafeMutablePointer(to: &frame) { framePtr in
                vm_read_overwrite(
                    mach_task_self_,
                    vm_address_t(fp),
                    vm_size_t(MemoryLayout<(UInt64, UInt64)>.size),
                    vm_address_t(bitPattern: framePtr),
                    &outSize
                )
            }
            guard readStatus == KERN_SUCCESS, outSize == MemoryLayout<(UInt64, UInt64)>.size else { break }
            let nextFP = frame.0
            let returnAddr = frame.1
            if returnAddr != 0 {
                // Strip arm64e pointer authentication bits if present.
                pcs.append(returnAddr & 0x0000_007F_FFFF_FFFF)
            }
            if nextFP <= fp { break }
            fp = nextFP
            depth += 1
        }
        #elseif arch(x86_64)
        var state = x86_thread_state64_t()
        var count = mach_msg_type_number_t(MemoryLayout<x86_thread_state64_t>.size / MemoryLayout<UInt32>.size)
        let kr = withUnsafeMutablePointer(to: &state) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                thread_get_state(thread, x86_THREAD_STATE64, rebound, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return [] }

        if state.__rip != 0 { pcs.append(state.__rip) }
        var fp = state.__rbp
        var depth = 0
        while fp != 0 && depth < maxFrames && pcs.count < maxFrames {
            guard (fp & 0x7) == 0, fp > 0x10000 else { break }
            var frame: (UInt64, UInt64) = (0, 0)
            var outSize: vm_size_t = 0
            let readStatus = withUnsafeMutablePointer(to: &frame) { framePtr in
                vm_read_overwrite(
                    mach_task_self_,
                    vm_address_t(fp),
                    vm_size_t(MemoryLayout<(UInt64, UInt64)>.size),
                    vm_address_t(bitPattern: framePtr),
                    &outSize
                )
            }
            guard readStatus == KERN_SUCCESS, outSize == MemoryLayout<(UInt64, UInt64)>.size else { break }
            let nextFP = frame.0
            let returnAddr = frame.1
            if returnAddr != 0 { pcs.append(returnAddr) }
            if nextFP <= fp { break }
            fp = nextFP
            depth += 1
        }
        #endif

        return pcs
    }

    static func formatBacktrace(addresses: [UInt64]) -> String {
        var lines: [String] = []
        lines.reserveCapacity(addresses.count)
        for (index, addr) in addresses.enumerated() {
            var info = Dl_info()
            let ptr = UnsafeRawPointer(bitPattern: UInt(addr))
            if let ptr = ptr, dladdr(ptr, &info) != 0 {
                let imagePath = info.dli_fname.map { String(cString: $0) } ?? "unknown"
                let imageName = (imagePath as NSString).lastPathComponent
                let baseAddr = info.dli_fbase.map { UInt64(UInt(bitPattern: $0)) } ?? 0
                if let sname = info.dli_sname {
                    let symName = String(cString: sname)
                    let symAddr = info.dli_saddr.map { UInt64(UInt(bitPattern: $0)) } ?? baseAddr
                    let offset = addr >= symAddr ? addr - symAddr : 0
                    lines.append(String(format: "%-3d %-35s 0x%016llx %@ + %llu", index, (imageName as NSString).utf8String!, addr, symName, offset))
                } else {
                    let offset = addr >= baseAddr ? addr - baseAddr : 0
                    lines.append(String(format: "%-3d %-35s 0x%016llx 0x%llx + %llu", index, (imageName as NSString).utf8String!, addr, baseAddr, offset))
                }
            } else {
                lines.append(String(format: "%-3d %-35s 0x%016llx 0x%llx + 0", index, ("unknown" as NSString).utf8String!, addr, addr))
            }
        }
        return lines.joined(separator: "\n")
    }
}
