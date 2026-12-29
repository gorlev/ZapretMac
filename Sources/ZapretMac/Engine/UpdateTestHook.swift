#if UPDATE_TEST
import AppKit
import ZapretMacKit

/// Only in the copies tools/update-test.sh builds. Those run on a store in
/// /tmp named in their Info.plist (an environment variable would not survive
/// the relaunch), press the buttons of Sparkle's own windows, and write what
/// happens to a log.
enum UpdateTestHook {
    private static func info(_ key: String) -> String? { Bundle.main.object(forInfoDictionaryKey: key) as? String }

    static func log(_ text: String) {
        guard let path = info("ZMTestLog") else { return }
        let version = info("CFBundleShortVersionString") ?? "?"
        guard let file = FileHandle(forWritingAtPath: path) else { return }
        defer { try? file.close() }
        _ = try? file.seekToEnd()
        try? file.write(contentsOf: Data("[\(version)] \(text.replacing("\n", with: " "))\n".utf8))
    }

    /// Before anything reads the store or the defaults.
    static func prepare() {
        guard let store = info("ZMTestStore"), store.hasPrefix("/tmp/") || store.hasPrefix("/private/tmp/") else {
            fatalError("an update test build needs ZMTestStore in /tmp")
        }
        setenv("APP_STORE", store, 1)
        setenv("ZM_SLOT", "77", 1)
    }

    static func run(model: AppModel) {
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { log("quitting") }
        }
        Task {
            for _ in 0..<100 where !AppDelegate.isLaunched { try? await Task.sleep(for: .milliseconds(100)) }
            for _ in 0..<50 where model.engine.state == .starting { try? await Task.sleep(for: .milliseconds(100)) }
            log("launched bypass=\(model.engine.state) policy=\(NSApp.activationPolicy().rawValue) method=\(model.updates.installer.method)")
            guard info("CFBundleShortVersionString") == "1.0.1", let page = UpdateCheck.pageURL(tag: "v1.0.2") else { return }
            if info("ZMTestBypass") == "on" {
                model.turnOn()
                for _ in 0..<50 where model.engine.state != .running { try? await Task.sleep(for: .milliseconds(100)) }
                log("bypass=\(model.engine.state) pid=\(model.engine.pid ?? 0)")
            }
            guard model.updates.installer.installsInApp else { log("no in-app install"); return }
            // What a click on the notice does.
            model.updates.available = UpdateRelease(version: "1.0.2", url: page)
            startClicking()
            log("start=\(model.updates.installer.start())")
        }
    }

    /// Presses the default button of every window Sparkle opens. A timer in
    /// the common modes: an alert would hold up a task.
    private static func startClicking() {
        var last = "", steps = 0
        let timer = Timer(timeInterval: 0.7, repeats: true) { _ in
            MainActor.assumeIsolated {
                for window in NSApp.windows where window.isVisible {
                    let owner = window.windowController.map { String(describing: type(of: $0)) } ?? ""
                    let isAlert = NSApp.modalWindow === window
                    guard isAlert || owner.hasPrefix("SU"),
                          let button = window.defaultButtonCell?.controlView as? NSButton, button.isEnabled else { continue }
                    let step = "\(isAlert ? "alert" : owner) \(button.title)"
                    // Seen for one tick before it is pressed, so it is drawn.
                    if step != last { last = step; continue }
                    steps += 1
                    picture(window, name: "\(steps)")
                    log("click \(step)\(isAlert ? " [\(texts(window.contentView).joined(separator: " | "))]" : "")")
                    last = ""
                    button.performClick(nil)
                    return
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    private static func texts(_ view: NSView?) -> [String] {
        guard let view else { return [] }
        let own = (view as? NSTextField).map { [$0.stringValue] } ?? []
        return own + view.subviews.flatMap { texts($0) }
    }

    private static func picture(_ window: NSWindow, name: String) {
        guard let folder = info("ZMTestLog").map({ URL(filePath: $0).deletingLastPathComponent() }),
              let view = window.contentView?.superview ?? window.contentView,
              let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: image)
        try? image.representation(using: .png, properties: [:])?
            .write(to: folder.appending(path: "\(URL(filePath: info("ZMTestLog") ?? "").deletingPathExtension().lastPathComponent)-window-\(name).png"))
    }
}
#endif
