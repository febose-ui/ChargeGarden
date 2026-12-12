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

final class ReadOnlyHelper: ChargingBackend {
    private(set) var writes: [String] = []
    let mode: String
    init(mode overrideMode: String? = nil) { mode = overrideMode ?? ProcessInfo.processInfo.environment["CG_FAKE_HELPER"] ?? "current" }
    let bundled = String((try? String(contentsOfFile: "NativeApp/Resources/chargegarden-helper-version.txt", encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    var release: String { bundled }
    struct Refused: Error {}
    struct Unreachable: Error {}
    func request(_ endpoint: String, payload: [String: Any]?) async throws -> Data {
        if payload != nil { writes.append(endpoint); throw Refused() }
        if mode == "missing" { throw Unreachable() }
        switch endpoint {
        case "/config": return Data(#"{"limit":80,"lowerLimitDelta":5,"preventIdleSleep":true,"preventSystemSleep":false,"disableChargingPreSleep":true,"controlMagSafeLED":"enabled"}"#.utf8)
        case "/version": return try JSONEncoder().encode(mode == "outdated" ? "v0.3.0" : bundled)
        case "/compatibility":
            return mode == "unsupported"
                ? Data(#"{"chargingControl":false,"chargeControlMode":"unsupported","sleepHooks":false,"magSafeLED":false,"adapterControl":false,"calibration":false}"#.utf8)
                : Data(#"{"chargingControl":true,"chargeControlMode":"legacy","sleepHooks":true,"magSafeLED":true,"adapterControl":true,"calibration":true}"#.utf8)
        case "/garden":
            let lastError = mode == "daemonerror" ? "temperature_read_failed" : ""
            return Data("{\"version\":5,\"heatEnabled\":true,\"maxTemperature\":35,\"automaticDischarge\":false,\"dischargeTarget\":0,\"topUp\":false,\"restoreLimit\":80,\"paused\":false,\"heatHeld\":false,\"ownsAdapter\":false,\"keepAwakeDuringDischarge\":false,\"blinkDuringDischarge\":false,\"magSafeOffDuringSleep\":false,\"status\":\"Maintaining charge limit\",\"lastError\":\"\(lastError)\"}".utf8)
        case "/garden/power": return Data(#"{"battery":"automatic","adapter":"low","lowSupported":true,"highSupported":false}"#.utf8)
        case "/garden/energy": return Data(#"{"processes":[{"pid":4242,"name":"Render Studio","impact":132},{"pid":4243,"name":"Browser","impact":46},{"pid":4244,"name":"backupd","impact":24}]}"#.utf8)
        default:
            if endpoint.hasPrefix("/telemetry") { return Data(#"{"calibration":{"phase":"Idle"}}"#.utf8) }
            return Data("{}".utf8)
        }
    }
    func rawRequest(_ endpoint: String, method: String, body: Data?) async throws -> Data { writes.append(endpoint); throw Refused() }
}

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
                                 batteryReader: { fixed }, now: { now }, dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")),
                                 socSampler: FixtureSoCSampler())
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
        model.popoverShown = true
        try? await Task.sleep(nanoseconds: 400_000_000)

        // Focused evidence in a chosen copy language: docs/states/narrow loops set their own
        // language per iteration, but a single-surface render otherwise follows the system
        // language (relay7 R7-4).
        if let language = ProcessInfo.processInfo.environment["RENDER_LANG"] { CopyText.setPreference(language) }

        // Focused measured-value evidence: Voltage/Amperage are absent. Battery current, voltage
        // and power must be unavailable rather than fabricated zeros, while adapter/system telemetry
        // that was reported remains visible. This fixture never contacts the helper.
        if only == ["missingpower"] {
            var missingPower = fixed
            missingPower.voltage = 0
            missingPower.currentAmps = nil
            missingPower.watts = 0
            model.battery = missingPower
            for theme in ["light", "dark"] {
                model.state.preferences.theme = theme
                let dark = theme == "dark"
                for (langSuffix, lang) in [("", "english"), ("-pt", "portuguese")] {
                    CopyText.setPreference(lang)
                    model.state.preferences.copyLanguage = lang
                    model.selectedTab = "dashboard"
                    await write(ReferenceAppView(model: model), size: CGSize(width: 920, height: 1_250), dark: dark,
                                to: out.appendingPathComponent("\(theme)-missingpower-dashboard\(langSuffix).png"))
                    await write(PopoverRoot(model: model), size: PopoverLayout.preferredSize, dark: dark,
                                to: out.appendingPathComponent("\(theme)-missingpower-popover\(langSuffix).png"))
                    let ink: NSColor = dark ? .white : NSColor(calibratedWhite: 0.04, alpha: 1)
                    let power = MetricFormatting.text("power", battery: missingPower, fahrenheit: false) ?? "—"
                    let voltage = MetricFormatting.text("voltage", battery: missingPower, fahrenheit: false) ?? "—"
                    let current = MetricFormatting.text("current", battery: missingPower, fahrenheit: false) ?? "—"
                    let rows = [MenuBarReviewRow(name: "missing operands", icon: nil, title: MenuBarLayout.attributedTitle(values: [("power", power), ("voltage", voltage), ("current", current)], menuSpacing: 5, hiddenIcons: [], color: ink, tintKey: theme + langSuffix))]
                    writeMenuBarReview(rows: rows, dark: dark, to: out.appendingPathComponent("\(theme)-missingpower-menubar\(langSuffix).png"))
                }
            }
            CopyText.setPreference("system")
            print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
            exit(0)
        }

        // Narrowest supported widths, normal and largest text: the window at its 920 pt minimum,
        // the power-flow strip at the 328/408 pt widths the native checks use, the popover.
        if only == ["narrow"] {
            for theme in ["light", "dark"] {
                model.state.preferences.theme = theme
                let dark = theme == "dark"
                for (suffix, size) in [("", DynamicTypeSize.large), ("-xxxl", DynamicTypeSize.accessibility5)] {
                    for page in ["dashboard", "insights", "general", "charge", "sleep"] {
                        model.selectedTab = page
                        await write(ReferenceAppView(model: model).dynamicTypeSize(size), size: CGSize(width: 920, height: page == "dashboard" ? 1100 : 900), dark: dark,
                                    to: out.appendingPathComponent("\(theme)-\(page)-920\(suffix).png"))
                    }
                    for width in [CGFloat(328), 408] {
                        await write(Snapshots.Themed(theme: theme, accent: model.accentColor) { PowerFlowBar(model: model, tracksVisibility: false).padding(8) }.dynamicTypeSize(size),
                                    size: CGSize(width: width + 16, height: 72), dark: dark, to: out.appendingPathComponent("\(theme)-flowbar-\(Int(width))\(suffix).png"))
                    }
                    await write(PopoverRoot(model: model).dynamicTypeSize(size), size: PopoverLayout.preferredSize, dark: dark, to: out.appendingPathComponent("\(theme)-popover\(suffix).png"))
                    model.popoverEditing = true
                    await write(PopoverRoot(model: model).dynamicTypeSize(size), size: PopoverLayout.preferredSize, dark: dark, to: out.appendingPathComponent("\(theme)-popover-editing\(suffix).png"))
                    model.popoverEditing = false
                    let editorHeight: CGFloat = size == .large ? 520 : 620
                    await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                        PopoverAddSection(model: model)
                            .padding(PopoverLayout.horizontalPadding)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }.dynamicTypeSize(size), size: CGSize(width: PopoverLayout.preferredSize.width, height: editorHeight), dark: dark,
                                to: out.appendingPathComponent("\(theme)-popover-add-editor\(suffix).png"))
                }
            }
            print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
            exit(0)
        }


        // Focused Add Widget evidence: hide one ordinary grid widget so the menu is enabled,
        // then render default/accessibility text in both languages. The normal fixture has every
        // widget visible, which is useful for the disabled face but cannot prove the enabled one.
        if only == ["addmenu"] {
            model.state.preferences.hiddenWidgets = ["sleep"]
            for theme in ["light", "dark"] {
                model.state.preferences.theme = theme
                let dark = theme == "dark"
                for (langSuffix, lang) in [("", "english"), ("-pt", "portuguese")] {
                    CopyText.setPreference(lang)
                    model.state.preferences.copyLanguage = lang
                    for (suffix, size) in [("", DynamicTypeSize.large), ("-a11y5", DynamicTypeSize.accessibility5)] {
                        model.selectedTab = "dashboard"
                        await write(ReferenceAppView(model: model).dynamicTypeSize(size), size: CGSize(width: 920, height: 1100), dark: dark,
                                    to: out.appendingPathComponent("\(theme)-addmenu\(langSuffix)\(suffix).png"))
                    }
                }
            }
            CopyText.setPreference("system")
            print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
            exit(0)
        }

        // Focused measured-time evidence (relay8b R8-24): the Battery Level card in both themes,
        // both copy languages and default/accessibility-5 text. The fixture is plugged in and
        // holding, so macOS has no directional estimate while the measured card does.
        if only == ["charttime"] {
            for theme in ["light", "dark"] {
                model.state.preferences.theme = theme
                let dark = theme == "dark"
                for (langSuffix, lang) in [("", "english"), ("-pt", "portuguese")] {
                    CopyText.setPreference(lang)
                    model.state.preferences.copyLanguage = lang
                    for (suffix, size) in [("", DynamicTypeSize.large), ("-a11y5", DynamicTypeSize.accessibility5)] {
                        model.selectedTab = "dashboard"
                        let height: CGFloat = size == .large ? 560 : 1_000
                        await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                            VStack(spacing: DS.Space.l) {
                                DashboardStats(model: model)
                                TelemetryGraph(model: model, history: model.telemetry, kind: "levelGraph",
                                               endTime: TelemetryGraph.productionEndTime(model.now(), updateInterval: model.state.preferences.updateInterval))
                            }
                            .padding(DS.Space.l)
                            .frame(width: 880)
                            .dynamicTypeSize(size)
                        }, size: CGSize(width: 920, height: height), dark: dark,
                                    to: out.appendingPathComponent("\(theme)-charttime\(langSuffix)\(suffix).png"))
                    }
                }
            }
            CopyText.setPreference("system")
            print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
            exit(0)
        }

        // Fresh full-page audit matrix (relay8b): every navigation page/settings tab in both
        // themes, both copy languages, default and accessibility-5 type, plus the popover. These
        // are real hosted windows at the supported minimum width; tall viewports expose as much
        // scrollable content as possible without resizing controls differently from the app.
        if only == ["audit"] {
            let pages = ["dashboard", "insights", "charge", "magsafe", "energy", "sleep", "schedule", "shortcuts", "menubar", "popover", "appearance", "general", "features", "help"]
            let defaultWidgets = model.state.preferences.popoverWidgets
            for theme in ["light", "dark"] {
                model.state.preferences.theme = theme
                let dark = theme == "dark"
                for (langSuffix, lang) in [("", "english"), ("-pt", "portuguese")] {
                    CopyText.setPreference(lang)
                    model.state.preferences.copyLanguage = lang
                    for (suffix, size) in [("", DynamicTypeSize.large), ("-a11y5", DynamicTypeSize.accessibility5)] {
                        let height: CGFloat = size == .large ? 1_250 : 1_800
                        for page in pages {
                            model.selectedTab = page
                            await write(ReferenceAppView(model: model).dynamicTypeSize(size), size: CGSize(width: 920, height: height), dark: dark,
                                        to: out.appendingPathComponent("\(theme)-audit-\(page)\(langSuffix)\(suffix).png"))
                        }
                        model.state.preferences.popoverWidgets = defaultWidgets
                        await write(PopoverRoot(model: model).dynamicTypeSize(size), size: PopoverLayout.preferredSize, dark: dark,
                                    to: out.appendingPathComponent("\(theme)-audit-menupopover\(langSuffix)\(suffix).png"))
                        for style in ["health", "power"] {
                            model.state.preferences.popoverWidgets = PopoverPreset.find(style).widgets
                            await write(PopoverRoot(model: model).dynamicTypeSize(size), size: PopoverLayout.preferredSize, dark: dark,
                                        to: out.appendingPathComponent("\(theme)-audit-menupopover-\(style)\(langSuffix)\(suffix).png"))
                        }
                        model.state.preferences.popoverWidgets = defaultWidgets
                        await write(Snapshots.Themed(theme: theme, accent: model.accentColor) { OnboardingView(model: model).dynamicTypeSize(size) },
                                    size: CGSize(width: 620, height: size == .large ? 520 : 720), dark: dark,
                                    to: out.appendingPathComponent("\(theme)-audit-onboarding\(langSuffix)\(suffix).png"))
                    }
                // The menu-bar item itself does not use Dynamic Type, but language changes its value copy.
                // These clipped variants exercise the real glyphs, font, spacing and notch truncation path.
                var menuReading = fixed
                menuReading.percent = 72; menuReading.hardwarePercent = 71.8; menuReading.plugged = false; menuReading.physicalAdapter = false
                menuReading.charging = false; menuReading.watts = -12.5
                let percent = MetricFormatting.text("percentage", battery: menuReading, fahrenheit: false) ?? "—"
                let remaining = model.measuredTimeEstimate(snapshot: menuReading, now: now).map { BatteryTimeCalculationCopy.menuText($0) } ?? "—"
                let power = MetricFormatting.text("power", battery: menuReading, fahrenheit: false) ?? "—"
                let ink: NSColor = dark ? .white : NSColor(calibratedWhite: 0.04, alpha: 1)
                let base = StatusIcon.image(base: "leaf", badge: nil, description: "ChargeGarden menu bar fixture")
                let icon = base.map { StatusIcon.tinted($0, color: ink, key: "menubar-audit|\(theme)") }
                let rows = [
                    MenuBarReviewRow(name: "icon only", icon: icon, title: MenuBarLayout.attributedTitle(values: [], menuSpacing: 5, hiddenIcons: [], color: ink, tintKey: theme)),
                    MenuBarReviewRow(name: "percent", icon: icon, title: MenuBarLayout.attributedTitle(values: [("percentage", percent)], menuSpacing: 5, hiddenIcons: [], color: ink, tintKey: theme)),
                    MenuBarReviewRow(name: "compact", icon: nil, title: MenuBarLayout.attributedTitle(values: [("percentage", percent), ("remaining", remaining), ("power", power)], menuSpacing: 5, hiddenIcons: ["remaining", "power"], color: ink, tintKey: theme)),
                ]
                writeMenuBarReview(rows: rows, dark: dark, to: out.appendingPathComponent("\(theme)-audit-menubaritem\(langSuffix).png"))
                }
            }
            CopyText.setPreference("system")
            print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
            exit(0)
        }

        // Focused native-control evidence (relay8b): real settings surfaces in both themes,
        // both copy languages and default/accessibility-5 text. The same filenames are rendered
        // before and after control changes so the font growth is directly comparable.
        if only == ["controls"] {
            var editorTask = ScheduledTask()
            editorTask.name = "Control render"
            editorTask.action = .topUp
            editorTask.repeatRule = .weekly
            editorTask.start = now.addingTimeInterval(2 * 3600)
            editorTask.nextRun = editorTask.start
            for theme in ["light", "dark"] {
                model.state.preferences.theme = theme
                let dark = theme == "dark"
                for (langSuffix, lang) in [("", "english"), ("-pt", "portuguese")] {
                    CopyText.setPreference(lang)
                    for (suffix, size) in [("", DynamicTypeSize.large), ("-a11y5", DynamicTypeSize.accessibility5)] {
                        let height: CGFloat = size == .large ? 980 : 1420
                        let surfaces: [(String, AnyView)] = [
                            ("charge", AnyView(ChargeReferenceSettings(model: model))),
                            ("sleep", AnyView(AdvancedSleepSettings(model: model))),
                            ("appearance", AnyView(AppearanceSettings(model: model))),
                            ("energy", AnyView(VStack(spacing: 20) { PowerModeWidget(model: model, forceExpanded: true); EnergyOptions(model: model) })),
                            ("schedule", AnyView(ScheduleEditor(task: editorTask, highPower: true) { _ in }))
                        ]
                        for (name, surface) in surfaces {
                            await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                                surface
                                    .dsFont(size: DS.Font.pageSubtitleSize)
                                    .toggleStyle(SettingsSwitchStyle())
                                    .buttonStyle(PillButtonStyle())
                                    .padding(24)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                    .dynamicTypeSize(size)
                            }, size: CGSize(width: 920, height: height), dark: dark,
                                        to: out.appendingPathComponent("\(theme)-controls-\(name)\(langSuffix)\(suffix).png"))
                        }
                    }
                }
            }
            CopyText.setPreference("system")
            print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
            exit(0)
        }

        // Conditional-state evidence: notice banners, active calibration and the schedule editor
        // never appear in the baseline/page renders because the fixture has no notices, no
        // calibration and no editor sheet. Each is a real interactive surface with dynamic copy,
        // rendered here in light/dark and Portuguese for long-text review.
        if only == ["states"] {
            for theme in ["light", "dark"] {
                model.state.preferences.theme = theme
                let dark = theme == "dark"
                for (langSuffix, lang) in [("", "english"), ("-pt", "portuguese")] {
                    CopyText.setPreference(lang)
                    // 1. Over-limit notice banner in dashboard context.
                    model.launchNotice = model.overLimitNotice(percent: 84, limit: 80)
                    model.selectedTab = "dashboard"
                    await write(ReferenceAppView(model: model), size: CGSize(width: 920, height: 1100), dark: dark,
                                to: out.appendingPathComponent("\(theme)-dashboard-overlimit\(langSuffix).png"))
                    // 2. Calibration mid-discharge, hero widget in isolation.
                    model.launchNotice = nil
                    model.calibration = ["phase": "DischargeToThreshold", "paused": false]
                    await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                        CalibrationWidget(model: model).padding(DS.Space.l).frame(width: 420)
                    }, size: CGSize(width: 452, height: 260), dark: dark,
                    to: out.appendingPathComponent("\(theme)-calibration-active\(langSuffix).png"))
                    // Largest text: four step labels and their capsules must not clip or overlap.
                    await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                        CalibrationWidget(model: model).dynamicTypeSize(.accessibility1).padding(DS.Space.l).frame(width: 420)
                    }, size: CGSize(width: 452, height: 340), dark: dark,
                    to: out.appendingPathComponent("\(theme)-calibration-active-a11y\(langSuffix).png"))
                    // Error phase: the helper says Pause is unavailable; the card must explain the
                    // stop and offer only the controls the daemon allows.
                    model.calibration = ["phase": "Error", "paused": false, "canPause": false, "canCancel": true]
                    await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                        CalibrationWidget(model: model).padding(DS.Space.l).frame(width: 420)
                    }, size: CGSize(width: 452, height: 300), dark: dark,
                    to: out.appendingPathComponent("\(theme)-calibration-error\(langSuffix).png"))
                    model.calibration = ["phase": "DischargeToThreshold", "paused": false]
                    // 3. Schedule editor sheet content with a weekly catch-up task.
                    var task = ScheduledTask()
                    task.repeatRule = .weekly; task.weekdays = [2, 4, 6]; task.catchUp = true
                    await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                        ScheduleEditor(task: task, highPower: true) { _ in }
                    }, size: CGSize(width: 560, height: 720), dark: dark,
                    to: out.appendingPathComponent("\(theme)-schedule-editor\(langSuffix).png"))
                    model.calibration = [:]
                    // Schedule editor at accessibility-1: the seven weekday buttons and the form rows.
                    await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                        ScheduleEditor(task: task, highPower: true) { _ in }.dynamicTypeSize(.accessibility1)
                    }, size: CGSize(width: 560, height: 900), dark: dark,
                    to: out.appendingPathComponent("\(theme)-schedule-editor-a11y\(langSuffix).png"))
                    // Largest text: the seven weekday buttons must wrap rather than overflow.
                    await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                        ScheduleEditor(task: task, highPower: true) { _ in }.dynamicTypeSize(.accessibility5)
                    }, size: CGSize(width: 560, height: 1200), dark: dark,
                    to: out.appendingPathComponent("\(theme)-schedule-editor-a11y5\(langSuffix).png"))
                    // 4-6. Onboarding pages: welcome, survey choices with a selection, summary.
                    for page in [0, 3, 5] {
                        await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                            OnboardingView(model: model, initialStep: page)
                        }, size: CGSize(width: 560, height: 470), dark: dark,
                        to: out.appendingPathComponent("\(theme)-onboarding-\(page)\(langSuffix).png"))
                    }
                    // Onboarding at accessibility-5: the fixed 560x470 sheet must not clip the step.
                    for page in [0, 3, 5] {
                        await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                            OnboardingView(model: model, initialStep: page)
                        }.dynamicTypeSize(.accessibility5), size: CGSize(width: 560, height: 900), dark: dark,
                        to: out.appendingPathComponent("\(theme)-onboarding-a11y-\(page)\(langSuffix).png"))
                    }
                    // 7. macOS-limit conflict notice: the system caps below what ChargeGarden wants.
                    model.macOSPolicy = MacOSChargePolicy(limit: 75, reason: "manualChargeLimit")
                    await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                        NoticeBanners(model: model).padding(DS.Space.l).frame(width: 460)
                    }, size: CGSize(width: 492, height: 240), dark: dark,
                    to: out.appendingPathComponent("\(theme)-notice-macoslimit\(langSuffix).png"))
                    model.macOSPolicy = nil
                    // 8. Reconnect-cable notice: macOS calibration is overriding the limit.
                    // needsCableReconnect requires charging at or above the limit, so the
                    // fixture battery becomes a charging 82% before the banner is measured.
                    var overrideReading = fixed
                    overrideReading.percent = 82; overrideReading.hardwarePercent = 81.6
                    overrideReading.charging = true; overrideReading.watts = 21.4
                    model.battery = overrideReading
                    model.careValues["systemOverride"] = true
                    await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                        NoticeBanners(model: model).padding(DS.Space.l).frame(width: 460)
                    }, size: CGSize(width: 492, height: 240), dark: dark,
                    to: out.appendingPathComponent("\(theme)-notice-reconnect\(langSuffix).png"))
                    model.careValues["systemOverride"] = nil
                    model.battery = fixed
                    // 9. Chart inspection bar: measured sample with navigation.
                    await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                        ChartInspectionBar(valueText: "76%", detailText: "Today at 14:32", accessibilityText: "76 percent, today at 14:32", canPrevious: true, canNext: false, onPrevious: {}, onNext: {}, onEnd: {})
                            .padding(DS.Space.m).frame(width: 420)
                    }, size: CGSize(width: 444, height: 120), dark: dark,
                    to: out.appendingPathComponent("\(theme)-chart-inspection\(langSuffix).png"))
                }
            }
            CopyText.setPreference("system")
            print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
            exit(0)
        }

        // Enhancements screens (relay7): presets, health gauge, active modes and the charge ring
        // in their empty, populated and largest-text states. These widgets are normal dashboard
        // content and previously had no render that stressed long Portuguese copy. Distinct from
        // relay4's whole-matrix `enhancements` mode below, which this block used to shadow.
        if only == ["enhancements7"] {
            model.calibration = [:]
            model.careValues["systemOverride"] = nil
            for theme in ["light", "dark"] {
                model.state.preferences.theme = theme
                let dark = theme == "dark"
                for (langSuffix, lang) in [("", "english"), ("-pt", "portuguese")] {
                    CopyText.setPreference(lang)
                    await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                        ChargePresetBar(model: model, apply: { _ in }).padding(DS.Space.m).frame(width: 430)
                    }, size: CGSize(width: 462, height: 150), dark: dark,
                    to: out.appendingPathComponent("\(theme)-enh-presets\(langSuffix).png"))
                    await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                        ChargePresetBar(model: model, apply: { _ in }).dynamicTypeSize(.accessibility1).padding(DS.Space.m).frame(width: 430)
                    }, size: CGSize(width: 462, height: 300), dark: dark,
                    to: out.appendingPathComponent("\(theme)-enh-presets-a11y\(langSuffix).png"))
                    await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                        BatteryHealthGauge(model: model).padding(DS.Space.l).frame(width: 420)
                    }, size: CGSize(width: 452, height: 260), dark: dark,
                    to: out.appendingPathComponent("\(theme)-enh-health\(langSuffix).png"))
                    await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                        BatteryHealthGauge(model: model).dynamicTypeSize(.accessibility1).padding(DS.Space.l).frame(width: 420)
                    }, size: CGSize(width: 452, height: 340), dark: dark,
                    to: out.appendingPathComponent("\(theme)-enh-health-a11y\(langSuffix).png"))
                    model.battery = BatterySnapshot()
                    await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                        BatteryHealthGauge(model: model).padding(DS.Space.l).frame(width: 420)
                    }, size: CGSize(width: 452, height: 260), dark: dark,
                    to: out.appendingPathComponent("\(theme)-enh-health-empty\(langSuffix).png"))
                    model.battery = fixed
                    var modes = GardenStatus()
                    modes.heatHeld = true; modes.topUp = true; modes.paused = true; modes.ownsAdapter = true
                    model.care = modes
                    model.calibration = ["phase": "DischargeToThreshold"]
                    model.lowPowerBattery = true
                    await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                        ActiveModesStrip(model: model).padding(DS.Space.m).frame(width: 430)
                    }, size: CGSize(width: 462, height: 160), dark: dark,
                    to: out.appendingPathComponent("\(theme)-enh-active-modes\(langSuffix).png"))
                    await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                        ActiveModesStrip(model: model).dynamicTypeSize(.accessibility1).padding(DS.Space.m).frame(width: 430)
                    }, size: CGSize(width: 462, height: 360), dark: dark,
                    to: out.appendingPathComponent("\(theme)-enh-active-modes-a11y\(langSuffix).png"))
                    model.care = GardenStatus()
                    model.calibration = [:]
                    model.lowPowerBattery = false
                    await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                        HStack(spacing: 18) {
                            ChargeRing(model: model)
                            ChargeRing(model: model, size: 116, tint: model.stateHue)
                        }.padding(DS.Space.l)
                    }, size: CGSize(width: 360, height: 200), dark: dark,
                    to: out.appendingPathComponent("\(theme)-enh-charge-rings\(langSuffix).png"))
                    model.battery = BatterySnapshot()
                    await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                        ChargeRing(model: model).padding(DS.Space.l)
                    }, size: CGSize(width: 200, height: 200), dark: dark,
                    to: out.appendingPathComponent("\(theme)-enh-charge-ring-empty\(langSuffix).png"))
                    model.battery = fixed
                }
            }
            CopyText.setPreference("system")
            print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
            exit(0)
        }

        // Every settings page at accessibility-5, light, Portuguese, for the large-type sweep.
        if only == ["pagesa11y"] {
            model.state.preferences.theme = "light"
            for page in ["appearance", "schedule", "shortcuts", "help", "features", "magsafe", "popover", "general", "charge", "sleep", "energy", "menubar"] {
                model.selectedTab = page
                await write(ReferenceAppView(model: model).dynamicTypeSize(.accessibility5), size: CGSize(width: 1000, height: 1800), dark: false,
                            to: out.appendingPathComponent("\(page)-a11y.png"))
            }
            print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
            exit(0)
        }

        // Menu-bar settings page at default and accessibility-1 type, for row/chip layout review.
        if only == ["menubarpage"] {
            for theme in ["light", "dark"] {
                model.state.preferences.theme = theme
                model.selectedTab = "menubar"
                for (sizeSuffix, size) in [("", DynamicTypeSize.large), ("-a11y", DynamicTypeSize.accessibility1)] {
                    await write(ReferenceAppView(model: model).dynamicTypeSize(size), size: CGSize(width: 1000, height: 1500), dark: theme == "dark",
                                to: out.appendingPathComponent("\(theme)-menubar\(sizeSuffix).png"))
                }
            }
            print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
            exit(0)
        }

        // Populated daily history for the Insights trend and date formatting (relay7 R7-22).
        if only == ["dailydata"] {
            for age in stride(from: 14, through: 0, by: -1) {
                var reading = fixed
                reading.rawMaximumCapacity = 4400 - (14 - age) * 6
                reading.cycles = 660 + (14 - age) * 2
                model.dailyStats.record(reading, now: now.addingTimeInterval(-Double(age) * 86_400))
            }
            for theme in ["light", "dark"] {
                model.state.preferences.theme = theme
                for (langSuffix, lang) in [("", "english"), ("-pt", "portuguese")] {
                    CopyText.setPreference(lang)
                    model.selectedTab = "insights"
                    await write(ReferenceAppView(model: model), size: CGSize(width: 1000, height: 1500), dark: theme == "dark",
                                to: out.appendingPathComponent("\(theme)-insights-dailydata\(langSuffix).png"))
                    await write(ReferenceAppView(model: model).dynamicTypeSize(.accessibility5), size: CGSize(width: 1000, height: 1900), dark: theme == "dark",
                                to: out.appendingPathComponent("\(theme)-insights-dailydata-a11y\(langSuffix).png"))
                }
            }
            CopyText.setPreference("system")
            print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
            exit(0)
        }

        // Display-accessibility evidence (item 17): the system Increase Contrast and the app's
        // Reduce Transparency states. SwiftUI's accessibility environment keys are read-only, so
        // Increase Contrast renders drive the same production stroke-strengthening path through
        // the SELF_TEST-only `DS.overrideIncreaseContrast` seam; Reduce Transparency is a real
        // model preference and is toggled directly.
        if only == ["displayaccessibility"] {
            for theme in ["light", "dark"] {
                model.state.preferences.theme = theme
                let dark = theme == "dark"
                DS.overrideIncreaseContrast = true
                await write(PopoverRoot(model: model), size: PopoverLayout.preferredSize, dark: dark,
                            to: out.appendingPathComponent("\(theme)-popover-increase-contrast.png"))
                model.selectedTab = "dashboard"
                await write(ReferenceAppView(model: model), size: CGSize(width: 920, height: 1100), dark: dark,
                            to: out.appendingPathComponent("\(theme)-dashboard-increase-contrast.png"))
                model.selectedTab = "general"
                await write(ReferenceAppView(model: model), size: CGSize(width: 920, height: 900), dark: dark,
                            to: out.appendingPathComponent("\(theme)-general-increase-contrast.png"))
                DS.overrideIncreaseContrast = false
                model.state.preferences.reduceTransparency = true
                await write(ReferenceAppView(model: model), size: CGSize(width: 920, height: 900), dark: dark,
                            to: out.appendingPathComponent("\(theme)-general-reduce-transparency.png"))
                model.state.preferences.reduceTransparency = false
            }
            DS.overrideIncreaseContrast = nil
            print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
            exit(0)
        }

        // Focused before/after evidence for the Enhancements consistency and accessibility pass.
        // One contact sheet per theme/type-size: preset buttons, battery bars in every mode,
        // level bars, charge rings, the health gauge and the active-mode chips, all drawn from
        // the same deterministic fixture. `animate: false` keeps every frame identical.
        if only == ["enhancements"] {
            for theme in ["light", "dark"] {
                model.state.preferences.theme = theme
                let dark = theme == "dark"
                for (langSuffix, lang) in [("", "english"), ("-pt", "portuguese")] {
                CopyText.setPreference(lang)
                for (suffix, typeSize, height) in [("", DynamicTypeSize.large, CGFloat(1050)), ("-a11y", DynamicTypeSize.accessibility5, CGFloat(1700))] as [(String, DynamicTypeSize, CGFloat)] {
                    await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                        VStack(alignment: .leading, spacing: 18) {
                            Group {
                                Text("Charge presets — 80% selected").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                ChargePresetBar(model: model, apply: { _ in })
                            }
                            Group {
                                Text("Battery bars — charging 64%, holding 80%, discharging 45%, no reading").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                AnimatedBatteryBar(percent: 64, limit: 80, sailingLower: 75, mode: .charging, color: model.accentColor, animate: false, height: 22, compact: false)
                                AnimatedBatteryBar(percent: 80, limit: 80, sailingLower: 75, mode: .holding, color: model.accentColor, animate: false, height: 22, compact: false)
                                AnimatedBatteryBar(percent: 45, limit: 80, mode: .discharging, color: model.accentColor, animate: false, height: 22, compact: false)
                                AnimatedBatteryBar(percent: 0, limit: 80, mode: .holding, color: model.accentColor, animate: false, height: 22, compact: false, available: false, powerSourceKnown: false)
                                AnimatedBatteryBar(percent: 64, limit: 80, sailingLower: 75, mode: .charging, color: model.accentColor, animate: false, height: PopoverLayout.meterRowHeight, compact: true)
                            }
                            Group {
                                Text("Level bars — measured and unknown").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                LevelBar(fraction: 0.72, marker: 0.8, color: model.accentColor, label: "fixture")
                                LevelBar(fraction: 0, color: model.accentColor, label: "fixture unknown", unknown: true)
                            }
                            Group {
                                Text("Charge rings — hero and compact").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                HStack(spacing: 24) {
                                    ChargeRing(model: model, size: 116, tint: model.stateHue)
                                    ChargeRing(model: model)
                                }
                            }
                            Group {
                                Text("Health gauge").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                BatteryHealthGauge(model: model)
                            }
                            Group {
                                Text("Active modes").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                ActiveModesStrip(model: model)
                            }
                        }
                        .padding(20)
                        .frame(width: 560)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .dynamicTypeSize(typeSize)
                    }, size: CGSize(width: 600, height: height), dark: dark,
                                to: out.appendingPathComponent("\(theme)-enhancements\(langSuffix)\(suffix).png"))
                }
                }
                CopyText.setPreference("system")
            }
            print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
            exit(0)
        }

        // Menu-bar variant review. These are not full-screen or real status-item captures: the
        // sheet uses the same images, font, spacing and attributed-title assembly as the live item,
        // then clips that content inside simulated trailing widths. That makes narrow-menu and
        // notch-adjacent crowding reviewable without putting anything in the user's menu bar.
        if only == ["menubar"] {
            var menuReading = fixed
            menuReading.percent = 72
            menuReading.hardwarePercent = 71.8
            menuReading.plugged = false
            menuReading.physicalAdapter = false
            menuReading.charging = false
            menuReading.watts = -12.5
            let percent = MetricFormatting.text("percentage", battery: menuReading, fahrenheit: false) ?? "—"
            let remaining = model.measuredTimeEstimate(snapshot: menuReading, now: now).map { BatteryTimeCalculationCopy.menuText($0) } ?? "—"
            let power = MetricFormatting.text("power", battery: menuReading, fahrenheit: false) ?? "—"
            let variants: [(name: String, values: [(key: String, value: String)], spacing: Double, hidden: [String], mainIcon: Bool)] = [
                ("icon only", [], 5, [], true),
                ("percent", [("percentage", percent)], 5, [], true),
                ("time remaining", [("remaining", remaining)], 5, [], true),
                ("compact", [("percentage", percent), ("remaining", remaining), ("power", power)], 5, ["remaining", "power"], false),
            ]
            for theme in ["light", "dark"] {
                let dark = theme == "dark"
                let ink: NSColor = dark ? .white : NSColor(calibratedWhite: 0.04, alpha: 1)
                let base = StatusIcon.image(base: "leaf", badge: nil, description: "ChargeGarden menu bar fixture")
                let icon = base.map { StatusIcon.tinted($0, color: ink, key: "menubar-review|\(theme)") }
                let rows = variants.map { variant -> MenuBarReviewRow in
                    let title = MenuBarLayout.attributedTitle(values: variant.values, menuSpacing: variant.spacing, hiddenIcons: variant.hidden, color: ink, tintKey: theme)
                    return MenuBarReviewRow(name: variant.name, icon: variant.mainIcon ? icon : nil, title: title)
                }
                writeMenuBarReview(rows: rows, dark: dark, to: out.appendingPathComponent("\(theme)-menubar-variants.png"))
            }
            print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
            exit(0)
        }

        // Focused chart evidence: enough one-minute samples to force the bounded sampler, with
        // narrow one-sample spikes/troughs that plain striding could erase. The five cards also
        // make each metric's non-colour stroke rhythm reviewable in one image.
        if only == ["chartpeak"] {
            var dense: [TelemetryPoint] = []
            for index in 0..<1_000 {
                let t = now.addingTimeInterval(Double(index - 999) * 60)
                var percent = 58 + sin(Double(index) / 31) * 9
                if index == 317 { percent = 96 }
                if index == 731 { percent = 4 }
                var watts = 8 + sin(Double(index) / 19) * 5
                if index == 517 { watts = 38 }
                let reportedHealth = index % 173 < 160 ? 79 - Double(index) / 2_000 : nil
                let reportedCycles = index % 211 < 190 ? 676 + index / 300 : nil
                dense.append(TelemetryPoint(time: t, percent: percent,
                                            temperature: 28 + sin(Double(index) / 43) * 3,
                                            batteryWatts: watts, systemWatts: watts + 4,
                                            health: reportedHealth, cycles: reportedCycles,
                                            healthAvailable: reportedHealth != nil, cyclesAvailable: reportedCycles != nil,
                                            plugged: true))
            }
            model.telemetry.points = dense
            model.state.preferences.graphMinutes = 1_000
            for theme in ["light", "dark"] {
                model.state.preferences.theme = theme
                let dark = theme == "dark"
                await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                    VStack(spacing: 16) {
                        TelemetryGraph(model: model, history: model.telemetry, kind: "levelGraph", endTime: now)
                        TelemetryGraph(model: model, history: model.telemetry, kind: "powerGraph", endTime: now)
                        TelemetryGraph(model: model, history: model.telemetry, kind: "temperatureGraph", endTime: now)
                        TelemetryGraph(model: model, history: model.telemetry, kind: "healthGraph", endTime: now)
                        TelemetryGraph(model: model, history: model.telemetry, kind: "cyclesGraph", endTime: now)
                    }
                    .padding(18)
                }, size: CGSize(width: 620, height: 1_460), dark: dark,
                            to: out.appendingPathComponent("\(theme)-chartpeak.png"))
                await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                    VStack(spacing: 16) {
                        TelemetryGraph(model: model, history: model.telemetry, kind: "levelGraph", endTime: now)
                        TelemetryGraph(model: model, history: model.telemetry, kind: "powerGraph", endTime: now)
                        TelemetryGraph(model: model, history: model.telemetry, kind: "temperatureGraph", endTime: now)
                        TelemetryGraph(model: model, history: model.telemetry, kind: "healthGraph", endTime: now)
                        TelemetryGraph(model: model, history: model.telemetry, kind: "cyclesGraph", endTime: now)
                    }
                    .padding(18)
                }.dynamicTypeSize(.accessibility5), size: CGSize(width: 620, height: 2_100), dark: dark,
                            to: out.appendingPathComponent("\(theme)-chartpeak-a11y5.png"))
            }
            print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
            exit(0)
        }

        // Chart empty and unavailable states (relay5 R5-1): no telemetry in the window, and
        // telemetry that never reported the plotted metric. Before R5-1 these were the only chart
        // copy still hard-coded in English, so a Portuguese render showed English here.
        if only == ["emptycharts"] {
            let emptyHistory = TelemetryHistory(file: temp.appendingPathComponent("empty-\(UUID().uuidString).json"))
            let unreported = TelemetryHistory(file: temp.appendingPathComponent("unreported-\(UUID().uuidString).json"))
            unreported.points = points.map { point in
                TelemetryPoint(time: point.time, percent: point.percent, temperature: point.temperature, batteryWatts: point.batteryWatts,
                               systemWatts: point.systemWatts, health: nil, cycles: nil, healthAvailable: false, cyclesAvailable: false, plugged: point.plugged)
            }
            for theme in ["light", "dark"] {
                model.state.preferences.theme = theme
                for (langSuffix, lang) in [("", "english"), ("-pt", "portuguese")] {
                    CopyText.setPreference(lang)
                    model.state.preferences.copyLanguage = lang
                    await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                        VStack(spacing: 16) {
                            TelemetryGraph(model: model, history: emptyHistory, kind: "levelGraph", endTime: now)
                            TelemetryGraph(model: model, history: unreported, kind: "healthGraph", endTime: now)
                            TelemetryGraph(model: model, history: unreported, kind: "cyclesGraph", endTime: now)
                        }
                        .padding(18)
                    }, size: CGSize(width: 620, height: 640), dark: theme == "dark",
                                to: out.appendingPathComponent("\(theme)-emptycharts\(langSuffix).png"))
                }
            }
            CopyText.setPreference("system")
            print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
            exit(0)
        }

        // Menu-bar item catalog with some metrics selected (relay5 R5-2): selection must be
        // visible, and long Portuguese metric names must not truncate, at default and large type.
        if only == ["menucatalog"] {
            model.state.preferences.menuItems = ["percentage", "health", "temperature", "remaining", "adapterPower", "heat"]
            for theme in ["light", "dark"] {
                model.state.preferences.theme = theme
                for (suffix, size) in [("", DynamicTypeSize.large), ("-a11y1", DynamicTypeSize.accessibility1)] {
                    await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                        ScrollView { VStack(alignment: .leading, spacing: 16) { MenuBarSettings(model: model) }.padding(18) }
                            .toggleStyle(SettingsSwitchStyle()).buttonStyle(PillButtonStyle())
                    }.dynamicTypeSize(size), size: CGSize(width: 760, height: size == .large ? 1_150 : 1_700), dark: theme == "dark",
                                to: out.appendingPathComponent("\(theme)-menucatalog\(suffix).png"))
                }
            }
            print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
            exit(0)
        }

        // Hosted-view timing (relay5 area D): offscreen NSHostingView creation, layout and draw
        // for the popover and dashboard, and the cost of one live battery update on an already
        // hosted tree. A realistic full day of history: the last hour at 5 s, the rest at the
        // one-minute compaction spacing (~2,100 points), shown in the 24 h window.
        if only == ["perf"] {
            setvbuf(stdout, nil, _IOLBF, 0)
            var day: [TelemetryPoint] = []
            var t = now.addingTimeInterval(-86_400)
            var i = 0
            while t <= now {
                let pct = 50 + 30 * sin(Double(i) / 90)
                day.append(TelemetryPoint(time: t, percent: pct, temperature: 29 + sin(Double(i) / 40), batteryWatts: 10 * sin(Double(i) / 30),
                                          systemWatts: 14 + 4 * sin(Double(i) / 17), health: 79, cycles: 676, healthAvailable: true, cyclesAvailable: true, plugged: true))
                t = t.addingTimeInterval(now.timeIntervalSince(t) > 3_600 ? 60 : 5); i += 1
            }
            model.telemetry.points = day
            model.state.preferences.graphMinutes = 1_440
            model.state.preferences.theme = "light"
            print("perf fixture points: \(day.count)")
            func median(_ values: [Double]) -> Double { let s = values.sorted(); return s[s.count / 2] }
            func host<V: View>(_ view: V, size: CGSize) -> (NSHostingView<AnyView>, NSWindow) {
                let host = NSHostingView(rootView: AnyView(view.frame(width: size.width, height: size.height)))
                host.frame = CGRect(origin: .zero, size: size)
                let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
                window.contentView = host; window.orderBack(nil)
                return (host, window)
            }
            // Main-thread cost (SwiftUI graph update + layout) is timed separately from the
            // software rasterisation `cacheDisplay` performs: in the running app Core Animation
            // draws shadows and blurs on the GPU, so only the first number is main-thread work.
            func pump() { RunLoop.current.run(mode: .default, before: Date()) }
            func layout(_ host: NSView) { pump(); host.layoutSubtreeIfNeeded() }
            func raster(_ host: NSView) {
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) { host.cacheDisplay(in: host.bounds, to: rep) }
            }
            /// Wall timings balloon whenever another process preempts the offscreen renderer (this
            /// build machine often runs several compiles at once). These closures are synchronous
            /// main-thread work, so thread CPU time is the meaningful and reproducible cost.
            func mainThreadTime() -> CFAbsoluteTime {
                var value = timespec()
                clock_gettime(CLOCK_THREAD_CPUTIME_ID, &value)
                return CFAbsoluteTime(value.tv_sec) + CFAbsoluteTime(value.tv_nsec) / 1_000_000_000
            }
            func report(_ name: String, _ values: [Double]) {
                print(String(format: "PERF %-50@ median %8.2f ms  (min %.2f, max %.2f)", name as NSString, median(values), values.min()!, values.max()!))
            }
            func cold<V: View>(_ name: String, size: CGSize, runs: Int = 7, _ make: () -> V) {
                var layoutTimes: [Double] = [], rasterTimes: [Double] = []
                for _ in 0..<runs {
                    let start = mainThreadTime()
                    let (h, w) = host(make(), size: size)
                    layout(h)
                    let mid = mainThreadTime()
                    raster(h)
                    layoutTimes.append((mid - start) * 1000); rasterTimes.append((mainThreadTime() - mid) * 1000)
                    w.orderOut(nil)
                }
                report(name + " · host+update+layout", layoutTimes)
                report(name + " · software raster", rasterTimes)
            }
            func update<V: View>(_ name: String, size: CGSize, runs: Int = 15, recordHistory: Bool = false, wattsOnly: Bool = false, _ make: () -> V) async {
                let (h, w) = host(make(), size: size)
                layout(h); raster(h)
                try? await Task.sleep(nanoseconds: 300_000_000)
                var times: [Double] = []
                for run in 0..<runs {
                    var reading = fixed
                    if wattsOnly {
                        // High-frequency reads mostly move watts while percent stays constant for many
                        // minutes. Keep the sign negative too: flipping charge/discharge every sample is
                        // a mode transition, not ordinary live jitter.
                        reading.percent = 64; reading.plugged = false; reading.physicalAdapter = false; reading.charging = false
                        reading.watts = -(6 + Double(run % 5) * 0.35)
                    } else {
                        reading.percent = 60 + run % 20; reading.watts = Double(run % 7) - 3
                    }
                    let start = mainThreadTime()
                    _ = model.recordBatterySnapshot(reading, at: now.addingTimeInterval(Double(run + 1)))
                    if recordHistory { model.telemetry.append(reading, minimumSpacing: 0) }
                    layout(h)
                    times.append((mainThreadTime() - start) * 1000)
                }
                w.orderOut(nil)
                report(name + " · update+layout", times)
            }
            // CG_PERF_FOCUS=dashupdate loops only the dashboard update, long enough to `sample`.
            if ProcessInfo.processInfo.environment["CG_PERF_FOCUS"] == "dashupdate" {
                model.selectedTab = "dashboard"
                await update("dashboard live battery update (focus loop)", size: CGSize(width: 1000, height: 1300), runs: 400) { ReferenceAppView(model: model) }
                exit(0)
            }
            // CG_PERF_FOCUS=popovercold repeats only hosted popover creation/update/layout. It omits
            // software rasterisation deliberately so a sample attributes the main-thread cost a user
            // waits for when the popover's warm hosting controller has expired.
            if ProcessInfo.processInfo.environment["CG_PERF_FOCUS"] == "popovercold" {
                var popoverColdTimes: [Double] = []
                for _ in 0..<240 {
                    // Drain each host/window before the next iteration. Without this the loop measures
                    // autorelease-pool growth rather than the repeatable cold-open cost.
                    autoreleasepool {
                        let start = mainThreadTime()
                        let (h, w) = host(PopoverRoot(model: model), size: PopoverLayout.preferredSize)
                        layout(h)
                        popoverColdTimes.append((mainThreadTime() - start) * 1000)
                        w.orderOut(nil)
                    }
                }
                report("popover cold (focus loop) · host+update+layout", popoverColdTimes)

                // Reattaching the same hosted view to a new window is the closest offscreen model of
                // production's warm-hosting-controller/cold-popover-window reopen. It separates SwiftUI
                // graph reuse from the unavoidable new window/surface cost.
                var reattachTimes: [Double] = []
                autoreleasepool {
                    let (h, w) = host(PopoverRoot(model: model), size: PopoverLayout.preferredSize)
                    layout(h)
                    w.orderOut(nil)
                    w.contentView = nil
                    for _ in 0..<120 {
                        autoreleasepool {
                            let start = mainThreadTime()
                            let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: PopoverLayout.preferredSize.width, height: PopoverLayout.preferredSize.height), styleMask: [.borderless], backing: .buffered, defer: false)
                            window.contentView = h
                            window.orderBack(nil)
                            layout(h)
                            reattachTimes.append((mainThreadTime() - start) * 1000)
                            window.orderOut(nil)
                            window.contentView = nil
                        }
                    }
                }
                report("popover warm host/cold window · attach+layout", reattachTimes)
                exit(0)
            }
            cold("popover cold", size: PopoverLayout.preferredSize) { PopoverRoot(model: model) }
            await update("popover live battery update", size: PopoverLayout.preferredSize) { PopoverRoot(model: model) }
            model.selectedTab = "dashboard"
            cold("dashboard cold (24 h)", size: CGSize(width: 1000, height: 1300)) { ReferenceAppView(model: model) }
            await update("dashboard live battery update (24 h)", size: CGSize(width: 1000, height: 1300)) { ReferenceAppView(model: model) }
            await update("dashboard live watts update (24 h)", size: CGSize(width: 1000, height: 1300), wattsOnly: true) { ReferenceAppView(model: model) }
            await update("dashboard live telemetry update (24 h)", size: CGSize(width: 1000, height: 1300), recordHistory: true) { ReferenceAppView(model: model) }
            model.selectedTab = "insights"
            cold("insights cold", size: CGSize(width: 1000, height: 1300)) { ReferenceAppView(model: model) }
            print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
            exit(0)
        }

        // Focused before/after evidence for the popover and charge-control state pass. Five
        // independent models are required: rendering one contact sheet would otherwise show the
        // same mutated model in every row. No helper write is possible through ReadOnlyHelper.
        if only == ["chargestates"] {
            func snapshot(for state: String) -> BatterySnapshot {
                var value = fixed
                switch state {
                case "charging":
                    value.percent = 64; value.hardwarePercent = 63.8; value.charging = true; value.watts = 14.8
                case "battery":
                    value.percent = 58; value.hardwarePercent = 57.7; value.plugged = false; value.physicalAdapter = false
                    value.charging = false; value.watts = -11.6; value.adapterWatts = nil; value.systemWatts = 13.4
                case "full":
                    value.percent = 100; value.hardwarePercent = 100; value.charging = false; value.watts = 0
                case "empty":
                    return BatterySnapshot()
                case "nobattery":
                    var missing = BatterySnapshot(); missing.hardwareMissing = true
                    return missing
                default:
                    value.percent = 77; value.hardwarePercent = 76.6; value.charging = false; value.watts = 0
                }
                return value
            }
            let missingHelper = ReadOnlyHelper(mode: "missing")
            let unsupportedHelper = ReadOnlyHelper(mode: "unsupported")
            let daemonErrorHelper = ReadOnlyHelper(mode: "daemonerror")
            func stateModel(_ state: String) async -> BatteryModel {
                let reading = snapshot(for: state)
                let stateURL = temp.appendingPathComponent("state-\(state)-\(UUID().uuidString).json")
                var fixtureNow = state == "telemetry" ? now.addingTimeInterval(-1_800) : now
                let failTelemetry = RenderFixtureFlag()
                let backend: ChargingBackend = state == "helper" ? missingHelper : state == "unsupported" ? unsupportedHelper : state == "daemonerror" ? daemonErrorHelper : helper
                let result = BatteryModel(backend: backend, store: StateStore(url: stateURL), startPolling: false,
                                          expectedHelperRelease: helper.bundled,
                                          batteryReader: { failTelemetry.value ? BatterySnapshot() : reading }, now: { fixtureNow },
                                          dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily-\(state)-\(UUID().uuidString).json")),
                                          socSampler: FixtureSoCSampler())
                result.state.preferences.onboardingCompleted = true
                result.state.preferences.restoreWindowLayout = false
                result.state.preferences.graphMinutes = 60
                await result.refresh()
                if state == "telemetry" {
                    // First a good old reading, then a failed current attempt. The retained values
                    // must be marked last-known and the failure must offer the shared retry copy.
                    fixtureNow = now
                    failTelemetry.value = true
                    _ = result.recordBatterySnapshot(BatterySnapshot(), at: now, background: false)
                }
                // Do not mark these fixtures visible: that schedules another real refresh which
                // would reconnect the fake helper and erase the synthetic unreachable state.
                if state == "full" {
                    result.config["limit"] = 100
                    result.state.preferences.target = 100
                }
                return result
            }
            let states: [(id: String, title: String)] = [
                ("charging", "Charging"),
                ("battery", "On battery"),
                ("full", "Full"),
                ("empty", "No data"),
                ("helper", "Helper missing or unreachable"),
                ("unsupported", "Unsupported firmware"),
                ("nobattery", "No battery hardware"),
                ("telemetry", "Last-known reading · refresh failed"),
                ("daemonerror", "Typed daemon error"),
                ("history", "Empty history"),
            ]
            var popoverModels: [BatteryModel] = []
            for state in states { popoverModels.append(await stateModel(state.id)) }
            // Per-state models re-sync the copy preference; apply the requested language after them.
            if let language = ProcessInfo.processInfo.environment["RENDER_LANG"] { CopyText.setPreference(language) }
            for theme in ["light", "dark"] {
                let dark = theme == "dark"
                for (langSuffix, lang) in [("", "english"), ("-pt", "portuguese")] {
                    CopyText.setPreference(lang)
                    for model in popoverModels {
                        model.state.preferences.theme = theme
                        model.state.preferences.copyLanguage = lang
                    }
                await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(Array(states.enumerated()), id: \.offset) { index, state in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(state.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                PopoverRoot(model: popoverModels[index])
                                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            }
                        }
                    }
                    .padding(18)
                }, size: CGSize(width: 380, height: CGFloat(states.count * 345 + 90)), dark: dark,
                            to: out.appendingPathComponent("\(theme)-chargestates-popover\(langSuffix).png"))
                await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(Array(states.enumerated()), id: \.offset) { index, state in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(state.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                HelperMissingBanner(model: popoverModels[index])
                                ChargeWidget(model: popoverModels[index], hero: true)
                            }
                        }
                    }
                    .padding(18)
                }, size: CGSize(width: 940, height: CGFloat(states.count * 430 + 90)), dark: dark,
                            to: out.appendingPathComponent("\(theme)-chargestates-hero\(langSuffix).png"))
                await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(Array(states.enumerated()), id: \.offset) { index, state in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(state.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                PopoverRoot(model: popoverModels[index], size: CGSize(width: 344, height: 620))
                                    .dynamicTypeSize(.accessibility1)
                                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            }
                        }
                    }
                    .padding(18)
                }, size: CGSize(width: 380, height: CGFloat(states.count * 655 + 90)), dark: dark,
                            to: out.appendingPathComponent("\(theme)-chargestates-popover-a11y\(langSuffix).png"))
                if let daemonIndex = states.firstIndex(where: { $0.id == "daemonerror" }) {
                    let daemonModel = popoverModels[daemonIndex]
                    daemonModel.selectedTab = "dashboard"
                    await write(ReferenceAppView(model: daemonModel), size: CGSize(width: 920, height: 1_180), dark: dark,
                                to: out.appendingPathComponent("\(theme)-daemonerror-dashboard\(langSuffix).png"))
                }
                }
            }
            CopyText.setPreference("system")
            let stateWrites = helper.writes + missingHelper.writes + unsupportedHelper.writes + daemonErrorHelper.writes
            print("helper writes attempted: \(stateWrites.count) \(stateWrites)")
            exit(0)
        }

        // Focused localisation evidence for persisted task-history sentences. Unlike the normal
        // matrix, this includes pseudo-locale: app-generated legacy sentences must be stretched,
        // while the user-supplied "Morning top-up" name remains unchanged.
        if only == ["l10nhistory"] {
            model.selectedTab = "schedule"
            for theme in ["light", "dark"] {
                model.state.preferences.theme = theme
                let dark = theme == "dark"
                for (langSuffix, lang) in [("", "english"), ("-pt", "portuguese"), ("-pseudo", "pseudo")] {
                    CopyText.setPreference(lang)
                    model.state.preferences.copyLanguage = lang
                    await write(ReferenceAppView(model: model), size: CGSize(width: 1000, height: 1_100), dark: dark,
                                to: out.appendingPathComponent("\(theme)-l10nhistory-schedule\(langSuffix).png"))
                }
            }
            CopyText.setPreference("system")
            print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
            exit(0)
        }

        // relay9 ui-a11y evidence: lane surfaces under Reduce Motion, Reduce Transparency,
        // Increase Contrast and their combination, in English light/dark at default and
        // accessibility-5 text. The same mode also renders the popover at every Dynamic Type size.
        // PNG count stays reviewable because each image is a contact sheet rather than one frame
        // per surface; the individual surfaces inside it are the production views.
        if only == ["uiaccessibility"] {
            CopyText.setPreference("english")
            for theme in ["light", "dark"] {
                model.state.preferences.theme = theme
                let dark = theme == "dark"
                await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                    PopoverDynamicTypeSheet(model: model)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }, size: CGSize(width: 1120, height: 1480), dark: dark,
                to: out.appendingPathComponent("\(theme)-popover-every-dynamic-type.png"))
                let modes: [(suffix: String, reduceMotion: Bool, reduceTransparency: Bool, increaseContrast: Bool)] = [
                    ("reduce-motion", true, false, false),
                    ("reduce-transparency", false, true, false),
                    ("increase-contrast", false, false, true),
                    ("combined", true, true, true),
                ]
                for mode in modes {
                    Motion.overrideReduceMotion = mode.reduceMotion
                    DS.overrideIncreaseContrast = mode.increaseContrast
                    model.state.preferences.reduceTransparency = mode.reduceTransparency
                    for (typeSuffix, typeSize, height) in [("default", DynamicTypeSize.large, CGFloat(1350)), ("a11y5", DynamicTypeSize.accessibility5, CGFloat(1750))] as [(String, DynamicTypeSize, CGFloat)] {
                        await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                            UIAccessibilityModeSheet(model: model, typeSize: typeSize)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                .environment(\.accessibilityReduceMotionOverride, mode.reduceMotion)
                        }, size: CGSize(width: 640, height: height), dark: dark,
                        to: out.appendingPathComponent("\(theme)-uiaccessibility-\(mode.suffix)-\(typeSuffix).png"))
                    }
                }
                Motion.overrideReduceMotion = nil
                DS.overrideIncreaseContrast = nil
                model.state.preferences.reduceTransparency = false
            }
            CopyText.setPreference("system")
            print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
            exit(0)
        }

        // Focused evidence for settings search's exact-control jump. These are interaction-state
        // captures, not part of the standard visual matrix: the target is set before hosting, the
        // offscreen window is given time for ScrollViewReader to consume it, and the captured page
        // should be scrolled so the requested control is centred rather than merely selected.
        if only == ["searchjump"] {
            model.state.preferences.theme = "light"
            model.selectedTab = "charge"
            model.settingsSearchTarget = SettingsSearchTarget(id: "calibration", page: "charge")
            await write(ReferenceAppView(model: model), size: CGSize(width: 1000, height: 900), dark: false,
                        to: out.appendingPathComponent("light-searchjump-calibration.png"))
            model.selectedTab = "general"
            model.settingsSearchTarget = SettingsSearchTarget(id: "notifications", page: "general")
            await write(ReferenceAppView(model: model), size: CGSize(width: 1000, height: 900), dark: false,
                        to: out.appendingPathComponent("light-searchjump-notifications.png"))
            print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
            exit(0)
        }

        // Same file names and sizes as `ChargeGarden --snapshots`, but from synthetic data.
        if only == ["docs"] {
            for theme in ["light", "dark"] {
                model.state.preferences.theme = theme
                let dark = theme == "dark"
                // Both copy languages, like the states and narrow passes: an english-only sweep of the
                // docs pages is what let the weekday-symbol and axis-locale defects ship unnoticed.
                for (langSuffix, lang) in [("", "english"), ("-pt", "portuguese")] {
                    CopyText.setPreference(lang)
                    for page in Snapshots.pages {
                        model.selectedTab = page
                        await write(ReferenceAppView(model: model), size: CGSize(width: 1000, height: 1500), dark: dark, to: out.appendingPathComponent("\(theme)-page-\(page)\(langSuffix).png"))
                    }
                    await write(PopoverRoot(model: model), size: PopoverLayout.preferredSize, dark: dark, to: out.appendingPathComponent("\(theme)-popover\(langSuffix).png"))
                    model.popoverEditing = true
                    await write(PopoverRoot(model: model), size: PopoverLayout.preferredSize, dark: dark, to: out.appendingPathComponent("\(theme)-popover-editing\(langSuffix).png"))
                    model.popoverEditing = false
                    await write(Snapshots.Themed(theme: theme, accent: model.accentColor) { OnboardingView(model: model) }, size: CGSize(width: 560, height: 470), dark: dark,
                                to: out.appendingPathComponent("\(theme)-onboarding\(langSuffix).png"))
                }
                CopyText.setPreference("system")
            }
            await write(Snapshots.IconSheet(), size: CGSize(width: 520, height: 150), dark: false, to: out.appendingPathComponent("status-icons.png"))
            print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
            exit(0)
        }

        for theme in ["light", "dark"] {
            model.state.preferences.theme = theme
            let dark = theme == "dark"
            for page in ["dashboard", "insights", "charge", "energy", "sleep", "schedule", "shortcuts", "general", "appearance", "menubar", "popover", "magsafe", "features", "help"] {
                guard only == nil || only!.contains(page) else { continue }
                model.selectedTab = page
                // `tall` in the page list renders whole settings pages for review (relay5), not
                // just the first 900 pt the docs set shows.
                let tall = only?.contains("tall") == true
                await write(ReferenceAppView(model: model), size: CGSize(width: 1000, height: tall ? 2600 : page == "dashboard" ? 1300 : 900), dark: dark,
                            to: out.appendingPathComponent("\(theme)-\(page).png"))
            }
            if only == nil || only!.contains("window") {
                model.selectedTab = "dashboard"
                await write(ReferenceAppView(model: model), size: CGSize(width: 1000, height: 810), dark: dark, to: out.appendingPathComponent("\(theme)-window.png"))
            }
            if only == nil || only!.contains("popover") {
                await write(PopoverRoot(model: model), size: PopoverLayout.preferredSize, dark: dark, to: out.appendingPathComponent("\(theme)-popover-view.png"))
                await write(PopoverRoot(model: model, size: CGSize(width: PopoverLayout.preferredSize.width, height: 620)), size: CGSize(width: PopoverLayout.preferredSize.width, height: 620), dark: dark, to: out.appendingPathComponent("\(theme)-popover-tall.png"))
            }
        }
        print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
        exit(0)
    }

    struct MenuBarReviewRow {
        let name: String
        let icon: NSImage?
        let title: NSAttributedString
    }

    /// Draw the exact menu-bar content into three clipping boxes. The notch column shows the
    /// camera housing at the left edge of the available trailing strip; it is an explicit layout
    /// simulation, not a claim about undocumented menu-bar internals.
    static func writeMenuBarReview(rows: [MenuBarReviewRow], dark: Bool, to url: URL) {
        let size = CGSize(width: 980, height: 88 + rows.count * 62)
        let image = NSImage(size: size, flipped: true) { rect in
            (dark ? NSColor(calibratedWhite: 0.09, alpha: 1) : NSColor(calibratedWhite: 0.94, alpha: 1)).setFill()
            rect.fill()
            let ink: NSColor = dark ? .white : NSColor(calibratedWhite: 0.04, alpha: 1)
            let secondary: NSColor = dark ? NSColor(calibratedWhite: 0.72, alpha: 1) : NSColor(calibratedWhite: 0.34, alpha: 1)
            let labelFont = NSFont.systemFont(ofSize: 11, weight: .medium)
            let headerFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
            func text(_ value: String, at point: NSPoint, color: NSColor = secondary, font: NSFont = labelFont) {
                NSAttributedString(string: value, attributes: [.font: font, .foregroundColor: color]).draw(at: point)
            }
            text("Menu-bar variants clipped to simulated trailing widths — exact ChargeGarden glyphs, font and spacing", at: NSPoint(x: 18, y: 14), color: ink, font: headerFont)
            let columns: [(name: String, width: CGFloat, notch: Bool)] = [
                ("narrow · 160 pt", 160, false),
                ("notch side · 220 pt", 220, true),
                ("wide · 360 pt", 360, false),
            ]
            var xPositions: [CGFloat] = []
            var x: CGFloat = 150
            for column in columns {
                xPositions.append(x)
                text(column.name, at: NSPoint(x: x, y: 38), color: ink, font: headerFont)
                x += column.width + 25
            }
            for (rowIndex, row) in rows.enumerated() {
                let y = 64 + CGFloat(rowIndex) * 62
                text(row.name, at: NSPoint(x: 18, y: y + 8), color: ink, font: headerFont)
                for (columnIndex, column) in columns.enumerated() {
                    let cell = NSRect(x: xPositions[columnIndex], y: y, width: column.width, height: 26)
                    (dark ? NSColor(calibratedWhite: 0.18, alpha: 1) : NSColor(calibratedWhite: 0.86, alpha: 1)).setFill()
                    NSBezierPath(roundedRect: cell, xRadius: 4, yRadius: 4).fill()
                    if column.notch {
                        NSColor.black.setFill()
                        NSBezierPath(roundedRect: NSRect(x: cell.minX, y: cell.minY, width: 28, height: 26), xRadius: 6, yRadius: 6).fill()
                    }
                    NSGraphicsContext.saveGraphicsState()
                    NSBezierPath(rect: cell).addClip()
                    let iconSize = row.icon?.size ?? .zero
                    let titleSize = row.title.size()
                    let gap: CGFloat = iconSize.width > 0 && titleSize.width > 0 ? MenuBarLayout.imageTitleGap : 0
                    let contentWidth = MenuBarLayout.horizontalPadding + iconSize.width + gap + titleSize.width
                    var cursor = cell.maxX - contentWidth + MenuBarLayout.horizontalPadding / 2
                    if let icon = row.icon {
                        let iconHeight = min(iconSize.height, 18)
                        icon.draw(in: NSRect(x: cursor, y: cell.midY - iconHeight / 2, width: iconSize.width, height: iconHeight))
                        cursor += iconSize.width + gap
                    }
                    row.title.draw(at: NSPoint(x: cursor, y: cell.midY - titleSize.height / 2))
                    NSGraphicsContext.restoreGraphicsState()
                    (contentWidth <= column.width ? secondary : NSColor.systemRed).setStroke()
                    NSBezierPath(roundedRect: cell, xRadius: 4, yRadius: 4).stroke()
                    text(String(format: "content %.0f pt", contentWidth), at: NSPoint(x: cell.minX, y: cell.maxY + 7), color: contentWidth <= column.width ? secondary : .systemRed)
                }
            }
            return true
        }
        if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
    }

    @MainActor static func write<V: View>(_ view: V, size: CGSize, dark: Bool, to url: URL) async {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host; window.orderBack(nil)
        host.layoutSubtreeIfNeeded()
        // Enter animations (the health gauge fill spring, response 0.45 s) must fully settle
        // before the capture, or the frame catches a load-dependent mid-animation position.
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        host.layoutSubtreeIfNeeded()
        if let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
        window.orderOut(nil)
    }
}

