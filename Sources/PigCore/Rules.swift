import Foundation

/// How full something is: green, yellow or red.
public enum Heat: Equatable, Sendable {
    case fine, warm, hot

    public static func memory(_ fraction: Double) -> Heat {
        fraction >= 0.85 ? .hot : fraction >= 0.6 ? .warm : .fine
    }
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

/// Shows paths under the home directory as ~/...
public func displayPath(_ path: String, home: String = NSHomeDirectory()) -> String {
    if path == home { return "~" }
    return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
}
