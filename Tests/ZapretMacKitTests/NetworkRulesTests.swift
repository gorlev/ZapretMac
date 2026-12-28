import Foundation
import Testing
@testable import ZapretMacKit

struct NetworkSwitcherTests {
    private let home = SavedNetwork(name: "Home", ssid: "h", strategy: "preset:b", bypass: .on)
    private let office = SavedNetwork(name: "Office", ssid: "o", bypass: .off)
    private var saved: [SavedNetwork] { [home, office] }

    private func set(_ strategy: String, _ isOn: Bool) -> BypassSetting { BypassSetting(strategy: strategy, isOn: isOn) }

    @Test func joiningAppliesAndLeavingRestores() {
        var s = NetworkSwitcher()
        #expect(s.joined(.known("cafe"), saved: saved, now: set("a", false)) == set("a", false))
        #expect(s.joined(.known("h"), saved: saved, now: set("a", false)) == set("preset:b", true))
        #expect(s.generalStrategy == "a")
        #expect(s.joined(.known("cafe"), saved: saved, now: set("preset:b", true)) == set("a", false))
        #expect(s.generalStrategy == nil && s.generalIsOn == nil)
    }

    @Test func aManualChangeLastsUntilAnotherNetwork() {
        var s = NetworkSwitcher()
        _ = s.joined(.known("h"), saved: saved, now: set("a", true))
        // The same network again, after sleep or offline: the manual choice stays.
        #expect(s.joined(.known("h"), saved: saved, now: set("c", false)) == set("c", false))
        // Another network: the general setting, not the manual one.
        #expect(s.joined(.unknown, saved: saved, now: set("c", false)) == set("a", true))
        #expect(s.joined(.known("h"), saved: saved, now: set("a", true)) == set("preset:b", true))
    }

    @Test func fromOneSavedNetworkToAnotherKeepsTheGeneralSetting() {
        var s = NetworkSwitcher()
        _ = s.joined(.known("h"), saved: saved, now: set("a", true))
        // Office sets no strategy: the general one is back, and the bypass goes off.
        #expect(s.joined(.known("o"), saved: saved, now: set("preset:b", true)) == set("a", false))
        #expect(s.joined(.unknown, saved: saved, now: set("a", false)) == set("a", true))
    }

    @Test func whatANetworkLeavesAloneIsAnOrdinaryChange() {
        var s = NetworkSwitcher()
        _ = s.joined(.known("o"), saved: saved, now: set("a", true))
        // Office does not set the strategy, so choosing one there is general.
        #expect(s.joined(.unknown, saved: saved, now: set("c", false)) == set("c", true))
    }

    @Test func unknownNetworksAreNotToldApart() {
        var s = NetworkSwitcher()
        _ = s.joined(.unknown, saved: saved, now: set("a", false))
        #expect(s.joined(.unknown, saved: saved, now: set("c", true)) == set("c", true))
    }

    @Test func quittingOnASavedNetworkKeepsTheGeneralStrategy() {
        // The app quit at home: the strategy in use is Home's, the general one was saved.
        var s = NetworkSwitcher(generalStrategy: "a")
        #expect(s.launched(on: .known("cafe"), saved: saved, strategy: "preset:b", turnsOn: false) == set("a", false))
        #expect(s.generalStrategy == nil)

        s = NetworkSwitcher(generalStrategy: "a")
        #expect(s.launched(on: .known("h"), saved: saved, strategy: "preset:b", turnsOn: false) == set("preset:b", true))
        #expect(s.generalStrategy == "a")
        #expect(s.joined(.unknown, saved: saved, now: set("preset:b", true)) == set("a", false))
    }

    @Test func aNetworksOffBeatsTurnOnAtLaunch() {
        var s = NetworkSwitcher()
        #expect(s.launched(on: .known("o"), saved: saved, strategy: "a", turnsOn: true) == set("a", false))
        #expect(s.joined(.unknown, saved: saved, now: set("a", false)) == set("a", true))
    }

