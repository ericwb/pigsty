import AppKit
import PigCore
import SwiftUI

@MainActor @Observable
final class MemoryModel {
    struct Request {
        var pigs: [Pig]
        var force: Bool
        var members: [ProcessItem] { pigs.flatMap(\.members) }
        var title: String {
            let verb = force ? "Force quit" : "Quit"
            return pigs.count == 1 ? "\(verb) “\(pigs[0].name)”?" : "\(verb) \(pigs.count) items?"
        }
        var message: String {
            let n = members.count
            let what = n == 1 ? "1 process" : "\(n) processes"
            let size = Format.memory(members.reduce(0) { $0 + $1.resident })
            return "This frees up to \(size) from \(what)."
                + (force ? " Unsaved changes will be lost." : " Apps are asked to quit; anything else is sent SIGTERM.")
        }
    }

    private(set) var snapshot = ProcessSnapshot()
    private(set) var pigs: [Pig] = []
    private(set) var hasSampled = false
    var selection: Set<Pig.ID> = []
    var filter = "" { didSet { rebuild() } }
    var sort = [KeyPathComparator(\Pig.resident, order: .reverse)] { didSet { rebuild() } }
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

    /// Samples until the view goes away.
    func run() async {
        if !hasSampled {
            // CPU use needs two samples.
            _ = await sampler.sample()
            try? await Task.sleep(for: .milliseconds(300))
        }
        while !Task.isCancelled {
            if !paused { await refresh() }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    func refresh() async {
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
        pigs = rows.sorted(using: sort + [KeyPathComparator(\Pig.pid)])
        selection.formIntersection(pigs.map(\.id))
    }

    func ask(_ ids: Set<Pig.ID>, force: Bool) {
        let chosen = pigs.filter { ids.contains($0.id) }
        if !chosen.isEmpty { request = Request(pigs: chosen, force: force) }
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
                    guard case .some(let app) = NSRunningApplication(processIdentifier: item.pid),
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
