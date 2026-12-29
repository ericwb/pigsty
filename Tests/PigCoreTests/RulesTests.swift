import Testing
@testable import PigCore

@Suite struct RulesTests {
    @Test func heatThresholds() {
        #expect([0.1, 0.6, 0.85].map(Heat.memory) == [.fine, .warm, .hot])
        #expect([0.7, 0.75, 0.9].map(Heat.disk) == [.fine, .warm, .hot])
    }
    @Test func snoutThresholds() {
        #expect([0.019, 0.02, 0.05, 0.1].map(Snouts.memory) == [0, 1, 2, 3])
        #expect([0.004, 0.005, 0.02, 0.05].map(Snouts.disk) == [0, 1, 2, 3])
    }
    @Test func cpuRules() {
        #expect([49.9, 50, 99.8, 199.5].map(Snouts.cpu) == [0, 1, 2, 3])
        #expect([0, 59, 187, 18_720, 273_659].map(cpuTime) == ["0s", "59s", "3m07s", "5h12m", "3d04h"])
    }
    @Test func coreLoads() {
        let before = CoreTicks(user: .max - 9, system: 50, idle: 800)   // about to wrap
        let load = CoreTicks(user: 20, system: 60, idle: 860).load(since: before)
        #expect(load == CoreLoad(user: 0.3, system: 0.1))
        #expect(before.load(since: before).busy == 0)
    }
    @Test func ages() {
        let day = 86_400
        #expect([-5, 59, 300, 3 * 3600, 12 * day, 120 * day, 800 * day].map { age(of: 0, now: $0) }
                == ["now", "now", "5m", "3h", "12d", "4mo", "2y"])
    }
    @Test func homePaths() {
        #expect(displayPath("/Users/a", home: "/Users/a") == "~")
        #expect(displayPath("/Users/a/x", home: "/Users/a") == "~/x")
        #expect(displayPath("/Users/ab/x", home: "/Users/a") == "/Users/ab/x")
    }
}
