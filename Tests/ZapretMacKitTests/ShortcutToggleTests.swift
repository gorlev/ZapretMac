import Testing
@testable import ZapretMacKit

@Suite struct ShortcutToggleTests {
    @Test func switchesTheOtherWay() {
        #expect(ShortcutToggle.turnsOn(isOn: false, startsOnLaunch: false, sinceLaunch: 600))
        #expect(!ShortcutToggle.turnsOn(isOn: true, startsOnLaunch: false, sinceLaunch: 1))
        #expect(!ShortcutToggle.turnsOn(isOn: true, startsOnLaunch: true, sinceLaunch: 600))
        #expect(!ShortcutToggle.turnsOn(isOn: true, startsOnLaunch: true, sinceLaunch: nil))
    }

    @Test func aBypassTurnedOnByTheLaunchItselfStaysOn() {
        #expect(ShortcutToggle.turnsOn(isOn: true, startsOnLaunch: true, sinceLaunch: 1))
    }
}
