import SwiftUI

/// Reopens the window with the size and position it last had. System window
/// restoration would do this too, but it also remembers "no window was open"
/// and then launches the app without one, so it is turned off.
struct WindowFrameSaver: NSViewRepresentable {
    let name: String

    final class Saver: NSView {
        var key = ""
        private var tokens: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            tokens.forEach(NotificationCenter.default.removeObserver)
            tokens = []
            guard let window else { return }
            // SwiftUI applies its default frame after this and shows the window
            // straight away, so stay invisible until the saved frame is back.
            window.alphaValue = 0
            DispatchQueue.main.async { [weak self] in
                self?.attach()
                window.alphaValue = 1
            }
        }

        private func attach() {
            guard let window, tokens.isEmpty else { return }
            // Keeps the window on a connected screen if the saved one is gone.
            if let saved = UserDefaults.standard.string(forKey: key) { window.setFrame(from: saved) }
            for event in [NSWindow.didResizeNotification, NSWindow.didMoveNotification] {
                tokens.append(NotificationCenter.default.addObserver(forName: event, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.save() }
                })
            }
        }

        private func save() {
            guard let window, !window.styleMask.contains(.fullScreen) else { return }
            UserDefaults.standard.set(window.frameDescriptor, forKey: key)
        }
    }

    func makeNSView(context: Context) -> Saver {
        let v = Saver()
        v.key = name
        return v
    }
    func updateNSView(_ v: Saver, context: Context) {}
}
