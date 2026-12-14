import SwiftUI
import AppKit

extension RenderContext {
    @MainActor func renderMissingPower() async {
        // Focused measured-value evidence: Voltage/Amperage are absent. Battery current, voltage
        // and power must be unavailable rather than fabricated zeros, while adapter/system telemetry
        // that was reported remains visible. This fixture never contacts the helper.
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

    @MainActor func renderAddMenu() async {
        // Focused Add Widget evidence: hide one ordinary grid widget so the menu is enabled,
        // then render default/accessibility text in both languages. The normal fixture has every
        // widget visible, which is useful for the disabled face but cannot prove the enabled one.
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
                                to: out.appendingPathComponent("\(theme)-addmenu\(langSuffix)\(suffix).png"),
                                ready: { host in referenceSearchFieldReady(host, typeSize: size) }, readyDescription: "settings search field reached \(size) metrics")
                }
            }
        }
        CopyText.setPreference("system")
        print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
        exit(0)
    
    }

    @MainActor func renderChartTime() async {
        // Focused measured-time evidence (relay8b R8-24): the Battery Level card in both themes,
        // both copy languages and default/accessibility-5 text. The fixture is plugged in and
        // holding, so macOS has no directional estimate while the measured card does.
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

    @MainActor func renderStates() async {
        // Conditional-state evidence: notice banners, active calibration and the schedule editor
        // never appear in the baseline/page renders because the fixture has no notices, no
        // calibration and no editor sheet. Each is a real interactive surface with dynamic copy,
        // rendered here in light/dark and Portuguese for long-text review.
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
                task.start = now.addingTimeInterval(2 * 3600)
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
                // Onboarding pages: welcome, survey choices, recommendation and summary.
                for page in 0...5 {
                    await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                        OnboardingView(model: model, initialStep: page)
                    }, size: CGSize(width: 560, height: 470), dark: dark,
                    to: out.appendingPathComponent("\(theme)-onboarding-\(page)\(langSuffix).png"))
                }
                // Onboarding at accessibility-5: the fixed 560x470 sheet must not clip the step.
                for page in 0...5 {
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

    @MainActor func renderDailyData() async {
        // Populated daily history for the Insights trend and date formatting (relay7 R7-22).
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
                            to: out.appendingPathComponent("\(theme)-insights-dailydata-a11y\(langSuffix).png"),
                            ready: { host in referenceSearchFieldReady(host, typeSize: .accessibility5) }, readyDescription: "settings search field reached accessibility-5 metrics")
            }
        }
        CopyText.setPreference("system")
        print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
        exit(0)
    
    }

    @MainActor func renderDisplayAccessibility() async {
        // Display-accessibility evidence (item 17): the system Increase Contrast and the app's
        // Reduce Transparency states. SwiftUI's accessibility environment keys are read-only, so
        // Increase Contrast renders drive the same production stroke-strengthening path through
        // the SELF_TEST-only `DS.overrideIncreaseContrast` seam; Reduce Transparency is a real
        // model preference and is toggled directly.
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

    @MainActor func renderChargeStates() async {
        // Focused before/after evidence for the popover and charge-control state pass. Five
        // independent models are required: rendering one contact sheet would otherwise show the
        // same mutated model in every row. No helper write is possible through ReadOnlyHelper.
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
                                      monotonicNow: { 0 }, socSampler: FixtureSoCSampler())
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

    @MainActor func renderL10nHistory() async {
        // Focused localisation evidence for persisted task-history sentences. Unlike the normal
        // matrix, this includes pseudo-locale: app-generated legacy sentences must be stretched,
        // while the user-supplied "Morning top-up" name remains unchanged.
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
}