private func uiTypeSizeLabel(_ size: DynamicTypeSize) -> String {
    switch size {
    case .xSmall: return "xSmall"
    case .small: return "small"
    case .medium: return "medium"
    case .large: return "large"
    case .xLarge: return "xLarge"
    case .xxLarge: return "xxLarge"
    case .xxxLarge: return "xxxLarge"
    case .accessibility1: return "accessibility1"
    case .accessibility2: return "accessibility2"
    case .accessibility3: return "accessibility3"
    case .accessibility4: return "accessibility4"
    case .accessibility5: return "accessibility5"
    @unknown default: return "unknown"
    }
}

/// Twelve real popovers in one capture: every Dynamic Type size at the popover's fixed size.
/// Clipping visible here is therefore product clipping, not a renderer scaling artefact.
private struct PopoverDynamicTypeSheet: View {
    @ObservedObject var model: BatteryModel
    private let sizes = DynamicTypeSize.allCases
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(0..<4, id: \.self) { row in
                HStack(alignment: .top, spacing: 12) {
                    ForEach(0..<3, id: \.self) { column in
                        let index = row * 3 + column
                        if index < sizes.count {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(uiTypeSizeLabel(sizes[index])).font(.caption2).foregroundStyle(.secondary)
                                PopoverRoot(model: model)
                                    .dynamicTypeSize(sizes[index])
                                    .overlay(Rectangle().stroke(Color.secondary.opacity(0.25), lineWidth: 0.5))
                            }
                        }
                    }
                }
            }
        }
        .padding(12)
    }
}

