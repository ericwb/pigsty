import AppKit
import PigCore
import SwiftUI
import UniformTypeIdentifiers

extension Heat {
    var color: Color {
        switch self {
        case .fine: .green
        case .warm: .orange
        case .hot: .red
        }
    }
}

enum Format {
    /// Memory in binary units, like Activity Monitor.
    static func memory(_ bytes: UInt64) -> String { Int64(clamping: bytes).formatted(.byteCount(style: .memory)) }
    /// Percent of one core, as in top.
    static func cpu(_ percent: Double) -> String { "\(percent.formatted(.number.precision(.fractionLength(0))))%" }
    /// Files and disks in decimal units, like Finder.
    static func disk(_ bytes: UInt64) -> String { Int64(clamping: bytes).formatted(.byteCount(style: .file)) }
    static func percent(_ f: Double, digits: Int = 1) -> String { f.formatted(.percent.precision(.fractionLength(digits))) }
}

/// The headline: how full the memory or disk is.
struct CapacityHeader: View {
    /// Shown big; the percentage if nil.
    var headline: String?
    let title: String
    let used: String
    let total: String
    let fraction: Double
    let heat: Heat
    let details: [(label: String, value: String)]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(headline ?? Format.percent(fraction, digits: 0))
                    .font(.system(size: 32, weight: .semibold, design: .rounded))
                    .foregroundStyle(heat.color)
                    .contentTransition(.numericText())
                Text(title).font(.title3).foregroundStyle(.secondary)
                Spacer()
                Text(used).fontWeight(.semibold) + Text(" of \(total)").foregroundStyle(.secondary)
            }
            Bar(fraction: fraction, color: heat.color).frame(height: 12)
            HStack(spacing: 20) {
                ForEach(details, id: \.label) { d in
                    HStack(spacing: 5) {
                        Text(d.label).foregroundStyle(.secondary)
                        Text(d.value)
                    }
                }
            }
            .font(.callout)
        }
        .monospacedDigit()
        .lineLimit(1)
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .accessibilityElement(children: .combine)
    }
}

struct Bar: View {
    let fraction: Double
    var color: Color = .pink

    var body: some View {
        GeometryReader { g in
            Rectangle().fill(.quaternary)
            Rectangle().fill(color.gradient)
                .frame(width: g.size.width * min(max(fraction, 0), 1))
        }
        .clipShape(.capsule)
        .accessibilityHidden(true)
    }
}

/// A row's icon, name and pig snouts.
struct PigLabel: View {
    let icon: NSImage
    let name: String
    let snouts: Int

    var body: some View {
        HStack(spacing: 6) {
            Image(nsImage: icon).resizable().frame(width: 16, height: 16)
            Text(name).lineLimit(1).truncationMode(.middle)
            if snouts > 0 {
                Text(String(repeating: "🐷", count: snouts))
                    .font(.caption).fixedSize()
                    .accessibilityLabel(["", "Pig", "Big pig", "Huge pig"][snouts])
            }
        }
    }
}

/// Icons by path. The list redraws every couple of seconds, so look each up once.
@MainActor enum Icons {
    private static let cache = NSCache<NSString, NSImage>()

    static func type(_ ext: String) -> NSImage {
        let key = "type:\(ext.lowercased())" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let icon = NSWorkspace.shared.icon(for: UTType(filenameExtension: ext) ?? .data)
        cache.setObject(icon, forKey: key)
        return icon
    }

    static func file(_ path: String?) -> NSImage {
        let key = (path ?? "/bin/ls") as NSString   // the generic executable icon
        if let hit = cache.object(forKey: key) { return hit }
        let icon = NSWorkspace.shared.icon(forFile: key as String)
        cache.setObject(icon, forKey: key)
        return icon
    }
}

func revealInFinder(_ paths: [String]) {
    NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(fileURLWithPath: $0) })
}

func copyToPasteboard(_ lines: [String]) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
}
