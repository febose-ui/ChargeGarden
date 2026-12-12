import Foundation
import SwiftUI
import AppKit

/// Cross-surface readout regression. One fake input sequence drives the shared readout; the
/// dashboard, popover and menu bar must agree on current / last known / unavailable at every
/// step, keep a real 0% distinct from no reading, show Retry progress without a second provider
/// call, and never let an old response replace a newer one. No helper call, no hardware access.
@MainActor func readoutCrossSurfaceRegression() async {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-harness-readout-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    let clock = FakeClock(Date(timeIntervalSinceReferenceDate: 786_000_000))
    let reader = GatedBatteryReader()
    let helper = RefusingHelper()
    let model = BatteryModel(backend: helper, store: StateStore(url: temp.appendingPathComponent("state.json")), startPolling: false,
                             batteryReader: { await reader.read() }, now: { clock.now },
                             dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")),
                             monotonicNow: { clock.monotonic })
    func reading(_ percent: Int) -> BatterySnapshot {
        var s = BatterySnapshot(); s.available = true; s.percent = percent
        s.plugged = true; s.sourceKnown = true; s.charging = false; s.chargingKnown = true; s.watts = 0
        return s
    }
    func agree(_ step: String, _ expected: ShownFreshness) -> ReadoutSurfaces {
        let shown = ReadoutSurfaces(model, now: clock.now)
        for (surface, freshness) in shown.signals {
            expect(freshness == expected, "\(step): \(surface) says \(freshness.rawValue), expected \(expected.rawValue) — heading \"\(shown.dashboardTitle)\", sentence \"\(shown.dashboardExplanation.prefix(60))…\", line \"\(shown.popoverLine)\"")
        }
        return shown
    }
    func startRetry(_ step: String) async -> Task<BatterySnapshot, Never>? {
        let task = model.requestBatteryRetry()
        expect(task != nil, "\(step): Retry starts a read")
        expect(await reader.waitForPendingRead(), "\(step): the read reached the fake source")
        return task
    }

    // 1. No first reading.
    var shown = agree("no first reading", .unavailable)
    expect(shown.dashboardPercent == "—%" && shown.popoverPercent == "—%" && shown.menuPercent == "—%",
           "no first reading: every percentage is the placeholder (\(shown.dashboardPercent), \(shown.popoverPercent), \(shown.menuPercent))")
    expect(shown.popoverRetry.map { $0 == ("Retry", true) } == true && shown.menuRetry.map { $0 == ("Retry Battery Reading", true) } == true,
           "no first reading: popover and menu bar both offer Retry")

    // 2. First Retry in progress, then a real 0% reading.
    let first = await startRetry("first read")
    shown = ReadoutSurfaces(model, now: clock.now)
    expect(shown.popoverRetry.map { $0 == ("Refreshing…", false) } == true && shown.menuRetry.map { $0 == ("Refreshing Battery Reading…", false) } == true
           && shown.popoverLine.contains("refreshing now") && shown.menuToolTip.contains("refreshing now") && shown.menuDescription.hasSuffix("· refreshing"),
           "first read: popover and menu bar both show progress and disable Retry")
    expect(model.requestBatteryRetry() == nil && model.requestBatteryRetry() == nil && reader.calls == 1,
           "first read: repeated Retry while refreshing starts no second provider read (calls \(reader.calls))")
    reader.release(reading(0))
    _ = await first?.value
    shown = agree("fresh 0% reading", .current)
    expect(shown.dashboardPercent == "0%" && shown.popoverPercent == "0%" && shown.menuPercent == "0%",
           "fresh 0% reading: a real 0% is shown as 0% everywhere, not as no reading")

    // 3. The reading ages while a refresh is pending.
    clock.now = clock.now.addingTimeInterval(100)
    let stale = await startRetry("stale refresh")
    shown = agree("stale while refreshing", .lastKnown)
    expect(shown.popoverPercent == "0%" && shown.menuPercent == "0%", "stale while refreshing: the retained 0% stays a reading")

    // 4. That refresh fails; the 0% is kept as last known.
    reader.release(BatterySnapshot())
    _ = await stale?.value
    shown = agree("failed refresh", .lastKnown)
    expect(shown.dashboardPercent == "0%" && shown.popoverPercent == "0%" && shown.menuPercent == "0%",
           "failed refresh: the last known 0% is kept, not turned into no reading")
    expect(shown.popoverRetry.map { $0 == ("Retry", true) } == true && shown.menuRetry != nil, "failed refresh: Retry is offered again")

    // 5. Recovery.
    clock.now = clock.now.addingTimeInterval(5)
    let recover = await startRetry("recovery")
    reader.release(reading(40))
    _ = await recover?.value
    shown = agree("recovered", .current)
    expect(shown.popoverPercent == "40%" && shown.menuPercent == "40%" && shown.popoverRetry == nil && shown.menuRetry == nil,
           "recovered: 40% everywhere and no Retry offered")
    let recoveredAt = clock.now
    let recoveredUptime = clock.monotonic

    // 6. An old response arrives after a newer refresh starts, and again after it finishes.
    clock.now = clock.now.addingTimeInterval(5)
    let newer = await startRetry("newer refresh")
    let newerStart = clock.now
    let newerUptime = clock.monotonic
    model.recordBatterySnapshot(reading(77), at: recoveredAt.addingTimeInterval(-3), background: false, monotonic: recoveredUptime - 3)
    expect(model.readout.snapshot.percent == 40 && model.battery.percent == 40,
           "an old response that began before the last accepted read is ignored while a newer refresh is pending")
    clock.now = clock.now.addingTimeInterval(1)
    reader.release(reading(41))
    _ = await newer?.value
    model.recordBatterySnapshot(reading(77), at: newerStart.addingTimeInterval(-1), background: false, monotonic: newerUptime - 1)
    shown = agree("after old response", .current)
    expect(model.readout.snapshot.percent == 41 && shown.popoverPercent == "41%" && shown.menuPercent == "41%" && shown.dashboardPercent == "41%",
           "an old response arriving after the newer result does not replace it (shown \(shown.popoverPercent))")
    expect(reader.calls == 4, "exactly one provider read per accepted Retry (calls \(reader.calls))")

    // 7. A mode heading (calibration phase from the helper's last status, set directly: no call)
    // with a reading that has aged: the heading stays the mode, every freshness signal says last
    // known, and VoiceOver marks the percentage itself.
    model.calibration = ["phase": "ChargeToFull"]
    shown = agree("mode heading, current", .current)
    expect(!shown.headingIsPowerSource && shown.dashboardTitle == "Calibration · Recharging until full" && !shown.menuDescription.contains("Last known"),
           "mode heading, current: the mode is the heading and nothing is marked last known")
    clock.now = clock.now.addingTimeInterval(100)
    shown = agree("mode heading, stale", .lastKnown)
    expect(shown.menuDescription.contains("· Last known 41 percent ·"),
           "mode heading, stale: VoiceOver says the 41% is last known (\(shown.menuDescription))")
    expect(helper.calls.isEmpty, "the readout checks never reach the helper (calls: \(helper.calls))")
}

@MainActor func featureFinderAndDiagnosticsPrivacyChecks() {
    let pages = Set(FeatureCatalog.entries.map(\.page))
    let canonicalTabs = Set(NavSection.all.flatMap { $0.tabs.map(\.id) })
    expect(pages.isSuperset(of: canonicalTabs), "feature finder: every canonical page and sub-page has an entry")
    expect(NavSection.canonical("care") == "charge" && NavSection.canonical("other") == "appearance" && NavSection.canonical("automation") == "schedule",
           "feature finder: older tab ids still canonicalise to covered pages")
    expect(FeatureCatalog.matching("magsafe").contains { $0.page == "magsafe" } && FeatureCatalog.matching("backup").contains { $0.page == "general" },
           "feature finder: search reaches feature detail text")
    let privateText = #"{"token":"abc123","note":"log at /Users/alice/Library/Application Support/ChargeGarden/state.json"}"#
    let redacted = DiagnosticsReport.redact(privateText, homeDirectory: "/Users/alice")
    expect(!redacted.contains("abc123") && !redacted.contains("/Users/alice") && redacted.contains("<redacted>"),
           "diagnostics: secrets and private home paths are redacted")
}
