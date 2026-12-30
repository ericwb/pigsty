import AppKit
import PigCore
import SwiftUI

@MainActor @Observable
final class ProcessModel {
    enum Metric { case memory, cpu }

    struct Request {
        var pigs: [Pig]
        var metric: Metric
        var force: Bool
        var members: [ProcessItem] { pigs.flatMap(\.members) }
        var title: String {
            let verb = force ? "Force quit" : "Quit"
            return pigs.count == 1 ? "\(verb) “\(pigs[0].name)”?" : "\(verb) \(pigs.count) items?"
        }
        var message: String {
            let n = members.count
            let what = n == 1 ? "1 process" : "\(n) processes"
            let use = switch metric {
            case .memory: "This frees up to \(Format.memory(members.reduce(0) { $0 + $1.resident })) from \(what)."
            case .cpu: "This stops \(what), now using \(Format.cpu(members.reduce(0) { $0 + $1.cpu })) of a core."
            }
            return use
                + (force ? " Unsaved changes will be lost." : " Apps are asked to quit; anything else is sent SIGTERM.")
        }
    }

    private(set) var snapshot = ProcessSnapshot()
    private(set) var pigs: [Pig] = []
    private(set) var hasSampled = false
    var selection: Set<Pig.ID> = []
    var filter = "" { didSet { rebuild() } }
    /// What the current view ranks by. Each keeps its own sort order.
    var metric = Metric.memory { didSet { rebuild() } }
    private var sorts: [Metric: [KeyPathComparator<Pig>]] = [
        .memory: [KeyPathComparator(\Pig.resident, order: .reverse)],
        .cpu: [KeyPathComparator(\Pig.cpu, order: .reverse)],
    ]
    var sort: [KeyPathComparator<Pig>] {
        get { sorts[metric] ?? [] }
        set { sorts[metric] = newValue; rebuild() }
    }
    var grouped = UserDefaults.standard.object(forKey: "grouped") as? Bool ?? true {
        didSet { UserDefaults.standard.set(grouped, forKey: "grouped"); selection = []; rebuild() }
    }
    var mineOnly = UserDefaults.standard.bool(forKey: "mineOnly") {
        didSet { UserDefaults.standard.set(mineOnly, forKey: "mineOnly"); rebuild() }
    }
    var paused = false
    /// Waiting for confirmation.
    var request: Request?
    var failure: String?

    private let sampler = ProcessSampler()
    private var refreshedAt: ContinuousClock.Instant?

    /// Samples until the view goes away.
    func run() async {
        while !Task.isCancelled {
            if !paused || !hasSampled { await refresh() }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    func refresh() async {
        // CPU use needs two samples. After a break the last one is too old: it
        // would give the average since then.
        if refreshedAt.map({ ContinuousClock.now - $0 > .seconds(5) }) ?? true {
            _ = await sampler.sample()
            try? await Task.sleep(for: .milliseconds(300))
        }
        refreshedAt = .now
        snapshot = await sampler.sample()
        hasSampled = true
        rebuild()
    }

    private func rebuild() {
        var items = snapshot.processes
        if mineOnly { items.removeAll { $0.uid != getuid() } }
        var rows = grouped ? Pig.grouped(items) : items.map(Pig.single)
        if !filter.isEmpty {
            rows.removeAll { pig in
                !pig.name.localizedCaseInsensitiveContains(filter)
                    && !pig.members.contains { $0.name.localizedCaseInsensitiveContains(filter) }
            }
        }
        // Ties keep a steady order between updates.
        pigs = rows.sorted(using: sort + [KeyPathComparator(\Pig.cpuTime, order: .reverse), KeyPathComparator(\Pig.pid)])
        selection.formIntersection(pigs.map(\.id))
    }

    func ask(_ ids: Set<Pig.ID>, force: Bool) {
        let chosen = pigs.filter { ids.contains($0.id) }
        if !chosen.isEmpty { request = Request(pigs: chosen, metric: metric, force: force) }
    }

    func perform(_ request: Request) {
        let me = getpid()
        var denied: [String] = [], failed: [String] = []
        for pig in request.pigs {
            var victims = pig.members.filter { $0.pid != me }
            if !request.force {
                // A real app gets a proper Quit, so it can offer to save, and
                // takes its own helpers with it.
                let apps = victims.filter { item in
                    // The list can be old, and by now the PID may be another app's.
                    guard isStillRunning(item),
                          case .some(let app) = NSRunningApplication(processIdentifier: item.pid),
                          app.activationPolicy != .prohibited else { return false }
                    return app.terminate()
                }
                let quitting = Set(apps.compactMap(\.appPath))
                victims.removeAll { v in
                    apps.contains { $0.pid == v.pid } || v.appPath.map(quitting.contains) == true
                }
            }
            for v in victims {
                switch send(request.force ? SIGKILL : SIGTERM, to: v) {
                case .sent, .gone: break
                case .denied: denied.append("\(v.name) (\(v.pid))")
                case .failed(let code): failed.append("\(v.name) (\(v.pid)): \(String(cString: strerror(code)))")
                }
            }
        }
        var lines: [String] = []
        if !denied.isEmpty { lines.append("macOS didn't allow it for \(Self.list(denied)).") }
        if !failed.isEmpty { lines.append(Self.list(failed)) }
        failure = lines.isEmpty ? nil : lines.joined(separator: "\n")
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            await refresh()
        }
    }

    private static func list(_ items: [String]) -> String {
        items.count > 5 ? items.prefix(5).joined(separator: ", ") + " and \(items.count - 5) more" : items.formatted()
    }
}
