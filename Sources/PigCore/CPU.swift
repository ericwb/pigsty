import Darwin

/// How busy a core, or the whole machine, was: fractions of the time between
/// two samples.
public struct CoreLoad: Equatable, Sendable {
    public var user = 0.0
    public var system = 0.0
    public var busy: Double { user + system }

    public init(user: Double = 0, system: Double = 0) {
        self.user = user
        self.system = system
    }
}

public struct CPUInfo: Equatable, Sendable {
    public var cores: [CoreLoad] = []
    /// Processes running or waiting, averaged over 1, 5 and 15 minutes.
    public var loadAverage: [Double] = []

    public init() {}

    /// The whole machine: the average of its cores.
    public var total: CoreLoad {
        guard !cores.isEmpty else { return CoreLoad() }
        let n = Double(cores.count)
        return CoreLoad(user: cores.reduce(0) { $0 + $1.user } / n, system: cores.reduce(0) { $0 + $1.system } / n)
    }
}

/// Time a core has spent in each state since boot. The counters wrap around.
struct CoreTicks: Equatable {
    var user: UInt32
    var system: UInt32
    var idle: UInt32

    func load(since before: CoreTicks) -> CoreLoad {
        let user = Double(user &- before.user), system = Double(system &- before.system)
        let total = user + system + Double(idle &- before.idle)
        return total > 0 ? CoreLoad(user: user / total, system: system / total) : CoreLoad()
    }

    static func current() -> [CoreTicks] {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var cores: natural_t = 0
        var info: processor_info_array_t?
        var count: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &cores, &info, &count) == KERN_SUCCESS, let info else { return [] }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)), vm_size_t(Int(count) * MemoryLayout<integer_t>.stride))
        }
        return (0..<Int(cores)).map { core in
            func ticks(_ state: Int32) -> UInt32 { UInt32(bitPattern: info[core * Int(CPU_STATE_MAX) + Int(state)]) }
            return CoreTicks(user: ticks(CPU_STATE_USER) &+ ticks(CPU_STATE_NICE), system: ticks(CPU_STATE_SYSTEM), idle: ticks(CPU_STATE_IDLE))
        }
    }
}

func loadAverage() -> [Double] {
    var averages = [0.0, 0.0, 0.0]
    return getloadavg(&averages, 3) == 3 ? averages : []
}

/// Seconds per tick of mach_absolute_time, the unit of process CPU times.
let secondsPerMachTick: Double = {
    var base = mach_timebase_info_data_t()
    mach_timebase_info(&base)
    return Double(base.numer) / Double(max(base.denom, 1)) / 1e9
}()
