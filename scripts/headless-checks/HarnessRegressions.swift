import Foundation
import SwiftUI
import AppKit

// Headless verification harness: links the app sources but never creates an
// NSApplication, window, status item or view host, and only writes to temp files.
// Run through scripts/check-headless.sh.
final class RefusingHelper: ChargingBackend {
    private(set) var calls: [String] = []
    struct Refused: Error {}
    func request(_ endpoint: String, payload: [String: Any]?) async throws -> Data { calls.append(endpoint); throw Refused() }
    func rawRequest(_ endpoint: String, method: String, body: Data?) async throws -> Data { calls.append(endpoint); throw Refused() }
}

/// Lost-write regressions for 9a5eafc ("Retry unsaved daily battery history after disk errors").
/// ParityChecks' "An unchanged daily row is retried after the disk becomes writable" covers the
/// 60 s retry; these cover the two other ways the fix keeps a failed write alive. Fixture: the
/// history's parent path is a regular file, so the first write fails; the file is then removed.
/// Invariant: once the disk is writable again, the pending row reaches disk without waiting for
/// a row change or for the wall clock to pass a save attempt stamped in the future.
@MainActor func dailyHistoryLostWriteRegression() {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-harness-lostwrite-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    var reading = BatterySnapshot(); reading.available = true; reading.design = 4629; reading.rawMaximumCapacity = 3700; reading.capacity = 3700; reading.cycles = 669; reading.cycleCountAvailable = true
    // Fake clock: 01:00 on a fixed local day, far from any midnight or DST edge.
    let t0 = Calendar.current.startOfDay(for: Date(timeIntervalSinceReferenceDate: 786_000_000)).addingTimeInterval(3600)

    func failingStore(_ name: String) -> (DailyStatsStore, URL, URL) {
        let obstruction = temp.appendingPathComponent(name)
        FileManager.default.createFile(atPath: obstruction.path, contents: Data())
        let file = obstruction.appendingPathComponent("daily-stats.json")
        let store = DailyStatsStore(url: file)
        store.record(reading, now: t0)
        expect(store.entries.count == 1 && DailyStatsStore(url: file).entries.isEmpty,
               "\(name): the fixture's first write fails and leaves the row only in memory")
        try? FileManager.default.removeItem(at: obstruction)
        return (store, file, obstruction)
    }

    // 1. Quit inside the 60 s retry window: the app's quit path must flush the pending row.
    let (quitStore, quitFile, _) = failingStore("quit")
    quitStore.record(reading, now: t0.addingTimeInterval(10)) // unchanged row, throttled
    let helper = RefusingHelper()
    let model = BatteryModel(backend: helper, store: StateStore(url: temp.appendingPathComponent("state.json")),
                             startPolling: false, now: { t0.addingTimeInterval(10) }, dailyStats: quitStore)
    model.finishUI()
    expect(DailyStatsStore(url: quitFile).entries == quitStore.entries && quitStore.entries.count == 1,
           "quitting within the retry window writes the pending daily row")

    // 2. The clock moves back an hour after the failed write: the retry must not wait an hour.
    let (clockStore, clockFile, _) = failingStore("clock-back")
    clockStore.record(reading, now: t0.addingTimeInterval(-3600))
    expect(DailyStatsStore(url: clockFile).entries == clockStore.entries && clockStore.entries.count == 1,
           "a pending daily row is retried at once after the clock moves backwards")

    expect(helper.calls.isEmpty, "the daily-history regressions never reach the helper (calls: \(helper.calls))")
}

/// Synthetic charging history for chart inspection: two sessions separated by a 22-minute gap,
/// a real 0 % reading, two samples at exactly the same time, two samples 0.4 s apart, and one
/// sample that did not report temperature. `start` is the beginning of a 60-minute window.
func inspectionFixture(start: Date) -> [TelemetryPoint] {
    func p(_ seconds: Double, _ percent: Double, temperature: Double? = 30) -> TelemetryPoint {
        TelemetryPoint(time: start.addingTimeInterval(seconds), percent: percent, temperature: temperature,
                       batteryWatts: 20, systemWatts: 8, health: 90, cycles: 669, plugged: true)
    }
    var points = [p(120, 0), p(180, 2), p(240, 4), p(300, 6),
                  p(360, 8), p(360, 9),          // duplicate timestamp
                  p(420, 10), p(420.4, 11),      // 0.4 s apart: same displayed second
                  p(480, 12)]                    // end of session A
    for minute in 30...40 {                      // session B after a 22-minute gap
        points.append(p(Double(minute) * 60, 13 + Double(minute - 30) * 2, temperature: minute == 33 ? nil : 30))
    }
    return points
}

