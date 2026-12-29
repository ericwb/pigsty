import Foundation

/// How full something is: green, yellow or red.
public enum Heat: Equatable, Sendable {
    case fine, warm, hot

    public static func memory(_ fraction: Double) -> Heat {
        fraction >= 0.85 ? .hot : fraction >= 0.6 ? .warm : .fine
    }
    public static func cpu(_ fraction: Double) -> Heat { memory(fraction) }
    public static func disk(_ fraction: Double) -> Heat {
        fraction >= 0.9 ? .hot : fraction >= 0.75 ? .warm : .fine
    }
}

/// Pig snouts for heavy hitters, 0 to 3.
public enum Snouts {
    /// 2%, 5% and 10% of RAM.
    public static func memory(_ fraction: Double) -> Int {
        fraction >= 0.10 ? 3 : fraction >= 0.05 ? 2 : fraction >= 0.02 ? 1 : 0
    }
    /// Half a core, about one core and about two, from a percentage of one core.
    /// A process stuck on a core measures a little under 100%.
    public static func cpu(_ percent: Double) -> Int {
        percent >= 190 ? 3 : percent >= 95 ? 2 : percent >= 50 ? 1 : 0
    }
    /// 0.5%, 2% and 5% of the disk.
    public static func disk(_ fraction: Double) -> Int {
        fraction >= 0.05 ? 3 : fraction >= 0.02 ? 2 : fraction >= 0.005 ? 1 : 0
    }
}

public func fraction(_ part: UInt64, of whole: UInt64) -> Double {
    whole > 0 ? Double(part) / Double(whole) : 0
}

/// How long ago a modification time was: "now", "5m", "3h", "12d", "4mo", "2y".
public func age(of mtime: Int, now: Int) -> String {
    let secs = now - mtime
    switch secs {
    case ..<60: return "now"
    case ..<3_600: return "\(secs / 60)m"
    case ..<86_400: return "\(secs / 3_600)h"
    case ..<5_184_000: return "\(secs / 86_400)d"   // up to 60 days
    case ..<31_536_000: return "\(secs / 2_592_000)mo"
    default: return "\(secs / 31_536_000)y"
    }
}

/// CPU time, to two units: "0s", "42s", "3m07s", "5h12m", "3d04h".
public func cpuTime(_ seconds: Double) -> String {
    let s = Int(max(0, seconds))
    func pair(_ big: Int, _ bigUnit: String, _ small: Int, _ smallUnit: String) -> String {
        "\(big)\(bigUnit)\(small < 10 ? "0" : "")\(small)\(smallUnit)"
    }
    switch s {
    case ..<60: return "\(s)s"
    case ..<3_600: return pair(s / 60, "m", s % 60, "s")
    case ..<86_400: return pair(s / 3_600, "h", s % 3_600 / 60, "m")
    default: return pair(s / 86_400, "d", s % 86_400 / 3_600, "h")
    }
}

/// Shows paths under the home directory as ~/...
public func displayPath(_ path: String, home: String = NSHomeDirectory()) -> String {
    if path == home { return "~" }
    return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
}
