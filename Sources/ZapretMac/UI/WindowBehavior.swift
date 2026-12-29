import AppKit
import SwiftUI

extension View {
    /// Opens the window with nothing focused: no focus ring and no text
    /// cursor until the person clicks or presses Tab. Use it on every window
    /// and sheet, except one whose only job is typing (a search or quick-add
    /// panel focuses its field on purpose).
    func noInitialFocus() -> some View {
        background(WindowHook())
    }

    /// Sizes a Form, List, or ScrollView to its content, up to `max` points.
    /// A Settings page or sheet then grows to fit, and scrolls only when its
    /// content is taller than `max`.
    func fitsContent(max: CGFloat = 640) -> some View {
        modifier(FitsContent(max: max))
    }

    /// Tells whether any part of the window is on screen: false while it is
    /// minimized, hidden, on another desktop, or fully covered. Pause
    /// animations with it.
    func onWindowVisibility(_ action: @escaping (Bool) -> Void) -> some View {
        background(VisibilityHook(action: action))
    }
}

private struct VisibilityHook: NSViewRepresentable {
    let action: (Bool) -> Void

    func makeNSView(context: Context) -> Probe { Probe() }

    func updateNSView(_ probe: Probe, context: Context) { probe.action = action }

    final class Probe: NSView {
        var action: ((Bool) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard let window else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(report),
                                                   name: NSWindow.didChangeOcclusionStateNotification, object: window)
            report()
        }

        @objc private func report() {
            // Not during a view update.
            DispatchQueue.main.async { [weak self] in
                guard let self, let window else { return }
                action?(window.occlusionState.contains(.visible))
            }
        }
    }
}

private struct FitsContent: ViewModifier {
    var max: CGFloat
    @State private var height: CGFloat?

    func body(content: Content) -> some View {
        content
            // Only the content's own height: the insets change as the window
            // resizes, which would start a resize loop.
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentSize.height.rounded(.up)
            } action: { _, new in
                if abs(new - (height ?? 0)) >= 1 { height = new }
            }
            .frame(height: height.map { min($0, max) })
            .scrollBounceBehavior(.basedOnSize)
    }
}

/// A zero-size view that reaches the NSWindow it sits in.
private struct WindowHook: NSViewRepresentable {
    func makeNSView(context: Context) -> Probe {
        Probe()
    }

    func updateNSView(_ probe: Probe, context: Context) {}

    final class Probe: NSView {
        private var reopened = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            NotificationCenter.default.removeObserver(self)
            clear(window)
            // A closed window keeps its views. Clear again when it opens next time.
            NotificationCenter.default.addObserver(self, selector: #selector(willClose),
                                                   name: NSWindow.willCloseNotification, object: window)
            NotificationCenter.default.addObserver(self, selector: #selector(didBecomeKey),
                                                   name: NSWindow.didBecomeKeyNotification, object: window)
        }

        @objc private func willClose(_ note: Notification) {
            reopened = true
        }

        @objc private func didBecomeKey(_ note: Notification) {
            guard reopened, let window else { return }
            reopened = false
            clear(window)
        }

        /// AppKit picks a first control right after the window shows. Clear it after that.
        private func clear(_ window: NSWindow) {
            DispatchQueue.main.async { window.makeFirstResponder(nil) }
        }
    }
}

/// The app lives in the menu bar (LSUIElement in Info.plist). It has a Dock
/// icon and a menu bar of its own only while a window is open.
enum MenuBarMode {
    static func start(prefs: Prefs) {
        let center = NotificationCenter.default
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didChangeOcclusionStateNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { updateDockIcon() }
            }
        }
        center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            let window = note.object as? NSWindow
            let id = MainActor.assumeIsolated { window?.identifier?.rawValue }
            // The window still counts as visible until it has closed.
            DispatchQueue.main.async {
                if closingQuits(windowID: id, keepInMenuBar: prefs.keepInMenuBar) {
                    NSApp.terminate(nil)
                } else {
                    updateDockIcon()
                }
            }
        }
    }

    /// Only the main window decides; closing Settings never quits.
    static func closingQuits(windowID: String?, keepInMenuBar: Bool) -> Bool {
        // SwiftUI names the window after its scene: "main", or "main-…".
        !keepInMenuBar && (windowID == "main" || windowID?.hasPrefix("main-") == true)
    }

    /// Call after opening a window: the Dock icon appears and the window comes forward.
    static func windowOpened() {
        NSApp.activate()
        DispatchQueue.main.async { updateDockIcon() }
    }

    private static func updateDockIcon() {
        // The menu bar panel and the HUD cannot become main, so they do not count.
        let hasWindow = NSApp.windows.contains { $0.canBecomeMain && ($0.isVisible || $0.isMiniaturized) }
        let policy: NSApplication.ActivationPolicy = hasWindow ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return }
        NSApp.setActivationPolicy(policy)
        if hasWindow { NSApp.activate() }
    }
}
