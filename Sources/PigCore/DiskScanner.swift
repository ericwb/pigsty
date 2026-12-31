import Darwin
import Foundation
import Synchronization

public struct VolumeInfo: Equatable, Sendable {
    public var total: UInt64
    public var available: UInt64
    /// Everything that isn't available to you, including the other APFS
    /// volumes sharing the container.
    public var used: UInt64 { total - min(available, total) }

    public init?(path: String) {
        var s = statfs()
        guard statfs(path, &s) == 0 else { return nil }
        total = s.f_blocks * UInt64(s.f_bsize)
        available = s.f_bavail * UInt64(s.f_bsize)
    }
}

public struct ScanOptions: Equatable, Sendable {
    /// How many of the biggest files to keep.
    public var topFiles = 500
    /// Total up folders this many levels below the root.
    public var folderDepth = 3
    /// Only count files whose name contains this (case-insensitive).
    public var filter = ""
    public var staysOnVolume = true
    /// File lengths instead of disk space used.
    public var apparentSize = false
    public init() {}
}

/// A file, or a folder with everything under it.
public struct DiskHit: Identifiable, Equatable, Sendable {
    public var path: String
    public var size: UInt64
    /// Files counted (1 for a single file).
    public var files: Int
    /// Modification time, for files.
    public var modified: Int?
    /// Levels below the scanned folder. The folder itself is 0, and counts only
    /// the files directly in it.
    public var depth: Int
    public var id: String { path }
}

public struct DiskScan: Equatable, Sendable {
    public var root = ""
    public var files = 0
    public var bytes: UInt64 = 0
    public var unreadable = 0
    /// Biggest first.
    public var topFiles: [DiskHit] = []
    /// Biggest first, down to `folderDepth`.
    public var folders: [DiskHit] = []
}

public struct ScanError: LocalizedError {
    public var path: String
    public var code: Int32
    public var errorDescription: String? { "Can't read \(displayPath(path)): \(String(cString: strerror(code)))" }
}

/// One parallel, read-only directory walk. Never follows symlinks, counts
/// hard-linked files once and scans a directory reachable by two paths once.
public final class DiskScanner: Sendable {
    private struct FileID: Hashable { var dev: dev_t; var ino: ino_t }

    /// What one worker collects.
    private struct Tally {
        var files = 0, bytes: UInt64 = 0, unreadable = 0
        var top: [DiskHit] = []
        var cutoff: UInt64 = 0
        var folders: [String: (bytes: UInt64, files: Int, depth: Int)] = [:]

        /// Keeps up to twice the limit, then trims: cheaper than a heap.
        mutating func add(_ hit: @autoclosure () -> DiskHit, size: UInt64, limit: Int) {
            guard limit > 0, size > cutoff || top.count < limit else { return }
            top.append(hit())
            if top.count >= limit * 2 { trim(limit) }
        }
        mutating func trim(_ limit: Int) {
            top.sort(by: DiskScanner.bigger)
            top.removeLast(max(0, top.count - limit))
            if top.count == limit { cutoff = top.last?.size ?? 0 }
        }
    }

    private struct Queue { var folders: [String] = []; var deferred: [String] = []; var busy = 0 }

    public let root: String
    private let options: ScanOptions
    private let wake = NSCondition()
    nonisolated(unsafe) private var queue = Queue()   // guarded by `wake`
    private let seenFolders = Mutex<Set<FileID>>([])
    private let seenLinks = Mutex<Set<FileID>>([])
    /// With a filter: hard-linked files already reported under a matching name.
    private let matchedLinks = Mutex<Set<FileID>>([])
    private let fileCount = Atomic<Int>(0)
    private let byteCount = Atomic<UInt64>(0)
    private let cancelled = Atomic<Bool>(false)

    public init(root: String, options: ScanOptions) {
        // Also resolves /tmp and other symlinks, as nothing below the root does.
        self.root = realpath(root, nil).map { p in defer { free(p) }; return String(cString: p) } ?? root
        self.options = options
    }

    /// Files and bytes so far.
    public var progress: (files: Int, bytes: UInt64) {
        (fileCount.load(ordering: .relaxed), byteCount.load(ordering: .relaxed))
    }

    public func cancel() {
        cancelled.store(true, ordering: .relaxed)
        wake.withLock { wake.broadcast() }
    }

