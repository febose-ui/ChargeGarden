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
    let values: [(key: String, value: String)] = [("percentage", "72%"), ("power", "+12.5\u{00A0}W")]
    let base = MenuBarLayout.textKey(colorKey: "dark|tinted", menuSpacing: 5, hiddenIcons: ["power", "voltage"], values: values)
    expect(base == MenuBarLayout.textKey(colorKey: "dark|tinted", menuSpacing: 5, hiddenIcons: ["voltage", "power"], values: values),
           "menu redraw key: hidden-icon order does not redraw identical content")
    expect(base == MenuBarLayout.textKey(colorKey: "dark|tinted", menuSpacing: 5, hiddenIcons: ["power", "voltage"], values: values),
           "menu redraw key: unchanged readout text keeps the same key")
    expect(base != MenuBarLayout.textKey(colorKey: "dark|tinted", menuSpacing: 5, hiddenIcons: ["power", "voltage"], values: [("percentage", "73%"), ("power", "+12.5\u{00A0}W")]),
           "menu redraw key: a changed percentage redraws")
    expect(base != MenuBarLayout.textKey(colorKey: "dark|tinted", menuSpacing: 6, hiddenIcons: ["power", "voltage"], values: values),
           "menu redraw key: spacing changes redraw")
    expect(MenuBarLayout.valueTextKey(colorKey: "dark", showIcon: true, value: "29.7\u{00A0}°C") != MenuBarLayout.valueTextKey(colorKey: "dark", showIcon: false, value: "29.7\u{00A0}°C"),
           "menu redraw key: icon visibility redraws a separate value item")

    // Four practical menu-bar variants, measured with the exact attributed strings and font used
    // by the live item. The 160 pt ceiling is the narrowest trailing strip the contact sheet
    // exercises; the notch column allows 220 pt. AppKit owns the final cell, so these are
    // conservative content-width gates rather than claims about private menu-bar layout metrics.
    expect(BatterySystemTimeEstimateCopy.menuText(BatterySystemTimeEstimate(direction: .toFull, minutes: 95, basis: .charging)) == "↑1h35",
           "menu width: time-to-full is compact and directional")
    expect(BatterySystemTimeEstimateCopy.menuText(BatterySystemTimeEstimate(direction: .toEmpty, minutes: 125, basis: .unplugged)) == "↓2h05",
           "menu width: time-remaining is compact and directional")
    expect(BatterySystemTimeEstimateCopy.menuText(BatterySystemTimeEstimate(direction: .toEmpty, minutes: 45, basis: .unplugged)) == "↓45m",
           "menu width: sub-hour estimates keep the minute unit")
    let compactTime = MenuBarLayout.text(key: "remaining", value: "↓2h05", showIcon: true, color: .labelColor).size().width
    let sentenceTime = MenuBarLayout.text(key: "remaining", value: "2h\u{00A0}05m remaining", showIcon: true, color: .labelColor).size().width
    expect(compactTime + 25 < sentenceTime, "menu width: compact time removes at least 25 pt versus the sentence form (\(compactTime) vs \(sentenceTime))")
    func variantWidth(_ values: [(key: String, value: String)], spacing: Double = 5, hiddenIcons: [String] = [], iconWidth: CGFloat = 18) -> CGFloat {
        MenuBarLayout.width(iconWidth: iconWidth, values: values, menuSpacing: spacing, hiddenIcons: hiddenIcons)
    }
    let iconOnly = variantWidth([])
    let percent = variantWidth([("percentage", "100%")])
    let time = variantWidth([("remaining", "↓10h59")])
    let compact = variantWidth([("percentage", "100%"), ("remaining", "↓10h59"), ("power", "+99.9\u{00A0}W")], spacing: 5, hiddenIcons: ["remaining", "power"], iconWidth: 0)
    expect(iconOnly <= 40, "menu width: icon-only fits the narrow 160 pt strip with ample slack (\(iconOnly))")
    expect(percent <= 75, "menu width: percentage fits the narrow 160 pt strip (\(percent))")
    expect(time <= 115, "menu width: time remaining fits the narrow 160 pt strip (\(time))")
    expect(compact <= 160, "menu width: the text-only three-value compact variant fits the narrow strip (\(compact))")

    let crowded: [(key: String, value: String)] = [
        ("percentage", "100%"), ("remaining", "↓10h59"), ("power", "+99.9\u{00A0}W"),
        ("temperature", "99.9\u{00A0}°C"), ("health", "100%"), ("voltage", "99.9\u{00A0}V")
    ]
    let fitted = MenuBarLayout.fittedValues(iconWidth: 18, values: crowded, menuSpacing: 20, hiddenIcons: [])
    expect(MenuBarLayout.width(iconWidth: 18, values: fitted, menuSpacing: 20, hiddenIcons: []) <= MenuBarLayout.maximumWidth,
           "menu width: crowding is capped at the documented maximum instead of truncating a number")
    expect(fitted.count < crowded.count && fitted.first?.key == "percentage" && zip(fitted, crowded).allSatisfy { pair in pair.0.key == pair.1.key },
           "menu width: crowding drops trailing lowest-priority whole metrics in user order")
    let alreadyFits: [(key: String, value: String)] = [("percentage", "72%"), ("remaining", "↓2h05")]
    expect(MenuBarLayout.fittedValues(iconWidth: 18, values: alreadyFits, menuSpacing: 5, hiddenIcons: []).map { $0.key } == alreadyFits.map { $0.key },
           "menu width: values that already fit are not dropped")
}
