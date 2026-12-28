import Foundation

/// Which way the Toggle Bypass action goes.
public enum ShortcutToggle {
    /// Turning on at launch counts as the action's own doing for this long.
    public static let launchWindow: TimeInterval = 5

    /// An action can start the app itself, and "turn on when ZapretMac opens" may
    /// have switched the bypass on a moment before it runs. The person saw it
    /// off, so it stays on.
    public static func turnsOn(isOn: Bool, startsOnLaunch: Bool, sinceLaunch: TimeInterval?) -> Bool {
        guard isOn else { return true }
        guard startsOnLaunch, let sinceLaunch else { return false }
        return sinceLaunch < launchWindow
    }
}
