import SwiftUI

extension View {
    /// Turns off a Table's automatic row heights. Every row is one line, so there
    /// is nothing to measure, and measuring while rows change makes AppKit warn
    /// of "a reentrant operation in its NSTableView delegate", which it says will
    /// become a crash. SwiftUI has no setting for this.
    func fixedRowHeights() -> some View { background(FixedRowHeights()) }
}

private struct FixedRowHeights: NSViewRepresentable {
    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Wait until SwiftUI has added the table to the window.
            DispatchQueue.main.async { [weak self] in
                self?.window?.contentView?.firstTable?.usesAutomaticRowHeights = false
            }
        }
    }
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ v: Probe, context: Context) {}
}

extension NSView {
    /// Only one table is ever on screen.
    var firstTable: NSTableView? {
        (self as? NSTableView) ?? subviews.lazy.compactMap(\.firstTable).first
    }
}
