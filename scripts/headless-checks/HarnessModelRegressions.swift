import Foundation
import SwiftUI
import AppKit
import Combine

/// The Level line must stop at a recording gap instead of drawing readings that were never taken.
@MainActor func levelGapRegression() {
    let base = Date(timeIntervalSinceReferenceDate: 790_000_000)
    func point(_ minute: Double, _ percent: Double) -> TelemetryPoint {
        TelemetryPoint(time: base.addingTimeInterval(minute * 60), percent: percent, temperature: 30, batteryWatts: 0, systemWatts: nil,
                       health: 90, cycles: 10, plugged: true)
    }
    let value: (TelemetryPoint) -> Double? = { $0.percent }
    // 0–9 min, a 40-minute hole, then 50–59 min.
    let raw = (0..<10).map { point(Double($0), 60 + Double($0)) } + (50..<60).map { point(Double($0), 40 + Double($0)) }
    let window = raw[...]
    let gaps = TelemetryGraph.gapStartIndices(in: window)
    expect(gaps == [10], "level gap: the hole is one recording gap (\(gaps))")
    var flagged = raw
    for index in gaps { flagged[index].breakBefore = true }
    let segments = TelemetryGraph.plotSegments(kind: "levelGraph", points: flagged, value: value)
    expect(segments.count == 2 && segments[0].last?.time == raw[9].time && segments[1].first?.time == raw[10].time,
           "level gap: the line ends at the last sample before the gap and restarts after it (\(segments.map(\.count)))")
    expect(TelemetryGraph.breaksAtRecordingGaps("levelGraph") && !TelemetryGraph.breaksOnMissing("levelGraph"), "level gap: Level splits at gaps only")
    expect(TelemetryGraph.plotSegments(kind: "temperatureGraph", points: flagged, value: value).count == 1, "level gap: other auto-scaled charts are unchanged")
    let note = TelemetryGraph.chartNote(kind: "levelGraph", window: TelemetryGraphWindow(points: window, gapStarts: gaps), value: value)
    expect(note?.text == "Chart gaps: 1 gap with no recorded samples.", "level gap: the existing gap note is shown (\(note?.text ?? "nil"))")
    expect(TelemetryGraph.chartNote(kind: "levelGraph", window: TelemetryGraphWindow(points: raw[0..<10], gapStarts: []), value: value) == nil,
           "level gap: no gap, no note")

    // Thinned windows: whatever the stride keeps, no drawn segment spans a raw gap.
    var rng = SplitMix64(state: 0x1E_7E_16A9)
    let budget = TelemetryGraph.chartPointBudget
    for trial in 0..<400 {
        let count = budget + rng.int(1..<(budget * 8))
        var time = base
        var points: [TelemetryPoint] = []
        points.reserveCapacity(count)
        let gapEvery = [3, 40, 400, 100_000][rng.int(0..<4)]
        for i in 0..<count {
            time = time.addingTimeInterval(rng.int(0..<gapEvery) == 0 ? Double(rng.int(181..<20_000)) : 60)
            points.append(point(0, Double(i % 101)))
            points[i].time = time
        }
        let start = rng.int(0..<5)
        let slice = points[start...]
        let gapStarts = TelemetryGraph.gapStartIndices(in: slice)
        let stride = (slice.count + budget - 1) / budget
        let first = (slice.startIndex + stride - 1) / stride * stride
        let thinned = gapStarts.isEmpty ? Array(slice) : TelemetryGraph.strideWithGaps(window: slice, first: first, stride: stride, gapStarts: gapStarts)
        expect(thinned.count <= budget + 2 || gapStarts.isEmpty, "level gap \(trial): thinned to the budget (\(thinned.count))")
        expect(thinned.last?.time == slice.last?.time, "level gap \(trial): the newest sample is kept")
        expect(zip(thinned, thinned.dropFirst()).allSatisfy { $0.time <= $1.time }, "level gap \(trial): time order kept")
        let gapTimes = gapStarts.map { slice[$0].time }
        for segment in TelemetryGraph.plotSegments(kind: "levelGraph", points: thinned, value: value) {
            for (a, b) in zip(segment, segment.dropFirst()) {
                if gapTimes.contains(where: { $0 > a.time && $0 <= b.time }) {
                    expect(false, "level gap \(trial): a drawn line spans a recording gap between \(a.time) and \(b.time)")
                    break
                }
            }
        }
    }
}