/// Chart inspection over `inspectionFixture`: which point is selected, what was measured, and
/// when there is no nearby reading. Pure logic and copy only; nothing is hosted or drawn.
@MainActor func chartInspectionHistoryRegression() {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-harness-inspect-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    let end = Date(timeIntervalSinceReferenceDate: 786_000_000)
    let start = end.addingTimeInterval(-3600)
    let points = inspectionFixture(start: start)
    let helper = RefusingHelper()
    let model = BatteryModel(backend: helper, store: StateStore(url: temp.appendingPathComponent("state.json")),
                             startPolling: false, now: { end }, dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")))
    model.state.preferences.graphMinutes = 60
    model.state.preferences.temperatureFahrenheit = false
    let history = TelemetryHistory(file: temp.appendingPathComponent("telemetry.json"))
    history.points = points
    let level = TelemetryGraph(model: model, history: history, kind: "levelGraph", endTime: end)
    let temperature = TelemetryGraph(model: model, history: history, kind: "temperatureGraph", endTime: end)
    let window = level.selectedWindow.points
    expect(window.count == points.count, "the inspection fixture's whole history is in the window")
    let levelValue: (TelemetryPoint) -> Double? = { $0.percent }

    // Keyboard stepping visits every raw sample exactly once, duplicates included, and stops.
    var selection: ChartInspectionSelection? = nil
    var visited: [Int] = []
    for _ in 0..<(points.count + 3) {
        let result = ChartInspection.handle(.previous, selection: selection, metric: "levelGraph", window: window)
        expect(result.handled, "Left Arrow is consumed by the focused chart, even at the oldest sample")
        if let s = result.selection, s != selection, let index = ChartInspection.sampleIndex(in: window, at: s.time, occurrence: s.occurrence) { visited.append(index) }
        selection = result.selection
    }
    expect(visited == Array(window.indices.reversed()), "stepping back visits every sample once, including both duplicates (visited \(visited))")
    var forward: [Int] = []
    for _ in 0..<(points.count + 3) {
        let result = ChartInspection.handle(.next, selection: selection, metric: "levelGraph", window: window)
        if let s = result.selection, s != selection, let index = ChartInspection.sampleIndex(in: window, at: s.time, occurrence: s.occurrence) { forward.append(index) }
        selection = result.selection
    }
    expect(forward == Array(window.indices.dropFirst()), "stepping forward passes the duplicate timestamp instead of looping on it")

    // Duplicate and sub-second samples are told apart by position, each with its own value.
    let first = TelemetryGraph.inspectionReadout(kind: "levelGraph", target: .sample(time: points[4].time), window: window, occurrence: 0, value: levelValue)
    let second = TelemetryGraph.inspectionReadout(kind: "levelGraph", target: .sample(time: points[4].time), window: window, occurrence: 1, value: levelValue)
    expect(first?.content == .measured(8) && second?.content == .measured(9) && first?.ordinal == 5 && second?.ordinal == 6,
           "two samples at one timestamp keep their own values and positions")
    expect(first.map(level.inspectionDetailText)?.hasSuffix("sample 5 of 20 · 1 of 2 in this second") == true
           && second.map(level.inspectionDetailText)?.hasSuffix("sample 6 of 20 · 2 of 2 in this second") == true,
           "the detail says which of two same-time samples is selected (\(first.map(level.inspectionDetailText) ?? "nil"))")
    let nearby = TelemetryGraph.inspectionReadout(kind: "levelGraph", target: .sample(time: points[7].time), window: window, value: levelValue)
    expect(nearby?.content == .measured(11) && nearby?.sameSecondPosition == 2 && nearby?.sameSecondCount == 2,
           "a sample 0.4 s after another is identified as the second in that displayed second")
    let single = TelemetryGraph.inspectionReadout(kind: "levelGraph", target: .sample(time: points[2].time), window: window, value: levelValue)
    expect(single.map(level.inspectionDetailText)?.contains("in this second") == false, "an unambiguous sample adds no same-second note")
    expect(TelemetryGraph.activeSelection(ChartInspectionSelection(metric: "levelGraph", time: points[4].time, occurrence: 2), kind: "levelGraph", window: window) == nil,
           "a selection naming a duplicate that no longer exists is dropped, not retargeted")

    // A real 0 % is a measured reading with a point; a missing metric is not a value.
    let zero = TelemetryGraph.inspectionReadout(kind: "levelGraph", target: .sample(time: points[0].time), window: window, value: levelValue)
    let zeroMarker = TelemetryGraph.inspectionMarker(target: .sample(time: points[0].time), window: window, value: levelValue)
    expect(zero?.content == .measured(0) && zeroMarker?.value == 0 && zero.map(TelemetryGraph.inspectionBarState) == .measured
           && zero.map(level.inspectionValueText) == "0 %", "a real 0 % reading is shown as measured zero")
    let missingTemp = TelemetryGraph.inspectionReadout(kind: "temperatureGraph", target: .sample(time: points[12].time), window: window, value: { $0.temperature })
    let missingMarker = TelemetryGraph.inspectionMarker(target: .sample(time: points[12].time), window: window, value: { $0.temperature })
    expect(missingTemp?.content == .notReported(field: "Temperature") && missingMarker?.time == points[12].time && missingMarker?.value == nil
           && missingTemp.map(TelemetryGraph.inspectionBarState) == .notReported
           && missingTemp.map(temperature.inspectionValueText) == "Did not report Temperature",
           "a sample without temperature keeps its time, draws no value and says it did not report")

    // Pointing into the gap names the gap; it never snaps to a session edge or shows a value.
    let gapTarget = ChartInspection.target(in: window, at: start.addingTimeInterval(19 * 60))
    expect(gapTarget == .gap(start: points[8].time, end: points[9].time), "pointing between sessions resolves to the recording gap")
    let gapReadout = TelemetryGraph.inspectionReadout(kind: "levelGraph", target: gapTarget, window: window, value: levelValue)
    expect(gapReadout.map(level.inspectionValueText) == "No sample recorded"
           && TelemetryGraph.inspectionMarker(target: gapTarget, window: window, value: levelValue) == nil
           && TelemetryGraph.inspectionSpan(target: gapTarget) == ChartInspectionSpan(start: points[8].time, end: points[9].time)
           && gapReadout.map(TelemetryGraph.inspectionBarState) == .noSample,
           "a gap is shaded between its real samples with no point and no value")
    expect(gapReadout.map { level.inspectionValueText($0) + level.inspectionDetailText($0) }?.contains("12 %") == false,
           "a gap never borrows the last reading before it")
    // Even 100 s from the session's last sample, a time inside the gap is the gap, not that sample.
    expect(ChartInspection.target(in: window, at: points[8].time.addingTimeInterval(100)) == gapTarget,
           "100 s past the end of a session is already inside the gap, not the last sample")
    // Past the newest sample by more than half the gap threshold: no nearby sample.
    let tail = ChartInspection.target(in: window, at: points.last!.time.addingTimeInterval(TelemetryGraph.samplingGapInterval / 2 + 1))
    let tailReadout = TelemetryGraph.inspectionReadout(kind: "levelGraph", target: tail, window: window, value: levelValue)
    expect(tail == .beyondSamples(edge: points.last!.time, after: true) && tailReadout?.content == .noNearbySample(edge: points.last!.time, after: true)
           && tailReadout.map(level.inspectionValueText) == "No nearby sample"
           && TelemetryGraph.inspectionMarker(target: tail, window: window, value: levelValue) == nil,
           "pointing well after the newest sample reports no nearby sample instead of snapping to it")
    expect(ChartInspection.target(in: window, at: points.last!.time.addingTimeInterval(30)) == .sample(time: points.last!.time),
           "a pointer 30 s after the newest sample still shows that sample")
    let head = ChartInspection.target(in: window, at: start)
    expect(head == .beyondSamples(edge: points[0].time, after: false), "the empty start of the window has no nearby sample")

    // Escape ends this chart's inspection and is left alone otherwise; another chart's selection
    // is never driven by this chart's keys.
    let active = ChartInspectionSelection(metric: "levelGraph", time: points[4].time, occurrence: 1)
    let escaped = ChartInspection.handle(.escape, selection: active, metric: "levelGraph", window: window)
    expect(escaped.selection == nil && escaped.handled, "Escape ends inspection on the focused chart")
    expect(!ChartInspection.handle(.escape, selection: nil, metric: "levelGraph", window: window).handled,
           "Escape without inspection is passed on (to close a popover)")
    let foreign = ChartInspection.handle(.next, selection: ChartInspectionSelection(metric: "temperatureGraph", time: points[0].time), metric: "levelGraph", window: window)
    expect(foreign.selection == ChartInspectionSelection(metric: "levelGraph", time: points.last!.time) && foreign.handled,
           "an arrow on this chart starts its own inspection at the newest sample, ignoring another chart's selection")
    let atNewest = ChartInspection.handle(.next, selection: ChartInspectionSelection(metric: "levelGraph", time: points.last!.time), metric: "levelGraph", window: window)
    expect(atNewest.handled && atNewest.selection?.time == points.last!.time, "Right Arrow at the newest sample is consumed without moving")
    expect(ChartInspection.handle(.next, selection: nil, metric: "levelGraph", window: window[window.startIndex..<window.startIndex]) == (nil, false),
           "an empty chart ignores arrows")

    // Randomized duplicate-heavy windows: stepping always visits each raw sample once.
    var rng = SplitMix64(state: 0xD0B1E)
    for trial in 0..<300 {
        var t = start, dup: [TelemetryPoint] = []
        for _ in 0..<rng.int(0..<40) {
            if rng.int(0..<3) != 0 { t = t.addingTimeInterval(Double(rng.int(0..<3)) * 0.3 + Double(rng.int(0..<2)) * 60) }
            dup.append(TelemetryPoint(time: t, percent: Double(rng.int(0..<101)), temperature: nil, batteryWatts: 0, systemWatts: nil, health: nil, cycles: nil, plugged: nil))
        }
        let w = dup[...]
        var s: ChartInspectionSelection? = nil, seen: [Int] = []
        for _ in 0..<(dup.count + 2) {
            let r = ChartInspection.handle(.previous, selection: s, metric: "levelGraph", window: w)
            if let n = r.selection, n != s, let i = ChartInspection.sampleIndex(in: w, at: n.time, occurrence: n.occurrence) { seen.append(i) }
            s = r.selection
        }
        expect(seen == Array(w.indices.reversed()), "duplicate-heavy stepping visits each sample once (trial \(trial))")
    }
    expect(helper.calls.isEmpty, "chart inspection checks never reach the helper (calls: \(helper.calls))")
}

/// Fake battery source whose every read waits until the test releases it with a chosen snapshot,
/// so "refreshing", completion order and duplicate requests are under the test's control.
final class GatedBatteryReader: @unchecked Sendable {
    private let lock = NSLock()
    private var waiters: [CheckedContinuation<BatterySnapshot, Never>] = []
    private var count = 0
    var calls: Int { lock.withLock { count } }
    var pending: Int { lock.withLock { waiters.count } }
    func read() async -> BatterySnapshot {
        await withCheckedContinuation { continuation in lock.withLock { count += 1; waiters.append(continuation) } }
    }
    func release(_ snapshot: BatterySnapshot) {
        let continuation = lock.withLock { waiters.isEmpty ? nil : waiters.removeFirst() }
        continuation?.resume(returning: snapshot)
    }
    /// Waits (bounded) until the model's detached read has actually reached the source.
    func waitForPendingRead() async -> Bool {
        for _ in 0..<2000 where pending == 0 { try? await Task.sleep(nanoseconds: 1_000_000) }
        return pending > 0
    }
}

final class FakeClock: @unchecked Sendable {
    var now: Date {
        didSet { monotonic += max(0, now.timeIntervalSince(oldValue)) }
    }
    /// Monotonic elapsed time paired with the fake wall clock. Positive test jumps ordinarily
    /// mean simulated elapsed time; backwards clock-correction jumps do not move it backwards.
    var monotonic: TimeInterval
    init(_ now: Date) {
        self.now = now
        self.monotonic = now.timeIntervalSinceReferenceDate
    }
}

/// What a surface tells the user about the reading's freshness.
enum ShownFreshness: String { case current, lastKnown = "last known", unavailable }

/// The readout as each surface presents it, read from the same values the views draw.
struct ReadoutSurfaces {
    // Dashboard: Status card heading and sentence, charge ring percentage.
    var dashboardTitle: String, dashboardExplanation: String, dashboardPercent: String
    /// False for a mode heading (Calibration, Top Up, …), which names a helper state rather than a
    /// reading and so carries no freshness of its own; the sentence and percentage carry it.
    var headingIsPowerSource: Bool
    // Popover: header percentage, readout line, Retry button (title, enabled) when shown.
    var popoverPercent: String, popoverLine: String, popoverRetry: (String, Bool)?
    // Menu bar: title percentage, VoiceOver description, tooltip, context-menu Retry.
    var menuPercent: String, menuDescription: String, menuToolTip: String, menuRetry: (String, Bool)?

    @MainActor init(_ model: BatteryModel, now: Date) {
        let status = model.statusReadout
        dashboardTitle = status.title
        headingIsPowerSource = status.isPowerSource
        dashboardExplanation = status.explanation
        dashboardPercent = model.chargeLevelReadout.percentageText
        popoverPercent = BatteryReadoutCopy.percentageText(percent: model.battery.percent, available: model.battery.available)
        popoverLine = model.readoutLine(now: now)
        popoverRetry = model.readoutNeedsRetry(now: now) ? (BatteryReadoutCopy.buttonTitle(refreshing: model.readoutRefreshing), !model.readoutRefreshing) : nil
        let menuBattery = model.readout.snapshot
        menuPercent = model.metric("percentage", battery: menuBattery)
        let menu = MenuBarReadoutText(model: model, battery: menuBattery, now: now)
        menuDescription = menu.description
        menuToolTip = menu.toolTip
        menuRetry = MenuBarReadoutText.retryItem(model: model).map { ($0.title, $0.enabled) }
    }

    static func heading(_ title: String) -> ShownFreshness {
        title == "Power source not yet read" ? .unavailable : title.hasPrefix("Last known") ? .lastKnown : .current
    }
    static func line(_ line: String) -> ShownFreshness {
        line.contains("no successful refresh yet") ? .unavailable
            : line.hasPrefix("Battery reading current") && !line.contains("latest refresh failed") ? .current : .lastKnown
    }
    /// Every independent freshness signal on every surface, named for the failure message.
    var signals: [(String, ShownFreshness)] {
        let tipLines = menuToolTip.components(separatedBy: "\n")
        let tipHeading = String(tipLines.first?.dropFirst("ChargeGarden · ".count) ?? "").components(separatedBy: " · ").first ?? ""
        let voiceOver: ShownFreshness = menuDescription.contains("Last known") ? .lastKnown
            : menuDescription.contains("not read yet") ? .unavailable : .current
        var signals: [(String, ShownFreshness)] = [
            ("dashboard Status sentence", dashboardExplanation.hasPrefix("Last known reading.") ? .lastKnown : Self.heading(dashboardTitle) == .unavailable ? .unavailable : .current),
            ("popover readout line", Self.line(popoverLine)),
            ("menu bar tooltip readout line", Self.line(tipLines.last ?? "")),
            ("menu bar VoiceOver description", voiceOver),
        ]
        if headingIsPowerSource {
            signals += [("dashboard Status heading", Self.heading(dashboardTitle)), ("menu bar tooltip heading", Self.heading(tipHeading))]
        }
        return signals
    }
}