/// Contact sheet of the lane's interactive surfaces. The renderer applies accessibility-mode
/// overrides outside this view; the views inside are unchanged production views.
private struct UIAccessibilityModeSheet: View {
    @ObservedObject var model: BatteryModel
    var typeSize: DynamicTypeSize
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ChargeWidget(model: model)
                .frame(width: 560, alignment: .leading)
            EnergyWidget(model: model)
                .frame(width: 560, alignment: .leading)
            PowerFlowView(model: model, tracksVisibility: false, initialDetails: true)
                .frame(width: 560, alignment: .leading)
            OnboardingView(model: model, initialStep: 0)
        }
        .padding(20)
        .dynamicTypeSize(typeSize)
    }
}

/// Deterministic stand-in for the IOReport sampler: offscreen renders must not read the host's
/// live silicon power counters, or the power-flow strip changes between identical runs.
private final class FixtureSoCSampler: SoCPowerSampler, @unchecked Sendable {
    override func sample(now: Date = Date()) -> SoCPower? {
        SoCPower(cpu: 2.4, gpu: 0.7, neuralEngine: 0, memory: 0.9, display: 0.4, media: 0.1, other: 0.3)
    }
}

/// Sendable mutable fixture flag for deterministic renderer state transitions. Only the
/// offscreen fixture writes it before rendering; production code never sees this type.
private final class RenderFixtureFlag: @unchecked Sendable {
    var value = false
}
