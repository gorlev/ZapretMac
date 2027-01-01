import Foundation
import ZapretMacKit

/// Why a Shortcuts action failed. Shortcuts and Siri show the text.
nonisolated enum BypassActionError: Error, Equatable, CustomLocalizedStringResourceConvertible {
    case notReady
    case failed(String)
    case stopped
    case timedOut
    case strategyMissing
    case stillOn

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notReady: "ZapretMac is still opening. Try again in a moment."
        case .failed(let reason): "The bypass could not start: \(reason)"
        case .stopped: "The bypass was turned off before it was ready."
        case .timedOut: "The bypass did not start in time. The log in ZapretMac may say why."
        case .strategyMissing: "This strategy is no longer in ZapretMac."
        case .stillOn: "The bypass is still on, because macOS needs an administrator password to put this Mac's proxy settings back."
        }
    }
}

/// What the Shortcuts actions do, on the running app's model.
extension AppModel {
    /// Shortcuts gives an action about 30 seconds; launch and start stay well below.
    static let actionLimit = Duration.seconds(12)

    /// The running app's model, once its launch work is done: an action can be
    /// what started the app.
    static func forAction() async throws -> AppModel {
        let deadline = ContinuousClock.now + actionLimit
        while !AppDelegate.isLaunched {
            guard ContinuousClock.now < deadline else { throw BypassActionError.notReady }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard let model = AppDelegate.model else { throw BypassActionError.notReady }
        return model
    }

    /// Turns the bypass on and returns once it takes connections.
    func turnOnAndWait(limit: Duration = actionLimit) async throws {
        if !engine.isOn { turnOn() }
        try await waitUntilRunning(limit: limit)
    }

    /// Turns the bypass off and returns once the Mac's proxy settings are back.
    func turnOffAndWait(limit: Duration = actionLimit) async throws {
        turnOff()
        let deadline = ContinuousClock.now + limit
        while isTurningOff, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
        guard !engine.isOn else { throw BypassActionError.stillOn }
        while proxy.isApplied, proxy.isBusy || proxy.lastError == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    /// Chooses a strategy. A running bypass restarts with it.
    func chooseAndWait(strategy id: String, limit: Duration = actionLimit) async throws {
        guard strategyChoices.contains(where: { $0.id == id }) else { throw BypassActionError.strategyMissing }
        choose(strategy: id)
        if engine.isOn { try await waitUntilRunning(limit: limit) }
    }

    /// Built-in strategies, then the person's own.
    var strategyChoices: [(id: String, name: String)] {
        Preset.all.map { ("preset:\($0.id)", $0.name) } + customStrategies().map { ($0.selectionID, $0.name) }
    }

    private func waitUntilRunning(limit: Duration) async throws {
        let deadline = ContinuousClock.now + limit
        while engine.state != .running {
            switch engine.state {
            case .failed(let reason): throw BypassActionError.failed(reason)
            case .stopped: throw BypassActionError.stopped
            case .starting, .running: break
            }
            guard ContinuousClock.now < deadline else { throw BypassActionError.timedOut }
            try await Task.sleep(for: .milliseconds(50))
        }
        // The next step of a shortcut may open a site, so the proxy should be in
        // place. A proxy problem shows in the app; the bypass itself runs.
        guard prefs.useSystemProxy, !prefs.transparentMode else { return }
        while !proxy.isApplied, proxy.isBusy || proxy.lastError == nil, engine.isOn, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
    }
}
