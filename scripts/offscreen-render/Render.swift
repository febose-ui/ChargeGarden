import SwiftUI
import AppKit

// Offscreen renderer for docs snapshots and layout review. Run through
// scripts/render-offscreen.sh. It uses a fixed synthetic battery reading, a fixed clock (so
// nothing "ages" while rendering and no surface reads as out of date), a read-only fake helper
// (canned GET responses, every write refused and counted) and temporary state files. It never
// talks to the installed helper or writes charging settings. The process has no Dock icon and
// never activates; every window is borderless, placed far off-screen and ordered out after use.
//
// CG_FAKE_HELPER selects the fake helper: "current" (default), "outdated" (reports an old
// release), "missing" (every request fails, as when the helper is not installed), "unsupported"
// (reachable but every charge-control capability is affirmatively unsupported) or "daemonerror"
// (reachable while charge care reports a typed daemon error).

@main struct OffscreenRender {
    @MainActor static func main() async {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let out = URL(fileURLWithPath: CommandLine.arguments[1])
        let only = CommandLine.arguments.count > 2 && !CommandLine.arguments[2].isEmpty ? Set(CommandLine.arguments[2].split(separator: ",").map(String.init)) : nil
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-uishots-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        // Pinned to a fixed instant (2026-12-08 12:00 UTC) rather than the wall clock, so chart
        // axis labels, session times, schedule dates and history rows are identical in every render
        // and a snapshot only changes when the layout or the fixture does.
        let now = Date(timeIntervalSince1970: 1_796_731_200)
        var reading = BatterySnapshot()
        reading.available = true; reading.percent = 77; reading.hardwarePercent = 76.6; reading.plugged = true; reading.sourceKnown = true
        reading.physicalAdapter = true; reading.charging = false; reading.chargingKnown = true; reading.cycles = 676; reading.cycleCountAvailable = true
        reading.health = 79; reading.temperature = 29.7; reading.watts = 0; reading.currentAmps = 0; reading.adapterWatts = 25.6; reading.systemWatts = 16.2
        reading.adapterName = "35W USB-C Power Adapter"; reading.voltage = 12.23; reading.capacity = 3805; reading.design = 4629; reading.rawMaximumCapacity = 3678
        reading.condition = "Check Battery"; reading.adapterVoltage = 20; reading.adapterCurrent = 1.28; reading.adapterMaxWatts = 35; reading.adapterManufacturer = "Apple Inc."; reading.adapterFirmware = "01070076"
        let fixed = reading
        let helper = ReadOnlyHelper()
        let model = BatteryModel(backend: helper, store: StateStore(url: temp.appendingPathComponent("state.json")), startPolling: false, expectedHelperRelease: helper.bundled,
                                 batteryReader: { pollSource.reading(from: fixed) }, now: { now }, dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")),
                                 monotonicNow: { 0 }, socSampler: FixtureSoCSampler())
        model.state.preferences.onboardingCompleted = true
        model.state.preferences.restoreWindowLayout = false
        await model.refresh()
        // Two sessions of synthetic history, ending at `now`.
        var points: [TelemetryPoint] = []
        for i in 0..<120 {
            let t = now.addingTimeInterval(Double(i - 120) * 60)
            let pct = i < 60 ? 62 + Double(i) * 0.25 : min(80, 77 + Double(i - 60) * 0.05)
            let watts = 9 + 6 * sin(Double(i) / 4) + Double(i % 7)
            points.append(TelemetryPoint(time: t, percent: pct, temperature: 28 + sin(Double(i) / 12) * 2, batteryWatts: i < 60 ? 12 : 0.2,
                                         systemWatts: watts, health: 79, cycles: 676, healthAvailable: true, cyclesAvailable: true, plugged: true))
        }
        model.telemetry.points = points
        model.state.preferences.graphMinutes = 60
        // Populated rows, so review covers the states people actually live with: real schedule
        // rows, task history and significant-energy apps rather than only the empty states.
        var topUpTask = ScheduledTask()
        topUpTask.name = "Morning top-up"
        topUpTask.action = .topUp
        topUpTask.repeatRule = .weekdays
        topUpTask.start = now.addingTimeInterval(16 * 3600)
        topUpTask.nextRun = now.addingTimeInterval(16 * 3600)
        var calibrationTask = ScheduledTask()
        calibrationTask.name = "Monthly calibration"
        calibrationTask.action = .calibration
        calibrationTask.repeatRule = .monthly
        calibrationTask.start = now.addingTimeInterval(9 * 86_400)
        calibrationTask.nextRun = now.addingTimeInterval(9 * 86_400)
        model.state.schedules = [topUpTask, calibrationTask]
        model.state.history = [
            TaskHistory(date: now.addingTimeInterval(-4 * 3600), title: "Morning top-up", result: "Completed", success: true, titleOrigin: .user),
            TaskHistory(date: now.addingTimeInterval(-26 * 3600), title: "Monthly calibration", result: "Could not resume charging: helper unavailable", success: false, titleOrigin: .user),
            TaskHistory(date: now.addingTimeInterval(-2 * 86_400), title: "Morning top-up", result: "Missed occurrence skipped. Enable catch-up to run missed tasks after waking.", success: false, titleOrigin: .user),
            TaskHistory(date: now.addingTimeInterval(-3 * 86_400), title: "Shortcut · Set charge limit", result: "Completed", success: true, titleOrigin: .application),
        ]
        model.energyError = ""
        model.state.preferences.includeBackground = true
        model.energyApps = [
            EnergyApp(pid: 4242, name: "Render Studio", impact: 132, regular: true),
            EnergyApp(pid: 4243, name: "Browser", impact: 46, regular: true),
            EnergyApp(pid: 4244, name: "backupd", impact: 24, regular: false),
        ]
        model.showReadoutForChecks()
        model.widgetAppeared("flow")
        model.widgetAppeared("activity")
        if let pending = model.pendingRefresh { await pending.value }
        await model.refresh()
        try? await Task.sleep(nanoseconds: 400_000_000)

        // Focused evidence in a chosen copy language: docs/states/narrow loops set their own
        // language per iteration, but a single-surface render otherwise follows the system
        // language (relay7 R7-4).
        if let language = ProcessInfo.processInfo.environment["RENDER_LANG"] { CopyText.setPreference(language) }

        let context = RenderContext(out: out, only: only, temp: temp, now: now, fixed: fixed, points: points, helper: helper, model: model)
        if only == ["missingpower"] { await context.renderMissingPower() }
        if only == ["narrow"] { await context.renderNarrow() }
        if only == ["addmenu"] { await context.renderAddMenu() }
        if only == ["charttime"] { await context.renderChartTime() }
        if only == ["audit"] { await context.renderAudit() }
        if only == ["controls"] { await context.renderControls() }
        if only == ["states"] { await context.renderStates() }
        if only == ["enhancements7"] { await context.renderEnhancements7() }
        if only == ["pagesa11y"] { await context.renderPagesA11y() }
        if only == ["menubarpage"] { await context.renderMenuBarPage() }
        if only == ["dailydata"] { await context.renderDailyData() }
        if only == ["displayaccessibility"] { await context.renderDisplayAccessibility() }
        if only == ["enhancements"] { await context.renderEnhancements() }
        if only == ["menubar"] { await context.renderMenuBar() }
        if only == ["chartpeak"] { await context.renderChartPeak() }
        if only == ["chartaudit"] { await context.renderChartAudit() }
        if only == ["chartinspect"] { await context.renderChartInspection() }
        if only == ["emptycharts"] { await context.renderEmptyCharts() }
        if only == ["menucatalog"] { await context.renderMenuCatalog() }
        if only == ["perf"] { await context.renderPerf() }
        if only == ["idleperf"] { await context.renderIdlePerf() }
        if only == ["chargestates"] { await context.renderChargeStates() }
        if only == ["l10nhistory"] { await context.renderL10nHistory() }
        if only == ["uiaccessibility"] { await context.renderUIAccessibility() }
        if only == ["popover-matrix-smoke"] { await context.renderPopoverMatrixSmoke() }
        if only == ["surface-matrix-smoke"] { await context.renderSurfaceMatrixSmoke() }
        if only == ["popover-matrix"] { await context.renderPopoverMatrix() }
        if only == ["searchjump"] { await context.renderSearchJump() }
        if only == ["docs"] { await context.renderDocs() }
        await context.renderDefault()
    }
}
