import Darwin
import Foundation

public struct MemoryInfo: Equatable, Sendable {
    public var total: UInt64 = 0
    public var used: UInt64 = 0
    public var cached: UInt64 = 0
    public var swapUsed: UInt64 = 0
    public var swapTotal: UInt64 = 0

    public init() {}
    public var free: UInt64 { total - min(used, total) }

    /// "Used" is Activity Monitor's formula: app memory + wired + compressed.
    public static func current() -> MemoryInfo {
        var info = MemoryInfo()
        info.total = ProcessInfo.processInfo.physicalMemory

        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        if kr == KERN_SUCCESS {
            let page = UInt64(getpagesize())
            let `internal` = UInt64(stats.internal_page_count), purgeable = UInt64(stats.purgeable_count)
            let app = `internal` - min(purgeable, `internal`)
            info.used = min((app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page, info.total)
            info.cached = (UInt64(stats.external_page_count) + purgeable) * page
        }

        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 {
            info.swapUsed = swap.xsu_used
            info.swapTotal = swap.xsu_total
        }
        return info
    }
}
