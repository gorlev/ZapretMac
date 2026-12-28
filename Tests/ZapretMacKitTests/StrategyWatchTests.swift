import Foundation
import Testing
@testable import ZapretMacKit

private let start = Date(timeIntervalSinceReferenceDate: 0)
private let first = StrategyWatch.Strategy(id: "preset:a", name: "First", arguments: ["--split-pos=1"])
private let second = StrategyWatch.Strategy(id: "preset:b", name: "Second", arguments: ["--tlsrec=midsld"])
private let site = "discord.com"
private let other = "x.com"

private func after(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

private func trial(_ strategy: StrategyWatch.Strategy, _ opens: [String: Int?]) -> Trial {
    var trial = Trial(id: strategy.id, name: strategy.name, arguments: [strategy.flags])
    trial.finish(with: opens.sorted { $0.key < $1.key }.map { host, ms in
        SiteAttempt(site: host, result: ms.map { .opens(milliseconds: $0) } ?? .fails("Timed out"))
    })
    return trial
}

/// On, with `site` proven by the first strategy, and due at 60 s.
private func watch(_ change: (inout StrategyWatch.Conditions) -> Void = { _ in }) -> StrategyWatch {
    var conditions = StrategyWatch.Conditions(isOn: true, network: "home", strategy: first)
    change(&conditions)
    var watch = StrategyWatch(conditions: conditions, now: start)
    watch.addProof(site, strategy: first)
    return watch
}

/// Runs a due check into the scan. Returns when the scan was asked for.
private func failUntilScan(_ watch: inout StrategyWatch, at time: Date, candidates: [String] = [site],
                           opened: Set<String> = []) -> Date {
    #expect(watch.tick(candidates: candidates, at: time) == [.check(candidates)])
    #expect(watch.checked(opened: opened, at: time) == [])
    let again = time.addingTimeInterval(StrategyWatch.Timing.retry)
    #expect(watch.nextWake == again)
    #expect(watch.tick(candidates: candidates, at: again) == [.check([site])])
    #expect(watch.checked(opened: [], at: again) == [.verify([site])])
    #expect(watch.verified(online: true, kinds: [site: .dpi], at: again) == [.scan(candidates)])
    return again
}

@Test func aCheckRunsAfterSettlingAndThenEveryHalfHour() {
    var w = watch()
    #expect(w.nextWake == after(60))
    #expect(w.tick(candidates: [site], at: after(59)) == [])
    #expect(w.tick(candidates: [site], at: after(60)) == [.check([site])])
    #expect(w.checked(opened: [site], at: after(61)) == [])
    #expect(w.nextWake == after(61 + 30 * 60))
    #expect(w.notice == nil)
}

@Test func nothingRunsWhileOffOfflineOrTurnedOff() {
    for change: (inout StrategyWatch.Conditions) -> Void in [{ $0.isOn = false }, { $0.isOnline = false }, { $0.isEnabled = false }] {
        var w = watch(change)
        #expect(w.nextWake == nil)
        #expect(w.tick(candidates: [site], at: after(9999)) == [])
    }
}

@Test func aSiteThatNeverOpenedIsNotWatched() {
    var w = watch()
    #expect(w.watchedSites(from: ["typo.example", site]) == [site])
    #expect(w.tick(candidates: ["typo.example"], at: after(60)) == [])
    #expect(w.nextWake == after(60 + 30 * 60))
}

@Test func atMostTwoSitesAreWatched() {
    var w = watch()
    for host in ["a.com", "b.com", "c.com"] { w.addProof(host, strategy: first) }
    #expect(w.watchedSites(from: ["a.com", "b.com", "c.com"]) == ["a.com", "b.com"])
}

@Test func aSiteThisStrategyNeverOpenedRaisesNoAlarm() {
    var w = watch { $0.strategy = second }
    #expect(w.tick(candidates: [site], at: after(60)) == [.check([site])])
    #expect(w.checked(opened: [], at: after(61)) == [])
    #expect(w.phase == .idle && w.notice == nil)
}

@Test func aBusyAppPostponesTheCheck() {
    var w = watch()
    var busy = w.conditions
    busy.isBusy = true
    #expect(w.update(busy, at: after(50)) == [])
    #expect(w.tick(candidates: [site], at: after(60)) == [])
    #expect(w.nextWake == after(60 + 120))
}

@Test func aScanOfThePersonsStopsARunningCheck() {
    var w = watch()
    let time = failUntilScan(&w, at: after(60))
    var busy = w.conditions
    busy.isBusy = true
    #expect(w.update(busy, at: time) == [.cancel])
    #expect(w.phase == .idle && w.notice == nil)
    #expect(w.nextWake == time.addingTimeInterval(120))
    // A late answer changes nothing.
    #expect(w.scanned([trial(second, [site: 10])], at: time) == [])
}

@Test func aFailureThatPassesIsNotReported() {
    var w = watch()
    _ = w.tick(candidates: [site], at: after(60))
    _ = w.checked(opened: [], at: after(61))
    #expect(w.tick(candidates: [site], at: after(81)) == [.check([site])])
    #expect(w.checked(opened: [site], at: after(82)) == [])
    #expect(w.phase == .idle && w.notice == nil)
}

@Test func noInternetAndASiteThatIsDownAreNotReported() {
    for (online, kind) in [(false, BlockKind.dpi), (true, .ip)] {
        var w = watch()
        _ = w.tick(candidates: [site], at: after(60))
        _ = w.checked(opened: [], at: after(61))
        _ = w.tick(candidates: [site], at: after(81))
        _ = w.checked(opened: [], at: after(82))
        #expect(w.verified(online: online, kinds: [site: kind], at: after(83)) == [])
        #expect(w.phase == .idle && w.notice == nil && !w.isReported)
    }
}

@Test func theFastestStrategyThatOpensEverySiteIsSuggested() {
    var w = watch()
    w.addProof(other, strategy: first)
    let third = StrategyWatch.Strategy(id: "custom:c", name: "Third", arguments: ["--oob"])
    let time = failUntilScan(&w, at: after(60), candidates: [site, other], opened: [other])
    let trials = [trial(first, [site: nil, other: 5]), trial(second, [site: 10, other: nil]), trial(third, [site: 90, other: 80])]
    let notice = StrategyWatch.Notice.found(sites: [site], strategy: third)
    #expect(w.scanned(trials, at: time) == [.notify(notice)])
    #expect(w.notice == notice)
    #expect(w.nextWake == time.addingTimeInterval(30 * 60))
}

@Test func oneAlertPerOutage() {
    var w = watch()
    var time = failUntilScan(&w, at: after(60))
    _ = w.scanned([trial(second, [site: 10])], at: time)
    #expect(w.dismiss() == [.withdraw])
    // Still down half an hour later: one look, no confirmation, no scan, no alert.
    time += 30 * 60
    #expect(w.tick(candidates: [site], at: time) == [.check([site])])
    #expect(w.checked(opened: [], at: time) == [])
    #expect(w.phase == .idle && w.notice == nil)
    // It opens, then fails again: a new outage.
    time += 30 * 60
    _ = w.tick(candidates: [site], at: time)
    #expect(w.checked(opened: [site], at: time) == [.withdraw])
    time = failUntilScan(&w, at: time.addingTimeInterval(30 * 60))
    #expect(w.scanned([], at: time) == [.notify(.nothingFound(sites: [site], kind: .dpi))])
}

@Test func aNewNetworkAllowsANewAlert() {
    var w = watch()
    let time = failUntilScan(&w, at: after(60))
    _ = w.scanned([], at: time)
    var moved = w.conditions
    moved.network = "cafe"
    #expect(w.update(moved, at: time.addingTimeInterval(10)) == [])
    #expect(w.notice != nil)
    // Not right after the last check.
    #expect(w.nextWake == time.addingTimeInterval(5 * 60))
    let again = failUntilScan(&w, at: time.addingTimeInterval(5 * 60))
    #expect(w.scanned([], at: again) == [.notify(.nothingFound(sites: [site], kind: .dpi))])
}

@Test func aBannerFromAnotherNetworkClearsWhenTheSiteOpens() {
    var w = watch()
    let time = failUntilScan(&w, at: after(60))
    _ = w.scanned([], at: time)
    var moved = w.conditions
    moved.network = "cafe"
    _ = w.update(moved, at: time)
    _ = w.tick(candidates: [site], at: time.addingTimeInterval(300))
    #expect(w.checked(opened: [site], at: time.addingTimeInterval(301)) == [.withdraw])
    #expect(w.notice == nil)
}

@Test func goingOfflineAndBackOnTheSameNetworkIsNotANewOutage() {
    var w = watch()
    let time = failUntilScan(&w, at: after(60))
    _ = w.scanned([], at: time)
    var offline = w.conditions
    offline.isOnline = false
    offline.network = ""
    _ = w.update(offline, at: time)
    #expect(w.nextWake == nil)
    var online = offline
    online.isOnline = true
    online.network = "home"
    _ = w.update(online, at: time.addingTimeInterval(600))
    #expect(w.isReported)
    #expect(w.nextWake == time.addingTimeInterval(660))
}

@Test func theStrategyTheModeAndTheSwitchClearTheBanner() {
    for change: (inout StrategyWatch.Conditions) -> Void in [
        { $0.strategy = second }, { $0.isOn = false }, { $0.isTransparent = true }, { $0.isEnabled = false },
    ] {
        var w = watch()
        let time = failUntilScan(&w, at: after(60))
        _ = w.scanned([trial(second, [site: 10])], at: time)
        var next = w.conditions
        change(&next)
        #expect(w.update(next, at: time) == [.withdraw])
        #expect(w.notice == nil && !w.isReported && w.outage.isEmpty)
    }
}

@Test func thePersonsOwnCheckClearsTheBannerAndCountsAsACheck() {
    var w = watch()
    let time = failUntilScan(&w, at: after(60))
    _ = w.scanned([], at: time)
    #expect(w.siteChecked(site, opened: false, at: time) == [])
    #expect(w.notice != nil)
    #expect(w.siteChecked(site, opened: true, at: time) == [.withdraw])
    #expect(w.notice == nil)
    // And no automatic check right after one.
    var fresh = watch()
    _ = fresh.siteChecked(site, opened: true, at: after(50))
    #expect(fresh.nextWake == after(50 + 300))
}

@Test func transparentModeReportsWithoutAScan() {
    var w = watch { $0.isTransparent = true }
    _ = w.tick(candidates: [site], at: after(60))
    _ = w.checked(opened: [], at: after(61))
    _ = w.tick(candidates: [site], at: after(81))
    _ = w.checked(opened: [], at: after(82))
    #expect(w.verified(online: true, kinds: [site: .dpi], at: after(83)) == [.notify(.transparent(sites: [site]))])
}

@Test func aStrategyThatStillWorksInTheScanIsNotBlamed() {
    var w = watch()
    let time = failUntilScan(&w, at: after(60))
    #expect(w.scanned([trial(first, [site: 10]), trial(second, [site: 5])], at: time) == [])
    #expect(w.notice == nil)
    // No scan every half hour either.
    _ = w.tick(candidates: [site], at: time.addingTimeInterval(1800))
    #expect(w.checked(opened: [], at: time.addingTimeInterval(1801)) == [])
    #expect(w.phase == .idle)
}

@Test func automaticSwitchingSaysSoAndCanGoBack() {
    var w = watch { $0.switchesAutomatically = true }
    let time = failUntilScan(&w, at: after(60))
    let notice = StrategyWatch.Notice.switched(sites: [site], from: first, to: second)
    #expect(w.scanned([trial(second, [site: 10])], at: time) == [.switchTo(second), .notify(notice)])
    // The app reports the new strategy: the notice stays.
    #expect(w.update(w.conditions, at: time) == [])
    #expect(w.notice == notice)
    // The site opens with the new strategy: the notice still stays.
    _ = w.tick(candidates: [site], at: time.addingTimeInterval(1800))
    _ = w.checked(opened: [site], at: time.addingTimeInterval(1801))
    #expect(w.notice == notice)

    #expect(w.goBack() == [.withdraw, .switchTo(first)])
    #expect(w.conditions.strategy == first && w.notice == nil)
    // The old strategy still fails: it does not switch again.
    _ = w.tick(candidates: [site], at: time.addingTimeInterval(3700))
    #expect(w.checked(opened: [], at: time.addingTimeInterval(3701)) == [])
    #expect(w.phase == .idle)
}

@Test func automaticSwitchingNeverBreaksTheOtherSite() {
    var w = watch { $0.switchesAutomatically = true }
    w.addProof(other, strategy: first)
    let time = failUntilScan(&w, at: after(60), candidates: [site, other], opened: [other])
    let notice = StrategyWatch.Notice.found(sites: [site], strategy: second)
    #expect(w.scanned([trial(second, [site: 10, other: nil])], at: time) == [.notify(notice)])
}

@Test func checkNowAnswersAndTheAnswerGoesAway() {
    var w = watch { $0.isEnabled = false }
    #expect(w.checkNow(candidates: [site], at: start) == [.check([site])])
    #expect(w.isManual)
    _ = w.checked(opened: [site], at: after(1))
    #expect(w.notice == .working(sites: [site]))
    #expect(w.nextWake == after(21))
    _ = w.tick(candidates: [site], at: after(21))
    #expect(w.notice == nil && w.nextWake == nil)
}

@Test func checkNowStartsWatchingANewSite() {
    var w = watch()
    #expect(w.checkNow(candidates: ["new.example"], at: start) == [.check(["new.example"])])
    _ = w.checked(opened: ["new.example"], at: after(1))
    #expect(w.watchedSites(from: ["new.example"]) == ["new.example"])
    _ = w.checkNow(candidates: ["typo.example"], at: after(2))
    _ = w.checked(opened: [], at: after(3))
    #expect(w.notice == .neverOpened(sites: ["typo.example"]))
    #expect(!w.hasOpened("typo.example"))
}

@Test func checkNowExplainsWhyThereIsNothingToSay() {
    var w = watch()
    #expect(w.checkNow(candidates: [], at: start) == [])
    #expect(w.notice == .nothingToWatch)
    var offline = watch { $0.isOnline = false }
    #expect(offline.checkNow(candidates: [site], at: start) == [])
    #expect(offline.notice == .noInternet)
    var off = watch { $0.isOn = false }
    #expect(off.checkNow(candidates: [site], at: start) == [])
    #expect(off.notice == nil)
}

@Test func checkNowShowsADismissedOutageAgainWithoutANotification() {
    var w = watch()
    let time = failUntilScan(&w, at: after(60))
    _ = w.scanned([], at: time)
    _ = w.dismiss()
    _ = w.checkNow(candidates: [site], at: time)
    _ = w.checked(opened: [], at: time)
    _ = w.tick(candidates: [site], at: time.addingTimeInterval(20))
    _ = w.checked(opened: [], at: time)
    _ = w.verified(online: true, kinds: [site: .dns], at: time)
    #expect(w.scanned([], at: time) == [])
    #expect(w.notice == .nothingFound(sites: [site], kind: .dns))
}

@Test func anAnswerDoesNotLoseTheProblem() {
    var w = watch()
    let time = failUntilScan(&w, at: after(60))
    _ = w.scanned([], at: time)
    var offline = w.conditions
    offline.isOnline = false
    _ = w.update(offline, at: time)
    _ = w.checkNow(candidates: [site], at: time)
    #expect(w.notice == .noInternet)
    #expect(w.dismiss() == [])
    #expect(w.notice == .nothingFound(sites: [site], kind: .dpi))
}

@Test func wakingWaitsForTheNetwork() {
    var w = watch()
    _ = w.tick(candidates: [site], at: after(60))
    #expect(w.woke(at: after(9000)) == [.cancel])
    #expect(w.nextWake == after(9060))
}

@Test func proofsStaySmallAndCodable() throws {
    var w = watch()
    for i in 0..<30 { w.addProof("site\(i).com", strategy: first) }
    for i in 0..<12 { w.addProof("site29.com", strategy: .init(id: "s\(i)", name: "", arguments: ["--split-pos=\(i)"])) }
    #expect(w.proofs.count == 20 && w.proofs.last?.strategies.count == 8)
    let data = try JSONEncoder().encode(w.proofs)
    #expect(try JSONDecoder().decode([StrategyWatch.Proof].self, from: data) == w.proofs)
}

@Test func onlySitesTheBypassCoversCount() {
    let list: Set = ["discord.com"], never: Set = ["cdn.discord.com"]
    #expect(StrategyWatch.covers("Discord.com", scope: .listOnly, include: list, exclude: never))
    #expect(StrategyWatch.covers("www.discord.com", scope: .listOnly, include: list, exclude: never))
    #expect(!StrategyWatch.covers("a.cdn.discord.com", scope: .listOnly, include: list, exclude: never))
    #expect(!StrategyWatch.covers("x.com", scope: .listOnly, include: list, exclude: never))
    #expect(StrategyWatch.covers("x.com", scope: .allSites, include: [], exclude: never))
    #expect(!StrategyWatch.covers("cdn.discord.com", scope: .allSites, include: [], exclude: never))
}
