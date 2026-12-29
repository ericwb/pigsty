import AppKit
import PigCore
import SwiftUI

@MainActor @Observable
final class DiskModel {
    enum Ranking: String, CaseIterable { case files = "Files", folders = "Folders" }

    private(set) var root = UserDefaults.standard.string(forKey: "scanRoot") ?? NSHomeDirectory()
    private(set) var volume: VolumeInfo?
    private(set) var scan: DiskScan?
    private(set) var took = 0.0
    private(set) var isScanning = false
    private(set) var progress: (files: Int, bytes: UInt64) = (0, 0)
    private(set) var hits: [DiskHit] = []
    var error: String?
    var selection: Set<DiskHit.ID> = []

    // Applied to finished results straight away.
    var ranking = Ranking(rawValue: UserDefaults.standard.string(forKey: "ranking") ?? "") ?? .files {
        didSet { UserDefaults.standard.set(ranking.rawValue, forKey: "ranking"); selection = []; rebuild() }
    }
    var depth = 1 { didSet { selection = []; rebuild() } }
    var sort = [KeyPathComparator(\DiskHit.size, order: .reverse)] { didSet { rebuild() } }

    // These change what is counted, so they need another scan.
    var filter = ""
    var staysOnVolume = true { didSet { rescan() } }
    var apparentSize = false { didSet { rescan() } }
    /// The name filter behind the current results.
    private(set) var scannedFilter = ""

    private var task: Task<Void, Never>?

    init() {
        volume = VolumeInfo(path: root)
        if UserDefaults.standard.bool(forKey: "scanOnLaunch") { start() }
    }

    var home: String { NSHomeDirectory() }
    var parent: String? { root == "/" ? nil : (root as NSString).deletingLastPathComponent }

    func open(_ path: String) {
        root = path
        UserDefaults.standard.set(path, forKey: "scanRoot")
        start()
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = URL(fileURLWithPath: root)
        panel.prompt = "Scan"
        if panel.runModal() == .OK, let url = panel.url { open(url.path) }
    }

    func toggleScan() { isScanning ? stop() : start() }

    func stop() {
        task?.cancel()
        task = nil
        isScanning = false
    }

    /// Repeats the scan with new options, if there is one to repeat.
    func rescan() {
        if scan != nil || isScanning { start() }
    }

    func start() {
        stop()
        var options = ScanOptions()
        options.filter = filter.trimmingCharacters(in: .whitespaces)
        options.staysOnVolume = staysOnVolume
        options.apparentSize = apparentSize
        let scanner = DiskScanner(root: root, options: options)

        scan = nil
        hits = []
        selection = []
        progress = (0, 0)
        scannedFilter = options.filter
        volume = VolumeInfo(path: root)
        isScanning = true

        task = Task {
            let ticker = Task {
                while !Task.isCancelled {
                    progress = scanner.progress
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
            defer { ticker.cancel() }
            let clock = ContinuousClock.now
            do {
                let result = try await scanner.run()
                guard !Task.isCancelled else { return }
                took = (ContinuousClock.now - clock) / .seconds(1)
                scan = result
                rebuild()
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
            isScanning = false
        }
    }

    private func rebuild() {
        guard let scan else { return }
        let rows = ranking == .files ? scan.topFiles : Array(scan.folders.lazy.filter { $0.depth <= self.depth }.prefix(500))
        hits = rows.sorted(using: sort + [KeyPathComparator(\DiskHit.path)])
    }

    /// Whether this app has Full Disk Access: only then is this file readable.
    static var hasFullDiskAccess: Bool {
        let fd = Darwin.open("/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
        if fd >= 0 { close(fd) }
        return fd >= 0
    }

    static func openFullDiskAccessSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }
}
