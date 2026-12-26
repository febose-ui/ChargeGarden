import Foundation
import SwiftUI
import AppKit

/// Relay8c C1: concrete UI-deslop regressions found in the full-page audit. These are structural
/// checks of the exact layout/copy mechanisms; the paired offscreen renders are the visual evidence.
func uiDeslopRegression() {
    let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("NativeApp")
    func source(_ name: String) -> String {
        (try? String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)) ?? ""
    }
    let tiles = source("LayoutPrimitives.swift")
    expect(tiles.contains("GridItem(.adaptive") == false, "deslop: StatTile itself stays grid-agnostic")
    expect(tiles.contains("fixedSize(horizontal: false, vertical: true)"),
           "deslop: stat-tile translated labels and details wrap instead of truncating")
    let hero = source("WidgetHero.swift")
    expect(hero.contains("GridItem(.adaptive(minimum: Self.minimumTileWidth(for: dynamicTypeSize))"),
           "deslop: dashboard stats use adaptive width rather than a fixed five-column row")
    let charge = source("WidgetCharge.swift")
    let sideBySide = HeroControlsLayout.columns(width: 644, limitWidth: 300, presetWidth: 320, spacing: 24)
    expect(charge.contains("HeroControlsLayout {") && sideBySide.map { $0.presets >= 320 && $0.limit >= 300 } == true
           && HeroControlsLayout.columns(width: 643, limitWidth: 300, presetWidth: 320, spacing: 24) == nil,
           "deslop: the hero preset column claims enough width or moves below the slider")
    let features = source("FeatureDirectory.swift")
    expect(features.contains("if status != AppText.FeatureDirectory.available"),
           "deslop: Feature Finder only shows availability when it is an exception")
    expect(features.contains("if index < matches.count - 1 { Divider() }"),
           "deslop: Feature Finder does not draw a trailing divider after its final row")
    let power = source("WidgetPowerMode.swift")
    expect(power.contains("AppText.WidgetPowerMode.lowPowerModePolicy"),
           "deslop: the Low Power Mode picker no longer repeats its card title")
    let settings = source("SettingsGeneral.swift")
    expect(settings.contains("AppText.ReferenceLayout.openDashboardLayoutEditor") && settings.contains("model.dashboardLayoutEditing = true"),
           "deslop: the Dashboard Layout settings card opens the real editor")
    let widgets = source("WidgetsCore.swift")
    expect(!widgets.contains("@State private var editing") && widgets.contains("model.dashboardLayoutEditing.toggle()"),
           "deslop: dashboard layout editing is shared with the settings action")
}

