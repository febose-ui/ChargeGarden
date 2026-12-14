import SwiftUI
import AppKit

extension RenderContext {
    @MainActor func renderChartAudit() async {
        // Focused before/after evidence for the charts lane. The telemetry fixture is the
        // largest legitimate UI window (24 h at one-minute cadence), with exact narrow extremes,
        // raw recording gaps and omitted health/cycle fields. The daily fixture is the legitimate
        // two-year Insights record, including unmeasured days that must remain visible gaps.
        var dense: [TelemetryPoint] = []
        dense.reserveCapacity(1_440)
        for index in 0..<1_440 {
            let minute = index - 1_439
            let t = now.addingTimeInterval(Double(minute) * 60)
            // Two raw recording holes (> 3 x the one-minute cadence) must stay holes after thinning.
            if (420..<430).contains(index) || (1_020..<1_026).contains(index) { continue }
            var percent = 58 + sin(Double(index) / 31) * 9
            if index == 317 { percent = 96 }
            if index == 731 { percent = 4 }
            var watts = 8 + sin(Double(index) / 19) * 5
            if index == 517 { watts = 38 }
            if index == 1_180 { watts = -14 }
            let reportedHealth = index % 173 < 160 ? 79 - Double(index) / 2_000 : nil
            let reportedCycles = index % 211 < 190 ? 676 + index / 300 : nil
            dense.append(TelemetryPoint(time: t, percent: percent,
                                        temperature: 28 + sin(Double(index) / 43) * 3 + (index == 880 ? 8 : 0),
                                        batteryWatts: watts, systemWatts: watts + 4,
                                        health: reportedHealth, cycles: reportedCycles,
                                        healthAvailable: reportedHealth != nil, cyclesAvailable: reportedCycles != nil,
                                        plugged: true))
        }
        model.telemetry.points = dense
        model.state.preferences.graphMinutes = 1_440

        var dailyRows: [DailyStat] = []
        dailyRows.reserveCapacity(730)
        let calendar = CopyCalendar.current
        for age in stride(from: 729, through: 0, by: -1) {
            let date = calendar.date(byAdding: .day, value: -age, to: now) ?? now
            let day = DailyStat.dayFormatter.string(from: date)
            let elapsed = 729 - age
            // Some days report no capacity. They split the capacity line rather than becoming zero.
            let measured: [DailyStat.Measurement] = elapsed % 97 == 0 || elapsed % 131 == 0 ? [.health, .cycles, .designCapacity] : DailyStat.Measurement.allCases
            let capacity = 4_650 - elapsed / 5 + Int(8 * sin(Double(elapsed) / 23))
            dailyRows.append(DailyStat(day: day, health: max(70, 92 - Double(elapsed) / 90), capacity: capacity,
                                       cycles: 210 + elapsed / 3, designCapacity: 4_800, measured: measured))
        }
        model.dailyStats.replaceEntriesForChecks(dailyRows)

        for theme in ["light", "dark"] {
            model.state.preferences.theme = theme
            let dark = theme == "dark"
            for (langSuffix, lang) in [("", "english"), ("-pt", "portuguese")] {
                CopyText.setPreference(lang)
                model.state.preferences.copyLanguage = lang
                for (typeSuffix, size) in [("", DynamicTypeSize.large), ("-a11y5", DynamicTypeSize.accessibility5)] {
                    let height: CGFloat = size == .large ? 1_500 : 2_100
                    await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                        ZStack(alignment: .top) {
                            DS.windowBackground(dark: dark)
                            ChartAuditSheet(model: model, typeSize: size, endTime: now)
                        }
                    }, size: CGSize(width: 1_320, height: height), dark: dark,
                                to: out.appendingPathComponent("\(theme)-chartaudit\(langSuffix)\(typeSuffix).png"))
                }
            }
        }
        CopyText.setPreference("system")
        print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
        exit(0)
    }
}

extension RenderContext {
    @MainActor func renderChartInspection() async {
        // Focused-inspection evidence. The exact raw sample is injected through the production
        // selection model; the surrounding ring uses the same hue/shape as the chart's keyboard
        // focus ring so the static capture records the focused state without driving input.
        let index = max(0, model.telemetry.points.count - 2)
        let selection = model.telemetry.points.indices.contains(index) ?
            ChartInspectionSelection(metric: "levelGraph", time: model.telemetry.points[index].time) : nil
        for theme in ["light", "dark"] {
            model.state.preferences.theme = theme
            let dark = theme == "dark"
            for (suffix, lang) in [("", "english"), ("-pt", "portuguese")] {
                CopyText.setPreference(lang)
                model.state.preferences.copyLanguage = lang
                await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                    ZStack(alignment: .top) {
                        DS.windowBackground(dark: dark)
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Focused keyboard sample inspection").font(.headline)
                            TelemetryGraph(model: model, history: model.telemetry, kind: "levelGraph", endTime: now, inspection: selection)
                                .frame(width: 408, alignment: .leading)
                                .overlay {
                                    RoundedRectangle(cornerRadius: DS.Radius.inset, style: .continuous)
                                        .stroke(TelemetryGraph.hue("levelGraph").opacity(0.85), lineWidth: 2)
                                        .padding(-DS.Space.xs)
                                        .allowsHitTesting(false)
                                }
                        }
                        .padding(20)
                    }
                }, size: CGSize(width: 470, height: 230), dark: dark,
                            to: out.appendingPathComponent("\(theme)-chartinspect\(suffix).png"))
            }
        }
        CopyText.setPreference("system")
        print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
        exit(0)
    }
}