    /// Runs the scan off the main thread. Throws CancellationError if cancelled.
    public func run() async throws -> DiskScan {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { done in
                DispatchQueue.global(qos: .userInitiated).async { done.resume(with: Result { try self.scan() }) }
            }
        } onCancel: { cancel() }
    }

    func scan() throws -> DiskScan {
        var meta = stat()
        guard lstat(root, &meta) == 0 else { throw ScanError(path: root, code: errno) }
        guard let probe = opendir(root) else { throw ScanError(path: root, code: errno) }
        closedir(probe)

        let rootDev = meta.st_dev
        seenFolders.withLock { _ = $0.insert(FileID(dev: meta.st_dev, ino: meta.st_ino)) }
        queue.folders = [root]
        let workers = min(max(ProcessInfo.processInfo.activeProcessorCount, 4), 16)
        let tallies = Mutex<[Tally]>([])
        DispatchQueue.concurrentPerform(iterations: workers) { _ in
            // Listing an iCloud folder that isn't on this Mac would download it.
            let policy = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
            setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
            defer { if policy >= 0 { setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, policy) } }
            let tally = work(rootDev: rootDev)
            tallies.withLock { $0.append(tally) }
        }
        if cancelled.load(ordering: .relaxed) { throw CancellationError() }

        var result = DiskScan(root: root)
        var folders: [String: (bytes: UInt64, files: Int, depth: Int)] = [:]
        for t in tallies.withLock({ $0 }) {
            result.files += t.files
            result.bytes += t.bytes
            result.unreadable += t.unreadable
            result.topFiles += t.top
            folders.merge(t.folders) { ($0.bytes + $1.bytes, $0.files + $1.files, $0.depth) }
        }
        result.topFiles = Array(result.topFiles.sorted(by: Self.bigger).prefix(options.topFiles))
        result.folders = folders.map { DiskHit(path: $0, size: $1.bytes, files: $1.files, modified: nil, depth: $1.depth) }
            .sorted(by: Self.bigger)
        return result
    }

    private static func bigger(_ a: DiskHit, _ b: DiskHit) -> Bool {
        a.size != b.size ? a.size > b.size : a.path < b.path
    }

    private func work(rootDev: dev_t) -> Tally {
        var tally = Tally()
        while let folder = nextFolder() {
            autoreleasepool { visit(folder, rootDev: rootDev, into: &tally) }
            wake.withLock {
                queue.busy -= 1
                if queue.busy == 0 { wake.broadcast() }
            }
        }
        return tally
    }

    private func nextFolder() -> String? {
        wake.lock()
        defer { wake.unlock() }
        while !cancelled.load(ordering: .relaxed) {
            if queue.folders.isEmpty, queue.busy == 0 {
                queue.folders = queue.deferred
                queue.deferred = []
                if queue.folders.count > 1 { wake.broadcast() }
            }
            if let folder = queue.folders.popLast() {
                queue.busy += 1
                return folder
            }
            if queue.busy == 0 { return nil }
            wake.wait()
        }
        return nil
    }

    private func visit(_ folder: String, rootDev: dev_t, into tally: inout Tally) {
        guard let dir = opendir(folder) else {
            // EDEADLK: an iCloud folder that isn't downloaded, so it takes no space.
            // ENOENT: deleted since we listed its parent.
            if errno != EDEADLK, errno != ENOENT { tally.unreadable += 1 }
            return
        }
        defer { closedir(dir) }
        let fd = dirfd(dir)
        let prefix = folder == "/" ? "/" : folder + "/"
        let nameOffset = MemoryLayout<dirent>.offset(of: \dirent.d_name)!
        var subfolders: [String] = []
        var files = 0, bytes: UInt64 = 0, matchedFiles = 0, matchedBytes: UInt64 = 0

        while !cancelled.load(ordering: .relaxed) {
            errno = 0
            guard let entry = readdir(dir) else {
                if errno != 0, errno != EDEADLK { tally.unreadable += 1 }
                break
            }
            // Records are variable length, so never copy the whole struct.
            let name = (UnsafeRawPointer(entry) + nameOffset).assumingMemoryBound(to: CChar.self)
            if strcmp(name, ".") == 0 || strcmp(name, "..") == 0 { continue }
            var meta = stat()
            guard fstatat(fd, name, &meta, AT_SYMLINK_NOFOLLOW) == 0 else { continue }   // vanished
            let id = FileID(dev: meta.st_dev, ino: meta.st_ino)

            if meta.st_mode & S_IFMT == S_IFDIR {
                let path = prefix + String(cString: name)
                if options.staysOnVolume && meta.st_dev != rootDev { continue }
                if path == "/dev" { continue }
                if path == Self.dataVolume {
                    wake.withLock { queue.deferred.append(path) }
                } else if seenFolders.withLock({ $0.insert(id).inserted }) {
                    subfolders.append(path)
                }
                continue
            }
            // A hard-linked file counts once, under whichever name comes first.
            let linked = meta.st_nlink > 1
            let first = !linked || seenLinks.withLock { $0.insert(id).inserted }
            let size = options.apparentSize ? UInt64(max(0, meta.st_size)) : UInt64(max(0, meta.st_blocks)) * 512
            if first {
                files += 1
                bytes += size
            }
            if options.filter.isEmpty {
                if !first { continue }
            } else {
                if String(cString: name).range(of: options.filter, options: .caseInsensitive) == nil { continue }
                // That first name may not be one that matches, so with a filter
                // it is reported under the first name that does.
                if linked, !matchedLinks.withLock({ $0.insert(id).inserted }) { continue }
            }
            matchedFiles += 1
            matchedBytes += size
            tally.add(DiskHit(path: prefix + String(cString: name), size: size, files: 1,
                              modified: meta.st_mtimespec.tv_sec, depth: 0), size: size, limit: options.topFiles)
        }

        tally.files += files
        tally.bytes += bytes
        fileCount.add(files, ordering: .relaxed)
        byteCount.add(bytes, ordering: .relaxed)
        if matchedFiles > 0 { credit(folder, bytes: matchedBytes, files: matchedFiles, to: &tally) }
        if !subfolders.isEmpty {
            wake.withLock {
                queue.folders += subfolders
                wake.broadcast()
            }
        }
    }

    /// The data volume's real location. Its contents also appear under /Users,
    /// /Applications and so on, so when scanning / it goes last: files are then
    /// listed by the paths people know.
    private static let dataVolume = "/System/Volumes/Data"

    /// Adds a folder's own files to it and its ancestors, down to `folderDepth`.
    private func credit(_ folder: String, bytes: UInt64, files: Int, to tally: inout Tally) {
        func add(_ path: String, _ depth: Int) {
            let old = tally.folders[path] ?? (0, 0, depth)
            tally.folders[path] = (old.bytes + bytes, old.files + files, depth)
        }
        guard folder != root else { return add(root, 0) }
        var path = root == "/" ? "" : root
        let below = folder.dropFirst(path.count).split(separator: "/")
        for (i, part) in below.prefix(options.folderDepth).enumerated() {
            path += "/" + part
            add(path, i + 1)
        }
    }
}
