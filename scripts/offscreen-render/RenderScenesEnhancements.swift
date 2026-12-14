import SwiftUI
import AppKit

extension RenderContext {
    @MainActor func renderEnhancements7() async {
        // Enhancements screens (relay7): presets, health gauge, active modes and the charge ring
        // in their empty, populated and largest-text states. These widgets are normal dashboard
        // content and previously had no render that stressed long Portuguese copy. Distinct from
        // relay4's whole-matrix `enhancements` mode below, which this block used to shadow.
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

    @MainActor func renderEnhancements() async {
        // Focused before/after evidence for the Enhancements consistency and accessibility pass.
        // One contact sheet per theme/type-size: preset buttons, battery bars in every mode,
        // level bars, charge rings, the health gauge and the active-mode chips, all drawn from
        // the same deterministic fixture. `animate: false` keeps every frame identical.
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

    @MainActor func renderChartPeak() async {
        // Focused chart evidence: enough one-minute samples to force the bounded sampler, with
        // narrow one-sample spikes/troughs that plain striding could erase. The five cards also
        // make each metric's non-colour stroke rhythm reviewable in one image.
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

    @MainActor func renderEmptyCharts() async {
        // Chart empty and unavailable states (relay5 R5-1): no telemetry in the window, and
        // telemetry that never reported the plotted metric. Before R5-1 these were the only chart
        // copy still hard-coded in English, so a Portuguese render showed English here.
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
}
