import AppIntents
import ZapretMacKit

// Actions for the Shortcuts app, Spotlight, and Siri. They run in the app, which
// macOS starts in the background with no window when it is not running.
// tools/appintents.sh writes the list of actions the system reads.

nonisolated struct TurnOnBypassIntent: AppIntent {
    static let title: LocalizedStringResource = "Turn On Bypass"
    static let description = IntentDescription("Turns on the bypass in ZapretMac and waits until it is ready.")
    static let supportedModes: IntentModes = .background

    @MainActor func perform() async throws -> some IntentResult {
        try await AppModel.forAction().turnOnAndWait()
        return .result()
    }
}

nonisolated struct TurnOffBypassIntent: AppIntent {
    static let title: LocalizedStringResource = "Turn Off Bypass"
    static let description = IntentDescription("Turns off the bypass in ZapretMac and restores the Mac's proxy settings.")
    static let supportedModes: IntentModes = .background

    @MainActor func perform() async throws -> some IntentResult {
        try await AppModel.forAction().turnOffAndWait()
        return .result()
    }
}

nonisolated struct ToggleBypassIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Bypass"
    static let description = IntentDescription("Turns the bypass on when it is off, and off when it is on. Returns whether it is on now.")
    static let supportedModes: IntentModes = .background

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        let model = try await AppModel.forAction()
        let on = ShortcutToggle.turnsOn(isOn: model.engine.isOn, startsOnLaunch: model.prefs.startOnLaunch || model.networks.turnedOnAtLaunch,
                                        sinceLaunch: AppDelegate.launchedAt.map { -$0.timeIntervalSinceNow })
        if on { try await model.turnOnAndWait() } else { try await model.turnOffAndWait() }
        return .result(value: on)
    }
}

nonisolated struct GetBypassStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Bypass Status"
    static let description = IntentDescription("Returns whether the bypass is on.")
    static let supportedModes: IntentModes = .background

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<Bool> & ProvidesDialog {
        let on = try await AppModel.forAction().engine.isOn
        return .result(value: on, dialog: on ? "Bypass is on" : "Bypass is off")
    }
}

// `nonisolated` does not go with @Parameter, so the static parts say it themselves.
struct ChooseStrategyIntent: AppIntent {
    nonisolated static let title: LocalizedStringResource = "Choose Strategy"
    nonisolated static let description = IntentDescription("Chooses the strategy ZapretMac uses. A running bypass restarts with it.")
    nonisolated static let supportedModes: IntentModes = .background

    @Parameter(title: "Strategy")
    var strategy: StrategyEntity

    nonisolated static var parameterSummary: some ParameterSummary { Summary("Use the strategy \(\.$strategy)") }

    init() {}
    init(strategy: StrategyEntity) { self.strategy = strategy }

    @MainActor func perform() async throws -> some IntentResult {
        try await AppModel.forAction().chooseAndWait(strategy: strategy.id)
        return .result()
    }
}

/// A built-in strategy or one of the person's own.
nonisolated struct StrategyEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Strategy"
    static let defaultQuery = StrategyQuery()

    /// "preset:<id>" or "custom:<uuid>", as `Prefs.strategyID`.
    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation {
        // Already translated, or the person's own words.
        DisplayRepresentation(title: LocalizedStringResource(stringLiteral: name))
    }
}

nonisolated struct StrategyQuery: EntityStringQuery {
    @MainActor func entities(for identifiers: [String]) async throws -> [StrategyEntity] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }

    @MainActor func entities(matching string: String) async throws -> [StrategyEntity] {
        try await suggestedEntities().filter { $0.name.localizedStandardContains(string) }
    }

    @MainActor func suggestedEntities() async throws -> [StrategyEntity] {
        try await AppModel.forAction().strategyChoices.map { StrategyEntity(id: $0.id, name: $0.name) }
    }
}

/// Ready-made shortcuts: they show in Shortcuts and Spotlight with no setup.
nonisolated struct ZapretMacShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: TurnOnBypassIntent(),
                    phrases: ["Turn on \(.applicationName)", "Turn on the bypass in \(.applicationName)"],
                    shortTitle: "Turn On Bypass", systemImageName: "checkmark.shield")
        AppShortcut(intent: TurnOffBypassIntent(),
                    phrases: ["Turn off \(.applicationName)", "Turn off the bypass in \(.applicationName)"],
                    shortTitle: "Turn Off Bypass", systemImageName: "shield.slash")
        AppShortcut(intent: ToggleBypassIntent(),
                    phrases: ["Toggle \(.applicationName)", "Toggle the bypass in \(.applicationName)"],
                    shortTitle: "Toggle Bypass", systemImageName: "shield.lefthalf.filled")
        AppShortcut(intent: GetBypassStatusIntent(),
                    phrases: ["Is \(.applicationName) on", "Get the bypass status in \(.applicationName)"],
                    shortTitle: "Get Bypass Status", systemImageName: "questionmark.circle")
    }
}
