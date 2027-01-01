import Foundation

/// Matches phone numbers and email addresses to people.
public struct ContactBook: Equatable, Sendable {
    private var names: [String: String] = [:]
    public init() {}
    public var isEmpty: Bool { names.isEmpty }

    public mutating func add(_ name: String, handles: [String]) {
        for h in handles { names[Self.key(h)] = name }
    }
    public func name(for handle: String) -> String { names[Self.key(handle)] ?? handle }

    /// "+1 (555) 010-1234" and "5550101234" are the same phone.
    static func key(_ handle: String) -> String {
        if handle.contains("@") { return handle.lowercased() }
        let digits = handle.filter(\.isNumber)
        return digits.count >= 7 ? String(digits.suffix(10)) : handle.lowercased()
    }
}