    @Test func launchBeforeTheNetworkIsKnown() {
        var s = NetworkSwitcher(generalStrategy: "a")
        #expect(s.launched(on: nil, saved: saved, strategy: "preset:b", turnsOn: true) == set("preset:b", true))
        #expect(s.generalStrategy == "a")
        #expect(s.joined(.known("o"), saved: saved, now: set("preset:b", true)) == set("a", false))
    }

    @Test func editingAppliesOnlyWhatChanged() {
        var s = NetworkSwitcher()
        _ = s.joined(.known("h"), saved: saved, now: set("a", false))
        var renamed = home
        renamed.name = "Flat"
        // A manual change survives a new name.
        #expect(s.edited(from: saved, to: [renamed, office], now: set("c", false)) == set("c", false))
        var other = renamed
        other.strategy = "preset:d"
        #expect(s.edited(from: [renamed, office], to: [other, office], now: set("c", false)) == set("preset:d", false))
        #expect(s.generalStrategy == "a")
        // Removing it puts the general setting back.
        #expect(s.edited(from: [other, office], to: [office], now: set("preset:d", true)) == set("a", false))
        // Editing a network the Mac is not on changes nothing.
        #expect(s.edited(from: [office], to: [], now: set("a", false)) == set("a", false))
    }

    @Test func addingTheCurrentNetworkKeepsTodaysStrategyAsGeneral() {
        var s = NetworkSwitcher()
        _ = s.joined(.known("h"), saved: [], now: set("a", true))
        #expect(s.edited(from: [], to: [home], now: set("a", true)) == set("preset:b", true))
        #expect(s.joined(.unknown, saved: [home], now: set("preset:b", true)) == set("a", true))
    }

    @Test func aBackupReplacesTheGeneralStrategyOnly() {
        var s = NetworkSwitcher()
        #expect(s.setGeneral(strategy: "z", now: "a") == "z")
        _ = s.joined(.known("h"), saved: saved, now: set("a", true))
        #expect(s.setGeneral(strategy: "z", now: "preset:b") == "preset:b")
        #expect(s.joined(.unknown, saved: saved, now: set("preset:b", true)) == set("z", true))
    }

    @Test func losingTheNameBringsTheGeneralSettingBack() {
        // Location access was taken away: the entry stays, the network is unknown.
        var s = NetworkSwitcher()
        _ = s.joined(.known("h"), saved: saved, now: set("a", false))
        #expect(s.joined(.unknown, saved: saved, now: set("preset:b", true)) == set("a", false))
        #expect(s.current(in: saved) == nil)
        #expect(s.joined(.known("h"), saved: saved, now: set("a", false)) == set("preset:b", true))
    }

    @Test func savedNetworksSurviveJSON() throws {
        let data = try JSONEncoder().encode(saved)
        #expect(try JSONDecoder().decode([SavedNetwork].self, from: data) == saved)
    }
}

struct NetworkReadingTests {
    @Test func theNameCountsOnlyWhenWiFiCarriesTheTraffic() {
        #expect(NetworkReading(carrier: .wifi, name: "Home") == .wifi("Home"))
        #expect(NetworkReading(carrier: .wired, name: "Home") == .wired)
        #expect(NetworkReading(carrier: .none, name: "Home") == .offline)
        #expect(NetworkReading(carrier: .wifi, name: nil) == .unnamedWiFi)
        #expect(NetworkReading(carrier: .wifi, name: "") == .unnamedWiFi)
    }

    @Test func aMissingNameCountsOnlyAtTheLastLook() {
        #expect(NetworkReading.unnamedWiFi.place(isLast: false) == nil)
        #expect(NetworkReading.unnamedWiFi.place(isLast: true) == .unknown)
        #expect(NetworkReading.offline.place(isLast: true) == nil)
        #expect(NetworkReading.wired.place(isLast: false) == .unknown)
        #expect(NetworkReading.wifi("Home").place(isLast: false) == .known("Home"))
    }
}
