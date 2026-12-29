import AppKit
import SwiftUI
import PigCore
import Testing
@testable import Pigsty

@MainActor @Suite(.serialized) struct ModelTests {
    func sleeper() throws -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sleep")
        p.arguments = ["60"]
        try p.run()
        return p
    }

    @Test(arguments: [false, true]) func quitsOnlyWhatWasConfirmed(force: Bool) async throws {
        let victim = try sleeper(), bystander = try sleeper()
        defer { victim.terminate(); bystander.terminate() }
        let model = ProcessModel()
        model.grouped = false
        await model.refresh()
        model.ask(["\(victim.processIdentifier)"], force: force)
        let request = try #require(model.request)
        #expect(request.members.map(\.pid) == [victim.processIdentifier])
        #expect(victim.isRunning)   // asking alone does nothing
        model.perform(request)
        victim.waitUntilExit()
        #expect(victim.terminationStatus == (force ? SIGKILL : SIGTERM))
        #expect(bystander.isRunning)
        #expect(model.failure == nil)
    }

    @Test func ranksByMetric() async {
        let model = ProcessModel()
        await model.refresh()
        #expect(model.pigs.map(\.resident) == model.pigs.map(\.resident).sorted(by: >))
        model.metric = .cpu
        #expect(model.pigs.map(\.cpu) == model.pigs.map(\.cpu).sorted(by: >))
        model.sort = [KeyPathComparator(\Pig.cpuTime, order: .reverse)]
        #expect(model.pigs.map(\.cpuTime) == model.pigs.map(\.cpuTime).sorted(by: >))
        model.metric = .memory   // keeps its own order
        #expect(model.pigs.map(\.resident) == model.pigs.map(\.resident).sorted(by: >))
    }

    @Test func scansAndRanks() async throws {
        let dir = NSTemporaryDirectory() + "pigsty-model-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: dir) }
        try FileManager.default.createDirectory(atPath: dir + "/a/b", withIntermediateDirectories: true)
        try Data(count: 90_000).write(to: URL(fileURLWithPath: dir + "/a/b/big"))
        try Data(count: 10_000).write(to: URL(fileURLWithPath: dir + "/small"))
        let model = DiskModel()
        model.open(dir)
        for _ in 0..<200 where model.isScanning { try await Task.sleep(for: .milliseconds(20)) }
        model.ranking = .files
        #expect(model.hits.map { ($0.path as NSString).lastPathComponent } == ["big", "small"])
        model.ranking = .folders
        #expect(model.hits.map(\.depth) == [1, 0])
        model.depth = 2
        #expect(model.hits.count == 3)
        model.start()
        model.stop()
        #expect(!model.isScanning && model.scan == nil)
    }
}

@MainActor @Suite struct TableTests {
    /// See FixedRowHeights: automatic heights make AppKit warn on every update.
    @Test(arguments: [ProcessModel.Metric.memory, .cpu]) func rowHeightsAreFixed(metric: ProcessModel.Metric) async throws {
        let model = ProcessModel()
        await model.refresh()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ProcessView(model: model, metric: metric))
        window.layoutIfNeeded()
        for _ in 0..<100 where window.contentView?.firstTable?.usesAutomaticRowHeights != false {
            try await Task.sleep(for: .milliseconds(20))
        }
        let table = try #require(window.contentView?.firstTable)
        #expect(!table.usesAutomaticRowHeights)
        #expect(table.numberOfRows > 0 && table.rowHeight >= 20)
    }
}
