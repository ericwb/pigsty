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