/// Peak-preserving min/max downsampling: a narrow measured spike or trough must survive thinning,
/// output stays bounded and ordered, endpoints are exact, and every chart kind owns a distinct
/// non-colour stroke rhythm.
@MainActor func chartPeakSamplingRegression() {
    let base = Date(timeIntervalSinceReferenceDate: 790_000_000)
    func point(_ index: Int, _ percent: Double) -> TelemetryPoint {
        TelemetryPoint(time: base.addingTimeInterval(Double(index) * 60), percent: percent,
                       temperature: 30, batteryWatts: 0, systemWatts: nil,
                       health: 90, cycles: 10, plugged: true)
    }
    let count = 2_400
    var values = (0..<count).map { _ in 50.0 }
    values[317] = 97
    values[1_733] = 3
    let points = values.enumerated().map { point($0.offset, $0.element) }
    let window = points[...]
    let value: (TelemetryPoint) -> Double? = { $0.percent }
    let offsets = TelemetryGraph.peakPreservingOffsets(window: window, value: value)
    expect(offsets.contains(317), "peak sampling: the narrow high spike survives at its exact raw index")
    expect(offsets.contains(1_733), "peak sampling: the narrow low trough survives at its exact raw index")
    expect(offsets.contains(0) && offsets.contains(count - 1), "peak sampling: exact window endpoints survive")
    expect(offsets.count <= TelemetryGraph.chartPointBudget,
           "peak sampling: output stays within the chart budget (\(offsets.count) of \(TelemetryGraph.chartPointBudget))")
    let shiftedRaw = (0..<17).map { point($0 - 17, 50) } + points
    let shiftedWindow = shiftedRaw[17...]
    let shiftedOffsets = TelemetryGraph.peakPreservingOffsets(window: shiftedWindow, value: value)
    expect(shiftedOffsets.count <= TelemetryGraph.chartPointBudget,
           "peak sampling: a non-zero history base stays within budget (\(shiftedOffsets.count))")
    expect(shiftedOffsets.contains(317) && shiftedOffsets.contains(1_733), "peak sampling: shifted window keeps both extrema")
    let sampled = TelemetryGraph.peakPreservingPoints(window: window, value: value)
    expect(sampled.count == offsets.count, "peak sampling: point output has no duplicates")
    expect(zip(sampled, sampled.dropFirst()).allSatisfy { $0.time < $1.time }, "peak sampling: output remains strictly time ordered")
    expect(sampled.contains { $0.percent == 97 } && sampled.contains { $0.percent == 3 }, "peak sampling: point output keeps both extrema")
    expect(sampled.first?.time == points.first?.time && sampled.last?.time == points.last?.time, "peak sampling: first and last plotted times are exact")

    // The same property holds through the production instance method, including the newest endpoint.
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-peak-chart-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    let history = TelemetryHistory(file: temp.appendingPathComponent("telemetry.json"))
    history.points = points
    let model = BatteryModel(store: StateStore(url: temp.appendingPathComponent("state.json")), startPolling: false,
                             dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")))
    model.state.preferences.graphMinutes = count
    let graph = TelemetryGraph(model: model, history: history, kind: "levelGraph", endTime: points.last!.time)
    let plotted = graph.points(in: TelemetryGraphWindow(points: window, gapStarts: []))
    expect(plotted.contains { $0.percent == 97 } && plotted.contains { $0.percent == 3 }, "peak sampling: production level chart keeps spike and trough")
    expect(plotted.count <= TelemetryGraph.chartPointBudget, "peak sampling: production level chart stays bounded (\(plotted.count))")

    let dashes = ["levelGraph", "powerGraph", "temperatureGraph", "healthGraph", "cyclesGraph"].map(TelemetryGraph.lineDash)
    expect(Set(dashes).count == dashes.count, "chart distinction: every chart kind owns a distinct stroke rhythm")
    expect(dashes.contains { !$0.isEmpty }, "chart distinction: at least one series is distinguishable without colour")
    expect(TelemetryGraph.lineDash("levelGraph").isEmpty, "chart distinction: the primary level line remains calm and solid")
}

/// Decorative continuous animation is gated on `uiVisible`. The visibility transition itself
/// must publish once even when the window is being hidden; otherwise a TimelineView or symbol
/// effect can keep running with the last visible inputs because nothing invalidates that view.
@MainActor func visibilityInvalidationRegression() {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-harness-visibility-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    var reading = BatterySnapshot(); reading.available = true; reading.percent = 77
    let fixed = reading
    let model = BatteryModel(backend: RefusingHelper(), store: StateStore(url: temp.appendingPathComponent("state.json")), startPolling: false,
                             batteryReader: { fixed }, now: { Date(timeIntervalSinceReferenceDate: 790_000_000) },
                             dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")))
    let initial = model.visibilityRevision
    model.popoverShown = true
    expect(model.uiVisible && model.visibilityRevision == initial + 1,
           "visibility: appearing publishes once so animations may start (revision \(model.visibilityRevision), initial \(initial))")
    model.popoverShown = false
    expect(!model.uiVisible && model.visibilityRevision == initial + 2,
           "visibility: hiding publishes once so continuous animation pauses (revision \(model.visibilityRevision), initial \(initial))")
    model.popoverShown = false
    expect(model.visibilityRevision == initial + 2, "visibility: an unchanged state does not redraw hidden windows")
}

/// Helper missing: every surface must say the limit is not enforced and give one next step;
/// while the first connection is pending, and with a connected (even older) helper, it must not.
@MainActor func helperMissingRegression() {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-harness-helper-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    let helper = RefusingHelper()
    var reading = BatterySnapshot(); reading.available = true; reading.percent = 77
    reading.plugged = true; reading.sourceKnown = true; reading.charging = false; reading.chargingKnown = true
    let fixed = reading
    let model = BatteryModel(backend: helper, store: StateStore(url: temp.appendingPathComponent("state.json")), startPolling: false,
                             batteryReader: { fixed }, now: { Date(timeIntervalSinceReferenceDate: 790_000_000) },
                             dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")))
    _ = model.recordBatterySnapshot(fixed, at: Date(timeIntervalSinceReferenceDate: 790_000_000))
    model.state.preferences.target = 80
    let now = Date(timeIntervalSinceReferenceDate: 790_000_000)
    func menu() -> MenuBarReadoutText { MenuBarReadoutText(model: model, battery: model.battery, now: now) }

    // Launch: nothing has answered or failed yet.
    expect(model.limitEnforcement == .connecting, "helper: before the first reply the state is connecting")
    expect(!menu().description.contains(LimitEnforcementCopy.menuDescription) && !menu().toolTip.contains(LimitEnforcementCopy.action),
           "helper: no 'not enforced' warning while still connecting")

    // A failed request: not installed, not running or not answering.
    model.helperUnreachable = true
    expect(model.limitEnforcement == .notEnforced, "helper: a failed request means the limit is not enforced")
    let missing = menu()
    expect(missing.description.contains("· limit not enforced, charging helper not connected ·"), "helper: VoiceOver says the limit is not enforced (\(missing.description))")
    expect(missing.toolTip.contains("Your 80% charge limit is paused") && missing.toolTip.contains("Install Helper…"),
           "helper: the tooltip says so and names the one next step (\(missing.toolTip))")
    expect(LimitEnforcementCopy.title(limit: model.currentLimit) == "Your 80% charge limit is paused", "helper: the banner title names the limit")
    expect(LimitEnforcementCopy.detail.contains("macOS will charge normally") && LimitEnforcementCopy.detail.contains("until it is connected"),
           "helper: the detail states the safe macOS fallback without alarm")
    expect(LimitEnforcementCopy.compactSummary.contains("Battery monitoring and insights still work") && LimitEnforcementCopy.compactSummary.contains("charge controls need the helper"),
           "helper: the compact copy says what still works and what is paused")
    expect(LimitEnforcementCopy.worksTitle == "Still available" && LimitEnforcementCopy.pausedTitle == "Needs the helper",
           "helper: the dashboard separates available monitoring from paused controls")
    expect(NSColor(model.stateHue).usingColorSpace(.sRGB) == NSColor(Hue.settings).usingColorSpace(.sRGB),
           "helper: the state colour is neutral, not the calm 'holding' teal")

    // Connected again (an older helper still applies the limit; only newer features need an update).
    model.ready = true; model.helperUnreachable = false; model.helperCurrent = false
    expect(model.limitEnforcement == .enforced, "helper: a connected older helper still enforces the limit")
    expect(!menu().description.contains(LimitEnforcementCopy.menuDescription) && !menu().toolTip.contains(LimitEnforcementCopy.action),
           "helper: no 'not enforced' warning once connected")
    expect(helper.calls.isEmpty, "helper: the checks never reach the helper (calls: \(helper.calls))")
}


/// Hardware-state truthfulness: affirmative unsupported firmware and affirmative no-battery
/// hardware are permanent availability states, not retryable empty readings. Unknown capabilities
/// stay permissive for older helpers, battery-changing actions are blocked with the correct
/// feature-specific reason, and copy never claims ChargeGarden is enforcing a limit it cannot enforce.
@MainActor func hardwareStateRegression() async {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-harness-hardware-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    let now = Date(timeIntervalSinceReferenceDate: 790_000_000)
    var reading = BatterySnapshot(); reading.available = true; reading.percent = 77
    reading.plugged = true; reading.sourceKnown = true; reading.physicalAdapter = true
    reading.charging = false; reading.chargingKnown = true
    let fixed = reading
    let helper = RefusingHelper()
    let model = BatteryModel(backend: helper, store: StateStore(url: temp.appendingPathComponent("state.json")), startPolling: false,
                             batteryReader: { fixed }, now: { now },
                             dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")))
    _ = model.recordBatterySnapshot(fixed, at: now, background: false)
    model.state.preferences.target = 80
    model.ready = true; model.gardenReady = true; model.helperUnreachable = false

    // Unknown compatibility is an older-helper transport gap, not affirmative unsupported hardware.
    model.capabilities = Capabilities()
    expect(!model.chargeControlUnsupported && model.limitEnforcement == .enforced,
           "hardware states: unknown compatibility stays permissive for older helpers")
    expect(ChargeActionAvailability.topUpBlocker(ready: true, gardenReady: true, busy: false, calibrating: false, calibrationStopped: false,
                                                 physicalAdapter: true, chargingControl: true) == .none,
           "hardware states: Top Up remains available when charging control is supported")

    // A reachable helper whose compatibility response affirmatively says charge control is unsupported.
    model.capabilities.chargingControl = false
    model.capabilities.chargeControlMode = "unsupported"
    expect(model.chargeControlUnsupported && model.limitEnforcement == .unsupported,
           "hardware states: affirmative unsupported firmware is distinct from a missing helper")
    expect(ChargeActionAvailability.topUpBlocker(ready: true, gardenReady: true, busy: false, calibrating: false, calibrationStopped: false,
                                                 physicalAdapter: true, chargingControl: false) == .firmware,
           "hardware states: unsupported charge-control firmware blocks Top Up")
    expect(ChargeActionAvailability.message(.firmware, for: .topUp) == AppText.ActionCopy.firmwareNoChargeControl,
           "hardware states: Top Up names missing charge control, not adapter control")
    expect(ChargeActionAvailability.message(.firmware, for: .discharge) == AppText.ActionCopy.firmwareNoAdapterControl,
           "hardware states: Discharge keeps the adapter-control reason")
    var policyInput = ChargePolicy.Inputs(percent: 77, charging: false, physicalAdapter: true, externalPower: true,
                                          batteryWatts: 0, limit: 80, sailingDelta: 5)
    policyInput.helperAvailable = true
    policyInput.chargeControlSupported = false
    expect(ChargePolicy.explanation(policyInput).contains("does not expose charge control")
           && ChargePolicy.explanation(policyInput).contains("Battery monitoring still works"),
           "hardware states: unsupported-firmware status says what is wrong and what still works")
    expect(!ChargePolicy.sailingActive(policyInput),
           "hardware states: unsupported firmware never pretends sailing is active")
    let unsupportedMenu = MenuBarReadoutText(model: model, battery: model.battery, now: now)
    expect(unsupportedMenu.description.contains(LimitEnforcementCopy.unsupportedMenuDescription)
           && unsupportedMenu.toolTip.contains(LimitEnforcementCopy.unsupportedDetail),
           "hardware states: menu VoiceOver/tooltip use unsupported-firmware copy")

    // A desktop Mac affirmatively has no smart-battery service. This differs from a laptop's
    // failed read: no retry is offered and no battery-changing action may proceed.
    var missing = BatterySnapshot(); missing.hardwareMissing = true
    _ = model.recordBatterySnapshot(missing, at: now, background: false)
    expect(model.batteryHardwareMissing && model.powerSourceReadout.state == .noBattery,
           "hardware states: no smart-battery service is an explicit no-battery state")
    expect(model.powerSourceReadout.isNeutral && model.powerSourceReadout.title == CopyText.tr("No battery found"),
           "hardware states: no-battery is neutral evidence, not a guessed power state")
    expect(!model.readoutNeedsRetry(now: now), "hardware states: no retry button is offered for absent hardware")
    expect(model.readoutLine(now: now).contains("No battery found on this Mac"),
           "hardware states: the freshness line explains absent hardware instead of a stale failure")
    expect(!model.canChangeChargeModes && !model.canSetChargeLimit,
           "hardware states: no-battery hardware disables charge-limit controls")
    expect(ChargeActionAvailability.topUpBlocker(ready: true, gardenReady: true, busy: false, calibrating: false, calibrationStopped: false,
                                                 physicalAdapter: true, chargingControl: true, batteryMissing: true) == .noBattery,
           "hardware states: no-battery blocks Top Up")
    expect(ChargeActionAvailability.dischargeBlocker(ready: true, gardenReady: true, busy: false, calibrating: false, calibrationStopped: false,
                                                     adapterControl: true, physicalAdapter: true, targetBelowLevel: true, batteryMissing: true) == .noBattery,
           "hardware states: no-battery blocks Discharge")
    expect(ChargeActionAvailability.stopBlocker(ready: true, gardenReady: true, busy: false, calibrating: false, calibrationStopped: false,
                                                directControl: true, batteryMissing: true) == .noBattery,
           "hardware states: no-battery blocks Stop Charging")
    expect(ChargeActionAvailability.message(.noBattery, for: .topUp) == AppText.ActionCopy.noBatteryFound,
           "hardware states: no-battery blocker copy is shared")
    policyInput.chargeControlSupported = true
    policyInput.batteryMissing = true
    expect(ChargePolicy.shortcutState(policyInput) == "Exit" && ChargePolicy.explanation(policyInput).contains("has no battery"),
           "hardware states: Shortcuts and status do not invent a charging state without a battery")
    do {
        try await model.perform(AutomationRequest(action: .topUp))
        expect(false, "hardware states: performing Top Up without a battery must throw")
    } catch AutomationError.unsupported(let text) {
        expect(text == AppText.ActionCopy.noBatteryFound, "hardware states: the central no-battery preflight uses shared copy")
    } catch {
        expect(false, "hardware states: Top Up without a battery threw the wrong error: \(error)")
    }
    model.setHelperConnectionMessage(.helperError(.temperatureReadFailed))
    CopyText.setPreference("english")
    let englishHelperError = model.displayMessage
    CopyText.setPreference("portuguese")
    let portugueseHelperError = model.displayMessage
    CopyText.setPreference("english")
    expect(englishHelperError.contains("could not read the battery temperature")
           && portugueseHelperError.contains("não conseguiu ler a temperatura da bateria")
           && portugueseHelperError != englishHelperError,
           "hardware states: typed helper-error footer copy follows the active copy language")
    expect(helper.calls.isEmpty, "hardware states: the checks never reach the helper (calls: \(helper.calls))")
}

/// The chart series memo must never serve stale data: appending a sample invalidates the entry,
/// compaction (which drops points) invalidates it, and the explicit clear hook forces re-derivation.
@MainActor func chartSeriesCacheRegression() {
    let base = Date(timeIntervalSinceReferenceDate: 700_000_000)
    let historyURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cache-regression-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: historyURL) }
    let history = TelemetryHistory(file: historyURL)
    let statsURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cache-regression-daily-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: statsURL) }
    let model = BatteryModel(store: StateStore(url: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cache-regression-state-\(UUID().uuidString).json")), startPolling: false, dailyStats: DailyStatsStore(url: statsURL))
    model.state.preferences.graphMinutes = 1440
    var points: [TelemetryPoint] = []
    for minute in 0..<600 {
        points.append(TelemetryPoint(time: base.addingTimeInterval(Double(minute) * 60), percent: 60 + Double(minute % 20), temperature: 30, batteryWatts: -8, systemWatts: nil, health: minute % 2 == 0 ? 90 : nil, cycles: minute % 2 == 0 ? 100 : nil, plugged: false))
    }
    history.points = points
    let graph = TelemetryGraph(model: model, history: history, kind: "healthGraph", endTime: base.addingTimeInterval(600 * 60))
    TelemetryGraph.clearDerivedCache()
    let domain = graph.selectedDomain
    func key() -> TelemetryGraph.DerivedKey {
        TelemetryGraph.DerivedKey(historyID: ObjectIdentifier(history), revision: history.contentRevision,
                                  kind: graph.kind, lower: domain.lowerBound.timeIntervalSinceReferenceDate,
                                  upper: domain.upperBound.timeIntervalSinceReferenceDate,
                                  copyLanguage: model.state.preferences.copyLanguage,
                                  temperatureFahrenheit: model.state.preferences.temperatureFahrenheit)
    }
    func derive(_ k: TelemetryGraph.DerivedKey) -> TelemetryGraph.DerivedSeries {
        TelemetryGraph.cachedDerived(key: k) {
            let w = graph.selectedWindow
            return TelemetryGraph.DerivedSeries(window: w, points: graph.points(in: w), note: TelemetryGraph.chartNote(kind: graph.kind, window: w, value: graph.value))
        }
    }
    // TelemetryPoint is not Equatable; compare the shape that matters for a cached series.
    func shape(_ s: TelemetryGraph.DerivedSeries) -> (Int, TimeInterval, Double) {
        (s.points.count, s.points.first?.time.timeIntervalSinceReferenceDate ?? -1, s.points.last?.percent ?? -1)
    }
    let first = derive(key())
    let second = derive(key())
    expect(shape(first) == shape(second), "cache hit returns the identical series")
    expect(TelemetryGraph.derivedCache.count == 1, "one memo entry per key")

    history.points.append(TelemetryPoint(time: base.addingTimeInterval(600 * 60), percent: 80, temperature: 30, batteryWatts: -8, systemWatts: nil, health: 90, cycles: 100, plugged: false))
    let grown = derive(key())
    expect(grown.points.count != first.points.count || grown.window.points.last?.time != first.window.points.last?.time,
           "appending a sample invalidates the memo")

    // Compaction drops points, so a post-compaction key can never hit a pre-compaction entry.
    let preRewriteKey = key()
    var rewritten = history.points
    rewritten[rewritten.count - 1].health = 91
    history.points = rewritten
    expect(key() != preRewriteKey, "a same-count same-timestamp history rewrite invalidates the memo")

    history.compact(before: base.addingTimeInterval(600 * 60 - 3600), spacing: 120)
    let compacted = derive(key())
    expect(compacted.window.points.count < grown.window.points.count, "compaction re-derives on the smaller array")
    expect(TelemetryGraph.derivedCache.count <= 16, "memo stays bounded (\(TelemetryGraph.derivedCache.count) entries)")

    let bucketed = TelemetryGraph.productionEndTime(Date(timeIntervalSinceReferenceDate: 129.9), updateInterval: 10)
    expect(bucketed == Date(timeIntervalSinceReferenceDate: 120), "production chart ends use update-interval buckets")
    expect(TelemetryGraph.productionEndTime(Date(timeIntervalSinceReferenceDate: 129.9), updateInterval: 2) == Date(timeIntervalSinceReferenceDate: 128),
           "a faster update interval keeps a finer chart-end bucket")

    // Cached chart notes are user-visible localized copy. Switching the app language must not hit
    // the old note entry merely because history, metric and window are unchanged.
    let noteHistoryURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cache-language-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: noteHistoryURL) }
    let noteHistory = TelemetryHistory(file: noteHistoryURL)
    noteHistory.points = [
        TelemetryPoint(time: base, percent: 70, temperature: 30, batteryWatts: -8, systemWatts: nil, health: 90, cycles: 100, plugged: false),
        TelemetryPoint(time: base.addingTimeInterval(60), percent: 70, temperature: 30, batteryWatts: -8, systemWatts: nil, health: nil, cycles: nil, plugged: false),
        TelemetryPoint(time: base.addingTimeInterval(120), percent: 70, temperature: 30, batteryWatts: -8, systemWatts: nil, health: 90, cycles: 100, plugged: false),
    ]
    model.customize { $0.copyLanguage = "english"; $0.graphMinutes = 60 }
    TelemetryGraph.clearDerivedCache()
    let noteEnd = base.addingTimeInterval(180)
    _ = TelemetryGraph(model: model, history: noteHistory, kind: "healthGraph", endTime: noteEnd).body
    let englishCacheCount = TelemetryGraph.derivedCache.count
    let englishNote = TelemetryGraph.derivedCache.values.compactMap(\.note?.text).first
    expect(englishCacheCount == 1 && englishNote?.hasPrefix("Chart gaps:") == true,
           "cache language: English note is memoized before the switch (\(englishNote ?? "nil"))")
    model.customize { $0.copyLanguage = "portuguese" }
    _ = TelemetryGraph(model: model, history: noteHistory, kind: "healthGraph", endTime: noteEnd).body
    let portugueseNote = TelemetryGraph.derivedCache.values.compactMap(\.note?.text).first { $0 != englishNote }
    expect(TelemetryGraph.derivedCache.count == englishCacheCount + 1,
           "cache language: switching copy language derives a new entry instead of hitting the old one")
    expect(portugueseNote?.hasPrefix("Lacunas no gráfico:") == true,
           "cache language: the new entry contains Portuguese copy (\(portugueseNote ?? "nil"))")
    model.customize { $0.copyLanguage = "system"; $0.graphMinutes = 1440 }

    // Temperature conversion is an input to the metric's value closure. Even though cached points
    // are raw telemetry, the memo key names the unit so a future derived value cannot reuse a
    // Celsius-shaped series after the visible unit changes.
    model.customize { $0.temperatureFahrenheit = false }
    TelemetryGraph.clearDerivedCache()
    _ = TelemetryGraph(model: model, history: history, kind: "temperatureGraph", endTime: noteEnd).body
    let celsiusCacheCount = TelemetryGraph.derivedCache.count
    model.customize { $0.temperatureFahrenheit = true }
    _ = TelemetryGraph(model: model, history: history, kind: "temperatureGraph", endTime: noteEnd).body
    expect(TelemetryGraph.derivedCache.count == celsiusCacheCount + 1,
           "cache units: switching temperature units derives a new entry instead of hitting the old one")
    model.customize { $0.temperatureFahrenheit = false }

    TelemetryGraph.clearDerivedCache()
    expect(TelemetryGraph.derivedCache.isEmpty, "the clear hook empties the memo")
    let fresh = derive(key())
    expect(shape(fresh) == shape(compacted), "re-derivation after clearing reproduces the series")
}

