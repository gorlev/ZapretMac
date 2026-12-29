import AppKit
import Observation

/// Things VoiceOver says by itself.
enum Announce {
    /// Only while VoiceOver runs. High priority, so what it reads next does not cut it off.
    static func now(_ text: String) {
        guard NSWorkspace.shared.isVoiceOverEnabled, !text.isEmpty else { return }
        // The app element, not a window: a menu bar app often has none open.
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// What to say when the bypass goes from one settled state to another.
    /// nil for no change (a restart that ends up on again) and for starting.
    static func bypass(from old: Engine.State, to new: Engine.State) -> String? {
        guard old != new else { return nil }
        return switch new {
        case .running: String(localized: "Bypass is on")
        case .stopped: String(localized: "Bypass is off")
        case .failed(let message): String(localized: "tpws stopped") + ". " + message
        case .starting: nil
        }
    }
}

/// Watches the engine, not a page, so the menu bar, the global shortcut,
/// Shortcuts, and network rules are all heard.
final class BypassAnnouncer {
    private let engine: Engine
    private let say: @MainActor (String) -> Void
    /// The last state that was not starting.
    private var settled: Engine.State

    init(engine: Engine, say: @escaping @MainActor (String) -> Void = Announce.now) {
        self.engine = engine
        self.say = say
        settled = engine.state
        watch()
    }

    private func watch() {
        withObservationTracking {
            _ = engine.state
        } onChange: { [weak self] in
            // Read on the next turn: a restart passes through stopped and
            // starting at once, and only where it ends up counts.
            Task { @MainActor in self?.changed() }
        }
    }

    private func changed() {
        watch()
        let new = engine.state
        if new == .starting {
            // Turned on again after a failure: the same failure is news once more.
            if case .failed = settled { settled = .stopped }
            return
        }
        if let text = Announce.bypass(from: settled, to: new) { say(text) }
        settled = new
    }
}
