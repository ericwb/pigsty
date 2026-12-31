import Darwin
import Foundation
import Testing
@testable import PigCore

@Suite struct ProcessTests {
    func item(_ pid: pid_t, _ user: String, _ rss: UInt64, _ cpu: Double, _ name: String, path: String? = nil) -> ProcessItem {
        ProcessItem(pid: pid, start: .init(sec: 1, usec: 0), uid: 501, user: user, resident: rss, cpu: cpu, cpuTime: cpu * 2, name: name, path: path)
    }
    func sleeper() throws -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sleep")
        p.arguments = ["60"]
        try p.run()
        return p
    }

    @Test func foldsHelpers() {
        #expect(appName("Google Chrome Helper (Renderer)") == "Google Chrome")
        #expect(appName("Google Chrome Helper") == "Google Chrome")
        #expect(appName("Codex (Renderer)") == "Codex")
        #expect(appName("node") == "node")
    }
    @Test func groupsByName() throws {
        let groups = Pig.grouped([
            item(1, "eric", 100, 1, "Google Chrome"),
            item(2, "eric", 50, 2, "Google Chrome Helper (Renderer)"),
            item(3, "root", 25, 0.5, "Google Chrome Helper (GPU)"),
            item(4, "eric", 10, 0, "firefox"),
        ])
        let chrome = try #require(groups.first { $0.name == "Google Chrome" })
        #expect(groups.count == 2)
        #expect(chrome.resident == 175 && chrome.count == 3 && chrome.cpu == 3.5 && chrome.cpuTime == 7 && chrome.user == "Several")
    }
    @Test func groupsByBundle() {
        let firefox = "/Applications/Firefox.app/Contents/MacOS"
        let groups = Pig.grouped([
            item(1, "eric", 10, 0, "firefox", path: "\(firefox)/firefox"),
            item(2, "eric", 50, 0, "plugin-container", path: "\(firefox)/plugin-container.app/Contents/MacOS/plugin-container"),
        ])
        #expect(groups.map(\.name) == ["Firefox"])
        #expect(groups[0].appPath == "/Applications/Firefox.app")
    }
    @Test func onlyRealBundlesAreApps() {
        #expect(outermostApp("/Applications/Safari.app/Contents/MacOS/Safari") == "/Applications/Safari.app")
        // An iPhone app on a Mac.
        #expect(outermostApp("/Applications/Notes+.app/Wrapper/Notes.app/Notes") == "/Applications/Notes+.app")
        // A folder that only looks like one, and a real app inside it.
        #expect(outermostApp("/Users/pig/code/todo.app/node_modules/.bin/esbuild") == nil)
        #expect(outermostApp("/Users/pig/code/todo.app/target/debug/server") == nil)
        #expect(outermostApp("/Users/pig/code/todo.app/build/Todo.app/Contents/MacOS/Todo")
            == "/Users/pig/code/todo.app/build/Todo.app")
        #expect(outermostApp("/usr/bin/top") == nil && outermostApp("/Users/pig/x.app") == nil)

        let stray = Pig.grouped([
            item(1, "pig", 10, 0, "esbuild", path: "/Users/pig/code/todo.app/node_modules/.bin/esbuild"),
            item(2, "pig", 20, 0, "server", path: "/Users/pig/code/todo.app/target/debug/server"),
        ])
        #expect(Set(stray.map(\.name)) == ["esbuild", "server"])
        #expect(stray.allSatisfy { $0.appPath == nil })
    }
    @Test func versionNames() {
        #expect(isVersionLike("2.1.332"))
        #expect(!isVersionLike("node") && !isVersionLike(""))
    }
    @Test func knowsWhenAPidIsSomeoneElse() async throws {
        let snapshot = await ProcessSampler().sample()
        let me = try #require(snapshot.processes.first { $0.pid == getpid() })
        #expect(isStillRunning(me))
        // The same PID, but a process that started at another time.
        var earlier = me
        earlier.start.sec -= 1
        #expect(!isStillRunning(earlier))
        #expect(send(0, to: earlier) == .gone)

        let p = try sleeper()
        let running = await ProcessSampler().sample().processes
        let child = try #require(running.first { $0.pid == p.processIdentifier })
        #expect(isStillRunning(child))
        p.terminate()
        p.waitUntilExit()
        #expect(!isStillRunning(child))
    }
    @Test func memoryIsSane() {
        let m = MemoryInfo.current()
        #expect(m.total > 0 && m.used > 0 && m.used <= m.total && m.swapUsed <= m.swapTotal)
    }
    @Test func samplesThisProcess() async throws {
        let sampler = ProcessSampler()
        _ = await sampler.sample()
        let end = Date.now.addingTimeInterval(0.4)
        while Date.now < end {}   // burn about one core
        let snapshot = await sampler.sample()
        let me = try #require(snapshot.processes.first { $0.pid == getpid() })
        #expect(me.cpuTime > 0.2)
        #expect(snapshot.cpu.cores.count > 0 && snapshot.cpu.loadAverage.count == 3)
        #expect(snapshot.cpu.total.busy > 0 && snapshot.cpu.total.busy <= 1.000001)
        #expect(me.uid == getuid() && me.resident > 1_000_000)
        #expect(me.cpu > 40, "expected roughly 100%, got \(me.cpu)")
    }
    @Test func signalsOnlyTheSameProcess() async throws {
        let p = try sleeper()
        defer { p.terminate() }
        let found = try #require(await ProcessSampler().sample().processes.first { $0.pid == p.processIdentifier })
        #expect(found.name == "sleep")
        var reused = found
        reused.start = .init(sec: 1, usec: 0)
        #expect(send(SIGKILL, to: reused) == .gone)
        #expect(p.isRunning)
        #expect(send(SIGTERM, to: found) == .sent)
        p.waitUntilExit()
        #expect(p.terminationReason == .uncaughtSignal && p.terminationStatus == SIGTERM)
        #expect(send(SIGTERM, to: found) == .gone)
    }
}