/// Chart cards are precise equatable leaves in production. A live battery read must not rebuild
/// Health/Cycles/Temperature cards whose inputs did not change, while any input the card actually
/// displays (window, language, sailing band or estimate copy) still invalidates it.
@MainActor func telemetryGraphEqualityRegression() {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-graph-equality-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    var fixed = BatterySnapshot()
    fixed.available = true; fixed.percent = 74; fixed.plugged = true; fixed.sourceKnown = true
    let initialFixed = fixed
    let model = BatteryModel(backend: RefusingHelper(), store: StateStore(url: temp.appendingPathComponent("state.json")), startPolling: false,
                             batteryReader: { initialFixed }, now: { Date(timeIntervalSinceReferenceDate: 790_000_000) },
                             dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")))
    let history = TelemetryHistory(file: temp.appendingPathComponent("telemetry.json"))
    let end = Date(timeIntervalSinceReferenceDate: 790_000_000)
    func graph(_ kind: String, endTime: Date = end) -> TelemetryGraph {
        TelemetryGraph(model: model, history: history, kind: kind, endTime: endTime)
    }
    let healthBefore = graph("healthGraph")
    let cyclesBefore = graph("cyclesGraph")
    let levelBefore = graph("levelGraph")
    expect(healthBefore == graph("healthGraph"), "graph equality: identical health inputs compare equal")

    // A battery-only republish changes neither Health nor Cycles: those cards display only history,
    // their selected window and copy language. This is the redraw-pruning contract.
    fixed.percent = 75; fixed.watts = -12.5
    model.recordBatterySnapshot(fixed, at: end)
    expect(healthBefore == graph("healthGraph"), "graph equality: battery-only republish does not invalidate Health")
    expect(cyclesBefore == graph("cyclesGraph"), "graph equality: battery-only republish does not invalidate Cycles")

    expect(healthBefore != graph("healthGraph", endTime: end.addingTimeInterval(60)),
           "graph equality: a changed end time invalidates the chart")
    expect(healthBefore == graph("healthGraph"), "graph equality: unchanged inputs compare equal again")
    model.customize { $0.graphMinutes += 60 }
    expect(healthBefore != graph("healthGraph"), "graph equality: a changed selected window invalidates the chart")
    model.customize { $0.graphMinutes -= 60 }

    let temperatureBefore = graph("temperatureGraph")
    model.customize { $0.temperatureFahrenheit = true }
    expect(temperatureBefore != graph("temperatureGraph"),
           "graph equality: switching temperature units invalidates the Temperature card")
    model.customize { $0.temperatureFahrenheit = false }

    model.config = ["limit": 80, "lowerLimitDelta": 5]
    expect(levelBefore != graph("levelGraph"), "graph equality: the visible sailing band invalidates only the Level card")
    expect(healthBefore == graph("healthGraph"), "graph equality: helper sailing state does not invalidate Health")

    if let text = try? String(contentsOfFile: "NativeApp/WidgetsCore.swift", encoding: .utf8) {
        expect(text.contains("TelemetryGraph(model: model, history: model.telemetry, kind: id") && text.contains(")).equatable()"),
               "graph equality: production dashboard/popover chart construction uses equatable pruning")
    } else {
        expect(false, "graph equality: production widget source is readable")
    }
}


/// Visible history mutations are coalesced before they invalidate charts, but no mutation is
/// lost: the revision still increments immediately, the next due sample publishes every skipped
/// change, and becoming visible flushes a trailing skipped/hidden change.
@MainActor func telemetryPublicationCoalescingRegression() {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-telemetry-publish-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    let history = TelemetryHistory(file: temp.appendingPathComponent("telemetry.json"))
    var clock = Date(timeIntervalSinceReferenceDate: 790_000_000)
    history.publicationClock = { clock }
    history.visiblePublishInterval = 15
    var publications = 0
    let cancellable = history.objectWillChange.sink { _ in publications += 1 }
    func point(_ offset: TimeInterval) -> TelemetryPoint {
        TelemetryPoint(time: clock.addingTimeInterval(offset), percent: 70, temperature: 30, batteryWatts: -8, systemWatts: nil,
                       health: 90, cycles: 10, plugged: false)
    }
    func mutate(_ advance: TimeInterval) {
        clock = clock.addingTimeInterval(advance)
        history.points.append(point(0))
    }
    mutate(0)
    expect(publications == 1, "telemetry publication: first visible mutation publishes immediately")
    mutate(4); mutate(4); mutate(4)
    expect(publications == 1, "telemetry publication: visible mutations inside the interval are coalesced")
    expect(history.contentRevision == 4, "telemetry publication: skipped redraws still advance the data revision")
    mutate(4)
    expect(publications == 2, "telemetry publication: the first due sample publishes skipped history")
    history.publishesChanges = false
    mutate(5)
    expect(publications == 2, "telemetry publication: hidden mutations do not redraw charts")
    history.publishesChanges = true
    expect(publications == 3, "telemetry publication: becoming visible flushes hidden history once")
    _ = cancellable

    expect(TelemetryHistory.visiblePublishInterval(pollInterval: 2) == 12,
           "telemetry publication: fast polling is bounded to a 12 s chart cadence")
    expect(TelemetryHistory.visiblePublishInterval(pollInterval: 5) == 15,
           "telemetry publication: default polling publishes charts about every third sample")
    expect(TelemetryHistory.visiblePublishInterval(pollInterval: 20) == 30,
           "telemetry publication: slow polling is capped at a 30 s chart cadence")

    if let text = try? String(contentsOfFile: "NativeApp/ModelRefresh.swift", encoding: .utf8) {
        expect(text.contains("TelemetryHistory.visiblePublishInterval(pollInterval: pollInterval)"),
               "telemetry publication: production refresh applies the bounded visible cadence")
    } else {
        expect(false, "telemetry publication: production refresh source is readable")
    }
}

/// Slow hardware dashboard cards are precise equatable leaves. Watts-only live movement must not
/// rebuild them; any value they actually render (temperature, capacity, cycles, plug state,
/// language/visibility) still invalidates the exact card.
@MainActor func hardwareWidgetEqualityRegression() {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-hardware-equality-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    var fixed = BatterySnapshot()
    fixed.available = true; fixed.percent = 74; fixed.hardwarePercent = 73.8; fixed.watts = 8.5
    fixed.plugged = true; fixed.sourceKnown = true; fixed.physicalAdapter = true
    fixed.temperature = 30; fixed.design = 5_000; fixed.rawMaximumCapacity = 4_500; fixed.capacity = 4_600
    fixed.cycles = 120; fixed.cycleCountAvailable = true; fixed.condition = "Normal"
    fixed.adapterWatts = 52; fixed.adapterVoltage = 20; fixed.adapterCurrent = 2.6; fixed.adapterMaxWatts = 67
    let initialFixed = fixed
    let model = BatteryModel(backend: RefusingHelper(), store: StateStore(url: temp.appendingPathComponent("state.json")), startPolling: false,
                             batteryReader: { initialFixed }, now: { Date(timeIntervalSinceReferenceDate: 790_000_000) },
                             dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")))
    let at = Date(timeIntervalSinceReferenceDate: 790_000_000)
    model.recordBatterySnapshot(fixed, at: at, background: false)

    let specsBefore = SpecificationsWidget(model: model, type: "specs")
    let healthBefore = SpecificationsWidget(model: model, type: "health")
    let adapterBefore = SpecificationsWidget(model: model, type: "adapter")
    let gaugeBefore = BatteryHealthGauge(model: model)
    fixed.watts = 7.9
    model.recordBatterySnapshot(fixed, at: at, background: false)
    expect(specsBefore == SpecificationsWidget(model: model, type: "specs"), "hardware equality: watts-only movement does not invalidate specifications")
    expect(healthBefore == SpecificationsWidget(model: model, type: "health"), "hardware equality: watts-only movement does not invalidate health rows")
    expect(adapterBefore == SpecificationsWidget(model: model, type: "adapter"), "hardware equality: watts-only movement does not invalidate adapter rows")
    expect(gaugeBefore == BatteryHealthGauge(model: model), "hardware equality: watts-only movement does not invalidate the health gauge")

    fixed.temperature = 31
    model.recordBatterySnapshot(fixed, at: at, background: false)
    expect(specsBefore != SpecificationsWidget(model: model, type: "specs"), "hardware equality: a rendered temperature change invalidates specifications")

    fixed.rawMaximumCapacity = 4_400
    model.recordBatterySnapshot(fixed, at: at, background: false)
    expect(healthBefore != SpecificationsWidget(model: model, type: "health"), "hardware equality: a rendered capacity change invalidates health rows")
    expect(gaugeBefore != BatteryHealthGauge(model: model), "hardware equality: a rendered capacity change invalidates the gauge")

    fixed.plugged = false
    model.recordBatterySnapshot(fixed, at: at, background: false)
    expect(adapterBefore != SpecificationsWidget(model: model, type: "adapter"), "hardware equality: unplugging invalidates the adapter card")

    if let text = try? String(contentsOfFile: "NativeApp/WidgetsCore.swift", encoding: .utf8) {
        for fragment in ["type: \"specs\").equatable()", "type: \"health\").equatable()", "type: \"adapter\").equatable()", "BatteryHealthGauge(model: model).equatable()"] {
            expect(text.contains(fragment), "hardware equality: production construction missing \(fragment)")
        }
    } else {
        expect(false, "hardware equality: production widget source is readable")
    }
}

/// Power Mode, Energy and Sleep Control are precise equatable dashboard leaves. Battery watts do
/// not redraw them, but the exact helper/preference/measured state each renders still does.
@MainActor func controlWidgetEqualityRegression() {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-control-equality-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    var fixed = BatterySnapshot()
    fixed.available = true; fixed.percent = 74; fixed.watts = 8.5; fixed.plugged = true; fixed.sourceKnown = true
    let initialFixed = fixed
    let model = BatteryModel(backend: RefusingHelper(), store: StateStore(url: temp.appendingPathComponent("state.json")), startPolling: false,
                             batteryReader: { initialFixed }, now: { Date(timeIntervalSinceReferenceDate: 790_000_000) },
                             dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")))
    let at = Date(timeIntervalSinceReferenceDate: 790_000_000)
    model.recordBatterySnapshot(fixed, at: at, background: false)
    expect(!model.lowPowerSupported && !model.lowPowerSupportKnown, "power capability truthfulness: missing helper evidence is unknown, not support")
    let powerBefore = PowerModeWidget(model: model)
    let energyBefore = EnergyWidget(model: model)
    let sleepBefore = ManualSleepWidget(model: model)

    fixed.watts = -9.25
    model.recordBatterySnapshot(fixed, at: at, background: false)
    expect(powerBefore == PowerModeWidget(model: model), "control equality: watts-only movement does not invalidate Power Mode")
    expect(energyBefore == EnergyWidget(model: model), "control equality: watts-only movement does not invalidate Energy")
    expect(sleepBefore == ManualSleepWidget(model: model), "control equality: watts-only movement does not invalidate Sleep Control")

    model.powerModes["lowSupported"] = true
    expect(powerBefore != PowerModeWidget(model: model), "control equality: affirmative low-power support invalidates Power Mode")
    model.powerModes["battery"] = "low"
    expect(powerBefore != PowerModeWidget(model: model), "control equality: a rendered power-mode change invalidates Power Mode")
    model.energyApps = [EnergyApp(pid: 123, name: "Example", impact: 42, regular: true)]
    expect(energyBefore != EnergyWidget(model: model), "control equality: a measured app row invalidates Energy")
    model.careValues["manualSleep"] = true
    expect(sleepBefore != ManualSleepWidget(model: model), "control equality: starting sleep prevention invalidates Sleep Control")

    if let text = try? String(contentsOfFile: "NativeApp/WidgetsCore.swift", encoding: .utf8) {
        for fragment in ["PowerModeWidget(model: model).equatable()", "EnergyWidget(model: model).equatable()", "ManualSleepWidget(model: model).equatable()"] {
            expect(text.contains(fragment), "control equality: production construction missing \(fragment)")
        }
    } else {
        expect(false, "control equality: production widget source is readable")
    }
}

/// Active-mode chips depend on mode boundaries rather than every power reading. A watts-only move
/// leaves the strip equal; a real mode owner appearing invalidates it.
@MainActor func activeModesEqualityRegression() {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-active-modes-equality-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    var fixed = BatterySnapshot()
    fixed.available = true; fixed.percent = 74; fixed.watts = 8.5; fixed.plugged = true; fixed.sourceKnown = true
    let initialFixed = fixed
    let model = BatteryModel(backend: RefusingHelper(), store: StateStore(url: temp.appendingPathComponent("state.json")), startPolling: false,
                             batteryReader: { initialFixed }, now: { Date(timeIntervalSinceReferenceDate: 790_000_000) },
                             dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")))
    let at = Date(timeIntervalSinceReferenceDate: 790_000_000)
    model.recordBatterySnapshot(fixed, at: at, background: false)
    let before = ActiveModesStrip(model: model)
    fixed.watts = -9.25
    model.recordBatterySnapshot(fixed, at: at, background: false)
    expect(before == ActiveModesStrip(model: model), "active modes equality: watts-only movement does not invalidate the strip")
    var care = GardenStatus()
    care.heatHeld = true
    model.care = care
    expect(before != ActiveModesStrip(model: model), "active modes equality: heat protection invalidates the strip")
    if let popover = try? String(contentsOfFile: "NativeApp/Popover.swift", encoding: .utf8), let charge = try? String(contentsOfFile: "NativeApp/WidgetCharge.swift", encoding: .utf8) {
        expect(popover.contains("ActiveModesStrip(model: model).equatable()"), "active modes equality: popover construction is not equatable")
        expect(charge.contains("ActiveModesStrip(model: model).equatable()"), "active modes equality: charge widget construction is not equatable")
    } else {
        expect(false, "active modes equality: production construction sources are readable")
    }
}

/// Popover header actions are small circular controls at the default size, but they must not stay
/// fixed there when accessibility text is enlarged. The hit target and visible circle use the same
/// manual scale as the glyphs and settings switches; default layout is bit-for-bit unchanged.
func popoverControlScalingRegression() {
    expect(abs(PopoverLayout.scaledControlRowHeight(for: .large) - 28) < 0.001,
           "popover control scaling: default side remains exactly 28 pt")
    expect(abs(PopoverLayout.scaledControlRowHeight(for: .accessibility5) - 46.2) < 0.001,
           "popover control scaling: accessibility-5 side grows exactly with the 1.65 type scale")
    expect(PopoverLayout.scaledControlRowHeight(for: .xSmall) < PopoverLayout.scaledControlRowHeight(for: .large),
           "popover control scaling: smaller type sizes use the same proportional contract")
    guard let text = try? String(contentsOfFile: "NativeApp/Popover.swift", encoding: .utf8) else {
        expect(false, "popover control scaling: Popover.swift is readable")
        return
    }
    expect(text.contains("@Environment(\\.dynamicTypeSize) private var dynamicTypeSize") && text.contains("let controlSide = PopoverLayout.scaledControlRowHeight(for: dynamicTypeSize)"),
           "popover control scaling: header reads the environment and derives one scaled side")
    expect(!text.contains(".frame(width: PopoverLayout.controlRowHeight, height: PopoverLayout.controlRowHeight)"),
           "popover control scaling: circular header buttons no longer use the fixed 28 pt frame")
    expect(text.contains(".frame(width: controlSide, height: controlSide)"), "popover control scaling: circular header buttons use the scaled frame")
}

/// The popover's only tap-only interaction is its edit handle. It must also be in the keyboard
/// focus chain, visibly show focus, and activate with Space or Return while retaining the VoiceOver action.
func popoverKeyboardEditingRegression() {
    guard let text = try? String(contentsOfFile: "NativeApp/Popover.swift", encoding: .utf8) else {
        expect(false, "popover keyboard: Popover.swift is readable")
        return
    }
    expect(text.contains("@FocusState private var editHandleFocused"), "popover keyboard: edit handle focus state exists")
    expect(text.contains(".focusable()") && text.contains(".focused($editHandleFocused)"), "popover keyboard: edit handle is in the keyboard focus chain")
    expect(text.contains(".onKeyPress(keys: [.space, .return])"), "popover keyboard: Space and Return activate edit mode")
    expect(text.contains("strokeBorder(editHandleFocused ? model.accentColor : Color.clear"), "popover keyboard: edit handle has a visible focus ring")
    expect(text.contains(".accessibilityAction { Motion.run(reduce) { model.popoverEditing = true } }"), "popover keyboard: VoiceOver activation remains available")
    let tapOnly = text.components(separatedBy: .newlines).filter { $0.contains("onTapGesture") || $0.contains("onLongPressGesture") }
    expect(tapOnly.count == 1 && tapOnly[0].contains("onLongPressGesture"), "popover keyboard: the edit handle remains the only tap-only popover interaction")
}


/// Warm popover reopens reuse both the hosted SwiftUI controller and the completed NSPopover object
/// for a bounded period. This is a lifecycle contract, not an always-resident popover: after the
/// retention window the controller and window are detached so closed menu-bar mode can release their
/// backing stores. The renderer keeps the cold-open/warm-host cost split used to size the fix.
func popoverWarmReuseRegression() {
    expect(PopoverWarmthPolicy.retentionSeconds == 30, "popover warm reuse: retention is exactly the bounded 30-second policy")
    expect(PopoverWarmthPolicy.retentionSeconds >= 12 && PopoverWarmthPolicy.retentionSeconds <= 120,
           "popover warm reuse: retention remains a short warm-cache window, not permanent residency")
    guard let lifecycle = try? String(contentsOfFile: "NativeApp/StatusBarPopover.swift", encoding: .utf8),
          let controller = try? String(contentsOfFile: "NativeApp/StatusBarController.swift", encoding: .utf8),
          let renderer = try? String(contentsOfFile: "scripts/offscreen-render/Render.swift", encoding: .utf8) else {
        expect(false, "popover warm reuse: lifecycle, controller and renderer sources are readable")
        return
    }
    expect(controller.contains("var standbyPopover: NSPopover?"), "popover warm reuse: controller owns bounded standby popover storage")
    expect(lifecycle.contains("if let standbyPopover {") && lifecycle.contains("self.standbyPopover = nil"),
           "popover warm reuse: opening consumes the standby popover instead of allocating another one")
    expect(lifecycle.contains("standbyPopover = closed"), "popover warm reuse: only a cleanly completed close becomes standby")
    expect(lifecycle.contains("if popover.contentViewController !== content"), "popover warm reuse: an attached warm controller is not detached and reattached")
    expect(lifecycle.contains("self.standbyPopover?.contentViewController = nil") && lifecycle.contains("self.popoverContent = nil"),
           "popover warm reuse: expiry detaches both the popover window and hosted content")
    expect(lifecycle.contains("PopoverWarmthPolicy.retentionSeconds"), "popover warm reuse: expiry uses the explicit bounded policy")
    expect(!lifecycle.contains("        let popover = NSPopover()\n"), "popover warm reuse: popover allocation is no longer unconditional on every open")
    expect(renderer.contains("CG_PERF_FOCUS") && renderer.contains("popovercold") && renderer.contains("popover warm host/cold window"),
           "popover warm reuse: renderer keeps the focused cold-open/warm-host measurement")
}

/// Reorder grips are pointer affordances, not independent VoiceOver destinations. Keyboard and
/// VoiceOver users already get explicit Move Up/Move Down/Remove buttons in the same row, so the
/// grip must not add a dead traversal stop for every dashboard or popover widget.
func reorderVoiceOverRegression() {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let source = (try? String(contentsOf: root.appendingPathComponent("NativeApp/WidgetsCore.swift"), encoding: .utf8)) ?? ""
    expect(!source.contains(".accessibilityLabel(AppText.WidgetsCore.dragToReorder)"), "reorder accessibility: pointer-only drag grip is not a VoiceOver stop")
    expect(source.contains(".accessibilityHidden(true)"), "reorder accessibility: drag grip is hidden from assistive technology")
    expect(source.contains("accessibilityLabel(AppText.WidgetsCore.moveUp(title))") && source.contains("accessibilityLabel(AppText.WidgetsCore.moveDown(title))") && source.contains("accessibilityLabel(AppText.WidgetsCore.remove(title))"),
           "reorder accessibility: explicit move up/down/remove actions remain labelled")
}

/// The active power-flow diagram contains a real button on the Mac node. Combining the whole
/// geometry canvas into one accessibility element flattened that button away; the node labels and
/// visible caption already provide the passive values, so the interactive control must remain a
/// separate accessible action with the current Mac watts as its value.
func powerFlowVoiceOverRegression() {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let source = ((try? String(contentsOf: root.appendingPathComponent("NativeApp/PowerFlow.swift"), encoding: .utf8)) ?? "")
        + ((try? String(contentsOf: root.appendingPathComponent("NativeApp/PowerFlowNodes.swift"), encoding: .utf8)) ?? "")
    expect(!source.contains("}.accessibilityElement(children: .combine).accessibilityLabel(flow.accessibilityCaption)"),
           "power flow accessibility: active diagram no longer swallows the Mac breakdown button")
    expect(source.contains(".accessibilityLabel(PowerFlowCopy.breakdownLabel(details: details))") && source.contains(".accessibilityValue(flow.macWattsText)"),
           "power flow accessibility: Mac breakdown button keeps an action label and current watts value")
    expect(source.contains("Text(flow.displayCaption)"), "power flow accessibility: visible caption remains the passive full-sentence summary")
    expect(source.contains(".accessibilityElement(children: .ignore)") && source.contains(".accessibilityValue(watts.map { DisplayFormat.watts($0, signed: signed) } ??"),
           "power flow accessibility: passive nodes expose one concise label/value instead of scattered text fragments")
    let detailBlock = source.components(separatedBy: "ForEach(Array(flow.visibleBreakdown.enumerated())").dropFirst().first ?? ""
    expect(detailBlock.contains(".accessibilityHidden(true)"), "power flow accessibility: positioned detail labels do not duplicate the accessible rows below")
}

/// The fresh visual audit must cover every navigation page/settings tab in both themes, both copy
/// languages and default/accessibility-5 type, plus the menu popover itself.
func fullPageAuditMatrixRegression() {
    guard let text = try? String(contentsOfFile: "scripts/offscreen-render/Render.swift", encoding: .utf8) else {
        expect(false, "audit matrix: offscreen renderer source is readable")
        return
    }
    let required = ["dashboard", "insights", "charge", "magsafe", "energy", "sleep", "schedule", "shortcuts", "menubar", "popover", "appearance", "general", "features", "help"]
    for page in required { expect(text.contains("\"\(page)\""), "audit matrix: missing page \(page)") }
    for fragment in ["if only == [\"audit\"]", "for theme in [\"light\", \"dark\"]", "(langSuffix, lang) in [(\"\", \"english\"), (\"-pt\", \"portuguese\")]", "DynamicTypeSize.accessibility5", "audit-menupopover", "audit-menupopover-\\(style)", "audit-onboarding", "audit-menubaritem", "PopoverPreset.find(style)"] {
        expect(text.contains(fragment), "audit matrix: missing \(fragment)")
    }
}

/// Level/power chart equality uses the exact displayed estimate strings rather than whole battery
/// snapshots. Temperature movement and watt jitter that leave the rounded copy unchanged do not
/// redraw either chart; a watt change that alters either measured estimate does.
@MainActor func telemetryEstimateEqualityRegression() {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-estimate-equality-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    var fixed = BatterySnapshot()
    fixed.available = true; fixed.percent = 50; fixed.watts = -10; fixed.plugged = false; fixed.physicalAdapter = false
    fixed.charging = false; fixed.chargingKnown = true; fixed.sourceKnown = true; fixed.capacity = 3_805; fixed.voltage = 12.23; fixed.temperature = 29
    let initialFixed = fixed
    let at = Date(timeIntervalSinceReferenceDate: 790_000_000)
    let model = BatteryModel(backend: RefusingHelper(), store: StateStore(url: temp.appendingPathComponent("state.json")), startPolling: false,
                             batteryReader: { initialFixed }, now: { at },
                             dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")))
    model.state.preferences.remainingAverageMinutes = 0
    model.recordBatterySnapshot(fixed, at: at, background: false)
    let levelBefore = TelemetryGraph(model: model, history: model.telemetry, kind: "levelGraph", endTime: at)
    let powerBefore = TelemetryGraph(model: model, history: model.telemetry, kind: "powerGraph", endTime: at)
    expect(levelBefore.systemTimeEstimateText == "Time Remaining: 2h\u{00A0}20m",
           "level chart uses the same measured runtime as the dashboard tile, even when macOS reports none (\(levelBefore.systemTimeEstimateText))")
    expect(model.measuredTimeEstimate(now: at) == BatteryTimeCalculation.Estimate(kind: .runtimeOnBattery, minutes: 140)
           && model.metric("remaining") == "↓2h20",
           "hero, level chart and menu metric use the same measured estimate in current mode")

    model.state.preferences.remainingAverageMinutes = 15
    let lowConfidenceLevel = TelemetryGraph(model: model, history: model.telemetry, kind: "levelGraph", endTime: at)
    expect(model.measuredTimeEstimate(now: at)?.lowConfidence == true
           && lowConfidenceLevel.systemTimeEstimateText == "Time Remaining: roughly 2h\u{00A0}20m"
           && model.metric("remaining") == "~↓2h20",
           "an undersampled average is marked low-confidence identically on every time surface")
    model.state.preferences.remainingAverageMinutes = 0

    fixed.temperature = 31.4
    model.recordBatterySnapshot(fixed, at: at, background: false)
    expect(levelBefore == TelemetryGraph(model: model, history: model.telemetry, kind: "levelGraph", endTime: at), "estimate equality: temperature movement does not invalidate the level chart")
    expect(powerBefore == TelemetryGraph(model: model, history: model.telemetry, kind: "powerGraph", endTime: at), "estimate equality: temperature movement does not invalidate the power chart")

    fixed.watts = -10.0001
    model.recordBatterySnapshot(fixed, at: at, background: false)
    expect(levelBefore == TelemetryGraph(model: model, history: model.telemetry, kind: "levelGraph", endTime: at), "estimate equality: watt jitter that leaves the rounded level copy unchanged does not invalidate the chart")
    fixed.watts = -12
    model.recordBatterySnapshot(fixed, at: at, background: false)
    expect(levelBefore != TelemetryGraph(model: model, history: model.telemetry, kind: "levelGraph", endTime: at), "estimate equality: a changed measured level estimate invalidates the level chart")
    expect(powerBefore != TelemetryGraph(model: model, history: model.telemetry, kind: "powerGraph", endTime: at), "estimate equality: a changed power estimate invalidates the power chart")
}
