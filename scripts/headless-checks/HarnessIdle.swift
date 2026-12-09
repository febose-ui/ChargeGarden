import Foundation

// Idle-cost regressions: duplicate read coalescing and visible-only sampler policy.
// Everything here uses fake clocks, fake battery data and temporary state files.

actor ImmediateBatteryReader {
    private var readings: [BatterySnapshot]
    private var index = 0
    private(set) var calls = 0
    init(_ readings: [BatterySnapshot]) { self.readings = readings }
    func next() -> BatterySnapshot {
        calls += 1
        let reading = readings[min(index, readings.count - 1)]
        index += 1
        return reading
    }
    func callCount() -> Int { calls }
}

final class FakeUptime: @unchecked Sendable {
    var now: TimeInterval
    init(_ now: TimeInterval) { self.now = now }
}

@MainActor func idleCostRegression() async {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-harness-idle-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }

    // Menu metrics only need a separate battery-read timer while they can be seen and the model's
    // visible-UI timer is not already reading at the same user interval.
    expect(MenuMetricRefreshPolicy.separateTimerNeeded(menuItems: ["power"], statusItemVisible: true, uiVisible: false),
           "menu metrics: a visible live metric hidden-UI timer is needed")
    expect(!MenuMetricRefreshPolicy.separateTimerNeeded(menuItems: ["power"], statusItemVisible: true, uiVisible: true),
           "menu metrics: visible UI already reads at the user interval")
    expect(!MenuMetricRefreshPolicy.separateTimerNeeded(menuItems: ["power"], statusItemVisible: false, uiVisible: false),
           "menu metrics: a dragged-out status item does not keep sampling")
    expect(!MenuMetricRefreshPolicy.separateTimerNeeded(menuItems: ["percentage"], statusItemVisible: true, uiVisible: false),
           "menu metrics: percentage changes arrive through IOPS and need no live-value timer")
    for metric in MenuMetricRefreshPolicy.liveMetrics {
        expect(MenuMetricRefreshPolicy.separateTimerNeeded(menuItems: [metric], statusItemVisible: true, uiVisible: false),
               "menu metrics: \(metric) is treated as live")
    }

    // IOReport entries are rate-limited: the first sample is immediate, the fastest UI preference
    // can trigger at most every four seconds, and slower user intervals keep their slower rate.
    expect(SoCPowerSampling.due(lastUptime: nil, now: 100, requestedInterval: 2), "SoC power: the first sample is immediate")
    expect(!SoCPowerSampling.due(lastUptime: 100, now: 103.9, requestedInterval: 2), "SoC power: 3.9 s at the fastest preference is not due")
    expect(SoCPowerSampling.due(lastUptime: 100, now: 104, requestedInterval: 2), "SoC power: 4 s at the fastest preference is due")
    expect(!SoCPowerSampling.due(lastUptime: 100, now: 109.9, requestedInterval: 10), "SoC power: a slower 10 s preference is not accelerated")
    expect(SoCPowerSampling.due(lastUptime: 100, now: 110, requestedInterval: 10), "SoC power: a slower 10 s preference is due at 10 s")

    func reading(_ percent: Int) -> BatterySnapshot {
        var snapshot = BatterySnapshot()
        snapshot.available = true
        snapshot.percent = percent
        snapshot.plugged = true
        snapshot.sourceKnown = true
        snapshot.chargingKnown = true
        return snapshot
    }
    let wall = FakeClock(Date(timeIntervalSinceReferenceDate: 786_100_000))
    let uptime = FakeUptime(1_000)
    let first = reading(70), second = reading(71), unavailable = BatterySnapshot()
    let reader = ImmediateBatteryReader([first, second, unavailable, second, second])
    let model = BatteryModel(backend: RefusingHelper(), store: StateStore(url: temp.appendingPathComponent("state.json")), startPolling: false,
                             batteryReader: { await reader.next() }, now: { wall.now },
                             dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")),
                             monotonicNow: { uptime.now })

    let initial = await model.refreshBatteryReadout(background: true)
    var calls = await reader.callCount()
    expect(initial == first && calls == 1, "readout coalescing: the first automatic trigger reads once (calls \(calls))")

    uptime.now += 1
    let duplicate = await model.refreshBatteryReadout(background: true)
    calls = await reader.callCount()
    expect(duplicate == first && calls == 1, "readout coalescing: a trigger inside 2 s reuses the shared read (calls \(calls))")

    uptime.now += BatteryModel.automaticReadoutReuseWindow + 0.1
    let later = await model.refreshBatteryReadout(background: true)
    calls = await reader.callCount()
    expect(later == second && calls == 2, "readout coalescing: expiry reads the provider again (calls \(calls))")

    uptime.now += 0.5
    model.noteReadoutEvent(.powerSource, at: wall.now)
    let postEvent = await model.refreshBatteryReadout(background: true)
    calls = await reader.callCount()
    expect(postEvent == unavailable && calls == 3, "readout coalescing: a power transition invalidates even a fresh read (calls \(calls))")

    uptime.now += 0.5
    let afterFailure = await model.refreshBatteryReadout(background: true)
    calls = await reader.callCount()
    expect(afterFailure == second && calls == 4, "readout coalescing: a failed attempt is not reused as a successful sample (calls \(calls))")

    uptime.now += 0.5
    _ = await model.retryBatteryRead()
    calls = await reader.callCount()
    expect(calls == 5, "readout coalescing: explicit Retry always performs a real provider read (calls \(calls))")
}

@MainActor func menuBarRedrawKeyChecks() {
    let values: [(key: String, value: String)] = [("percentage", "72%"), ("power", "+12.5 W")]
    let base = MenuBarLayout.textKey(colorKey: "dark|tinted", menuSpacing: 5, hiddenIcons: ["power", "voltage"], values: values)
    expect(base == MenuBarLayout.textKey(colorKey: "dark|tinted", menuSpacing: 5, hiddenIcons: ["voltage", "power"], values: values),
           "menu redraw key: hidden-icon order does not redraw identical content")
    expect(base == MenuBarLayout.textKey(colorKey: "dark|tinted", menuSpacing: 5, hiddenIcons: ["power", "voltage"], values: values),
           "menu redraw key: unchanged readout text keeps the same key")
    expect(base != MenuBarLayout.textKey(colorKey: "dark|tinted", menuSpacing: 5, hiddenIcons: ["power", "voltage"], values: [("percentage", "73%"), ("power", "+12.5 W")]),
           "menu redraw key: a changed percentage redraws")
    expect(base != MenuBarLayout.textKey(colorKey: "dark|tinted", menuSpacing: 6, hiddenIcons: ["power", "voltage"], values: values),
           "menu redraw key: spacing changes redraw")
    expect(MenuBarLayout.valueTextKey(colorKey: "dark", showIcon: true, value: "29.7 °C") != MenuBarLayout.valueTextKey(colorKey: "dark", showIcon: false, value: "29.7 °C"),
           "menu redraw key: icon visibility redraws a separate value item")
}
