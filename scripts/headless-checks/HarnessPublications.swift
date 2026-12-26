import Foundation
import SwiftUI
import AppKit
import Combine

/// Every publication of the model re-evaluates all visible views, so a routine poll may publish its
/// result once and nothing else. Requested reads still announce themselves at once.
@MainActor func publicationCostRegression() async {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-harness-publications-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    let clock = FakeClock(Date(timeIntervalSinceReferenceDate: 788_000_000))
    let reader = GatedBatteryReader()
    let model = BatteryModel(backend: RefusingHelper(), store: StateStore(url: temp.appendingPathComponent("state.json")), startPolling: false,
                             batteryReader: { await reader.read() }, now: { clock.now },
                             dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")), monotonicNow: { clock.monotonic })
    var reading = BatterySnapshot(); reading.available = true; reading.percent = 64
    reading.plugged = true; reading.sourceKnown = true; reading.charging = false; reading.chargingKnown = true
    model.recordBatterySnapshot(reading, at: clock.now)
    model.showReadoutForChecks()

    // A quick routine read: silent start, one readout publication carrying the finished state.
    var before = model.readoutRevision, refreshingWhenPublished: [Bool] = []
    model.readoutDidChange = { refreshingWhenPublished.append(model.readoutRefreshing) }
    var poll = Task { @MainActor in await model.refreshBatteryReadout(background: true, allowReuse: false) }
    expect(await reader.waitForPendingRead(), "publications: the routine read reached the source")
    expect(model.readoutRefreshing && model.readoutRevision == before, "publications: a routine read starts without redrawing")
    reader.release(reading); _ = await poll.value
    expect(model.readoutRevision == before + 1 && refreshingWhenPublished == [false],
           "publications: a routine read publishes once, already finished (\(model.readoutRevision - before), \(refreshingWhenPublished))")

    // A slow routine read is mentioned while it is still pending.
    before = model.readoutRevision
    poll = Task { @MainActor in await model.refreshBatteryReadout(background: true, allowReuse: false) }
    expect(await reader.waitForPendingRead(), "publications: the slow read reached the source")
    for _ in 0..<400 where model.readoutRevision == before { try? await Task.sleep(nanoseconds: 10_000_000) }
    expect(model.readoutRefreshing && model.readoutRevision == before + 1, "publications: a slow routine read is announced once")
    reader.release(reading); _ = await poll.value

    // A requested read is announced at once.
    before = model.readoutRevision
    let retry = model.requestBatteryRetry()
    expect(await reader.waitForPendingRead(), "publications: the requested read reached the source")
    expect(model.readoutRevision == before + 1, "publications: a requested read is announced at once")
    reader.release(reading); _ = await retry?.value
    model.readoutDidChange = nil

    // An unreachable helper is polled again and again; only the first failure changes anything.
    model.config = ["limit": 80]; model.calibrationReadFailed = true
    model.clearHelperReadings()
    expect(model.config.isEmpty && !model.calibrationReadFailed && model.care == nil, "publications: a lost helper clears its readings")
    model.setHelperConnectionMessage(.installOrReconnect)
    var published = 0
    let watch = model.objectWillChange.sink { published += 1 }
    model.clearHelperReadings()
    model.setHelperConnectionMessage(.installOrReconnect)
    expect(published == 0, "publications: an unchanged helper state redraws nothing (\(published))")
    watch.cancel()
}

/// The vectorised chart receives every measured sample once, keyed by run, and draws one-sample
/// runs as points instead of invisible lines.
func chartRunRegression() {
    let t0 = Date(timeIntervalSinceReferenceDate: 788_000_000)
    func sample(_ minute: Double, _ value: Double) -> ChartSample { ChartSample(time: t0.addingTimeInterval(minute * 60), value: value) }
    let runs = [[sample(0, 8), sample(0, 9), sample(1, 10)], [sample(9, 40)], [sample(20, 50), sample(21, 51)]]
    let chart = TelemetryChart(segments: runs, title: "Level", color: .green)
    expect(chart.plottedRuns.map(\.run) == [0, 0, 0, 2, 2] && chart.plottedRuns.map(\.value) == [8, 9, 10, 50, 51],
           "chart runs: lines keep every sample, including duplicate timestamps, and never join across a gap")
    expect(chart.isolatedSamples == [sample(9, 40)], "chart runs: a one-sample run is drawn as a point")
    let single = TelemetryChart(segments: [[sample(0, 5)]], title: "Health", color: .pink, plotsIsolatedPoints: true)
    expect(single.plottedRuns.isEmpty && single.isolatedSamples.count == 1, "chart runs: a lone sample is visible when the chart opts in")
}

/// Cached colours must equal the uncached ones in both appearances: a dynamic system colour
/// resolved for one appearance must never be reused for the other.
func resolvedColourRegression() {
    let colours = Hue.all + [.orange, .red, Color(nsColor: .labelColor), Color(nsColor: .controlBackgroundColor)]
    for name in [NSAppearance.Name.aqua, .darkAqua, .aqua] {
        NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
            for colour in colours {
                for _ in 0..<2 { expect(Contrast.RGB(colour) == Contrast.RGB(resolving: colour), "colour cache: \(colour) is right in \(name.rawValue)") }
                for dark in [false, true] {
                    expect(Contrast.accentTint(colour, dark: dark) == Contrast.computedAccentTint(colour, dark: dark), "colour cache: the tint of \(colour) is right in \(name.rawValue)")
                }
            }
        }
    }
}
