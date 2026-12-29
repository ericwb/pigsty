import Darwin
import Foundation

public struct ProcessItem: Identifiable, Equatable, Sendable {
    /// When the process started. With the PID this identifies it for good:
    /// macOS reuses PIDs.
    public struct Start: Equatable, Sendable {
        var sec: UInt64
        var usec: UInt64
    }
    public var pid: pid_t
    public var start: Start
    public var uid: uid_t
    public var user: String
    public var resident: UInt64
    /// Percent of one core, so it can exceed 100.
    public var cpu: Double
    public var name: String
    public var path: String?
    public var id: pid_t { pid }

    /// The outermost .app this runs from: Firefox's plugin-container → Firefox.app.
    public var appPath: String? { path.flatMap(outermostApp) }
}

public struct ProcessSnapshot: Sendable {
    public var memory = MemoryInfo()
    public var processes: [ProcessItem] = []
    /// Processes macOS wouldn't let us read (other users').
    public var hidden = 0
    public init() {}
}

/// One row: a process, or an app with all its helpers.
public struct Pig: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var user: String
    public var resident: UInt64
    public var cpu: Double
    /// Biggest first.
    public var members: [ProcessItem]
    public var appPath: String?

    public var count: Int { members.count }
    public var pid: pid_t { members[0].pid }

    public static func single(_ p: ProcessItem) -> Pig {
        Pig(id: "\(p.pid)", name: p.name, user: p.user, resident: p.resident, cpu: p.cpu, members: [p], appPath: p.appPath)
    }

    /// Groups processes by the app bundle they run from, or else by name with
    /// "Helper (…)" suffixes removed.
    public static func grouped(_ processes: [ProcessItem]) -> [Pig] {
        let groups = Dictionary(grouping: processes) { p in
            p.appPath.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension } ?? appName(p.name)
        }
        return groups.map { name, members in
            let members = members.sorted { ($1.resident, $0.pid) < ($0.resident, $1.pid) }
            let users = Set(members.map(\.user))
            return Pig(id: name, name: name, user: users.count == 1 ? members[0].user : "Several",
                       resident: members.reduce(0) { $0 + $1.resident }, cpu: members.reduce(0) { $0 + $1.cpu },
                       members: members, appPath: members.lazy.compactMap(\.appPath).first)
        }
    }
}

/// "Google Chrome Helper (Renderer)" → "Google Chrome".
public func appName(_ name: String) -> String {
    var n = name.trimmingCharacters(in: .whitespaces)
    if n.hasSuffix(")"), let r = n.range(of: " (", options: .backwards) { n = String(n[..<r.lowerBound]) }
    if n.hasSuffix(" Helper") { n = String(n.dropLast(" Helper".count)) }
    return n.trimmingCharacters(in: .whitespaces)
}

func outermostApp(_ path: String) -> String? {
    guard let r = path.range(of: ".app/") else { return nil }
    return String(path[..<r.lowerBound]) + ".app"
}

/// Reads every process. CPU use is the change since the previous sample, so
/// keep one sampler around.
public actor ProcessSampler {
    private struct Known { var start: ProcessItem.Start; var name: String; var path: String?; var cpuTime: UInt64 }
    private var known: [pid_t: Known] = [:]
    private var users: [uid_t: String] = [:]
    private var sampledAt: UInt64?

    public init() {}

    public func sample() -> ProcessSnapshot {
        var snapshot = ProcessSnapshot()
        snapshot.memory = .current()
        // Task CPU times and this clock are both in mach ticks.
        let now = mach_absolute_time()
        let elapsed = sampledAt.map { now - $0 }
        var next: [pid_t: Known] = [:]

        for pid in allPIDs() where pid > 0 {
            guard let info = taskInfo(pid), info.ptinfo.pti_resident_size > 0 else {
                snapshot.hidden += 1
                continue
            }
            let start = info.start
            let cpuTime = info.ptinfo.pti_total_user + info.ptinfo.pti_total_system
            var entry: Known
            var cpu = 0.0
            // exec() keeps PID and start time but changes the program.
            let path = executablePath(pid)
            if let old = known[pid], old.start == start, old.path == path {
                entry = old
                if let elapsed, elapsed > 0, cpuTime > old.cpuTime {
                    cpu = Double(cpuTime - old.cpuTime) / Double(elapsed) * 100
                }
                entry.cpuTime = cpuTime
            } else {
                entry = Known(start: start, name: displayName(pid, path: path, info: info.pbsd), path: path, cpuTime: cpuTime)
            }
            next[pid] = entry
            let uid = info.pbsd.pbi_uid
            snapshot.processes.append(ProcessItem(pid: pid, start: start, uid: uid, user: userName(uid),
                                                  resident: info.ptinfo.pti_resident_size, cpu: cpu,
                                                  name: entry.name, path: entry.path))
        }
        known = next
        sampledAt = now
        return snapshot
    }

    private func userName(_ uid: uid_t) -> String {
        if let name = users[uid] { return name }
        let name = getpwuid(uid).map { String(cString: $0.pointee.pw_name) } ?? "\(uid)"
        users[uid] = name
        return name
    }
}

// MARK: - Signals

public enum SignalResult: Equatable, Sendable { case sent, gone, denied, failed(Int32) }

/// Signals a process, unless its PID now belongs to a different one.
public func send(_ signal: Int32, to process: ProcessItem) -> SignalResult {
    guard process.pid > 0, let now = taskInfo(process.pid), now.start == process.start else { return .gone }
    if kill(process.pid, signal) == 0 { return .sent }
    switch errno {
    case ESRCH: return .gone
    case EPERM: return .denied
    case let e: return .failed(e)
    }
}

// MARK: - libproc

private extension proc_taskallinfo {
    var start: ProcessItem.Start { .init(sec: pbsd.pbi_start_tvsec, usec: pbsd.pbi_start_tvusec) }
}

private func allPIDs() -> [pid_t] {
    // Room to spare for processes that start between the two calls.
    let capacity = Int(proc_listallpids(nil, 0)) + 256
    var pids = [pid_t](repeating: 0, count: capacity)
    let n = proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.size))
    return Array(pids.prefix(max(0, Int(n))))
}

private func taskInfo(_ pid: pid_t) -> proc_taskallinfo? {
    var info = proc_taskallinfo()
    let size = Int32(MemoryLayout<proc_taskallinfo>.size)
    return proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &info, size) == size ? info : nil
}

private func executablePath(_ pid: pid_t) -> String? {
    var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
    return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : nil
}

/// The executable's file name, unless that looks like a version number (e.g.
/// ~/.local/share/claude/versions/2.1.332); then the first word of argv[0].
private func displayName(_ pid: pid_t, path: String?, info: proc_bsdinfo) -> String {
    guard let path else {
        return withUnsafeBytes(of: info.pbi_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
    let file = (path as NSString).lastPathComponent
    if isVersionLike(file), let word = argv0(pid)?.split(separator: " ").first {
        let base = (String(word) as NSString).lastPathComponent
        if !base.isEmpty { return base }
    }
    return file
}

func isVersionLike(_ s: String) -> Bool {
    !s.isEmpty && s.allSatisfy { "0123456789.-".contains($0) }
}

private func argv0(_ pid: pid_t) -> String? {
    var mib = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = 0
    guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
    var buffer = [UInt8](repeating: 0, count: size)
    guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return nil }
    // Layout: argc (4 bytes), executable path, NUL padding, argv[0], …
    let rest = buffer[4..<size].drop { $0 != 0 }.drop { $0 == 0 }
    return String(decoding: rest.prefix { $0 != 0 }, as: UTF8.self)
}