/// Relay7 R7-23: chart y-axis policy. A zero-based area chart flattened the capacity trend;
/// level stays 0–100, power keeps zero, and capacity/cycles/temperature use a padded data range.
func chartScaleChecks() {
    let data = TelemetryChart.paddedValueDomain([4300, 4400], includesZero: false)
    expect(data != nil && data!.lowerBound < 4300 && data!.upperBound > 4400, "chart scale: a padded data range contains every value")
    let zero = TelemetryChart.paddedValueDomain([4300, 4400], includesZero: true)
    expect(zero?.lowerBound == 0, "chart scale: a zero-inclusive range keeps the zero baseline")
    let constant = TelemetryChart.paddedValueDomain([100], includesZero: false)
    expect(constant != nil && constant!.lowerBound < 100 && constant!.upperBound > 100, "chart scale: a constant run gets a finite non-empty axis")
    expect(TelemetryChart.paddedValueDomain([], includesZero: false) == nil, "chart scale: no values means no fixed domain")
    expect(TelemetryChart.paddedValueDomain([.nan, .infinity], includesZero: false) == nil, "chart scale: non-finite values are ignored")
    let points = [TelemetryPoint(percent: 50, batteryWatts: 0, health: 4300, cycles: 660),
                  TelemetryPoint(percent: 55, batteryWatts: 0, health: 4400, cycles: 690)]
    expect(TelemetryGraph.yDomain(kind: "levelGraph", points: points, value: { $0.health }) == 0...100, "chart scale: level is always 0–100")
    expect(TelemetryGraph.yDomain(kind: "powerGraph", points: points, value: { $0.batteryWatts }) == nil, "chart scale: power keeps the default zero-inclusive axis")
    let health = TelemetryGraph.yDomain(kind: "healthGraph", points: points, value: { $0.health })
    expect(health != nil && health!.lowerBound < 4300 && health!.upperBound > 4400, "chart scale: health uses the padded data range")
    let cycles = TelemetryGraph.yDomain(kind: "cyclesGraph", points: points, value: { $0.cycles.map(Double.init) })
    expect(cycles != nil && cycles!.lowerBound < 660 && cycles!.upperBound > 690, "chart scale: cycles uses the padded data range")
    // R7-45: the chart is used with `.equatable()`; a text-size change must invalidate it so the
    // plot height and axis labels re-layout instead of being skipped as unchanged.
    let sample = [ChartSample(time: Date(timeIntervalSinceReferenceDate: 790_000_000), value: 50)]
    let normal = TelemetryChart(samples: sample, title: "Battery", color: .green)
    let large = TelemetryChart(samples: sample, title: "Battery", color: .green, typeSize: .accessibility5)
    let same = TelemetryChart(samples: sample, title: "Battery", color: .green)
    expect(normal != large, "chart equality: a Dynamic Type change invalidates the chart")
    expect(normal == same, "chart equality: identical inputs and type size remain equal")
    expect(TelemetryChart.areaVisible(for: 4300...4400) == false && TelemetryChart.areaVisible(for: nil) && TelemetryChart.areaVisible(for: 0...100),
           "chart area: padded ranges are line-only; zero-based ranges keep the fill")
    let padded = TelemetryChart(samples: sample, title: "Battery", color: .green, yDomain: 4300...4400)
    let unpadded = TelemetryChart(samples: sample, title: "Battery", color: .green)
    expect(padded != unpadded, "chart equality: a y-domain change invalidates the chart")
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("NativeApp")
    let graphSource = (try? String(contentsOf: root.appendingPathComponent("WidgetsChartsGraph.swift"), encoding: .utf8)) ?? ""
    let insightsSource = (try? String(contentsOf: root.appendingPathComponent("Insights.swift"), encoding: .utf8)) ?? ""
    expect(graphSource.contains("yDomain: Self.yDomain(kind: kind, points: points, value: value)") && insightsSource.contains("yDomain: TelemetryChart.paddedValueDomain("),
           "chart scale: both chart call sites pass their computed y domain")
}

func contentStateSelection() {
    expect(EnergyWidget.contentState(gardenReady: false, helperCurrent: false, energyError: "", rowsEmpty: true) == .unavailable("Install the helper to measure energy usage."),
           "energy: missing helper is an unavailable state")
    expect(EnergyWidget.contentState(gardenReady: true, helperCurrent: false, energyError: "", rowsEmpty: true) == .unavailable("Update the helper to measure energy usage."),
           "energy: outdated helper is an unavailable state")
    expect(EnergyWidget.contentState(gardenReady: true, helperCurrent: true, energyError: "Energy sampler unavailable", rowsEmpty: true) == .unavailable("Energy sampler unavailable"),
           "energy: sampler errors keep their precise reason")
    expect(EnergyWidget.contentState(gardenReady: true, helperCurrent: true, energyError: "", rowsEmpty: true) == .empty,
           "energy: an empty measured result is an empty state")
    expect(EnergyWidget.contentState(gardenReady: true, helperCurrent: true, energyError: "", rowsEmpty: false) == .ready,
           "energy: measured rows select the ready state")
    expect(TelemetryGraph.contentState(windowCount: 0, segmentCount: 0, field: "Battery Level")?.message == "No readings in this time range",
           "charts: no telemetry in the window is an empty state")
    expect(TelemetryGraph.contentState(windowCount: 4, segmentCount: 0, field: "Battery Health")?.message == "No Battery Health measurements in this time range",
           "charts: samples without the metric are unavailable, not charted as zero")
    expect(TelemetryGraph.contentState(windowCount: 4, segmentCount: 1, field: "Battery Health") == nil,
           "charts: at least one plotted segment selects the ready state")
}
