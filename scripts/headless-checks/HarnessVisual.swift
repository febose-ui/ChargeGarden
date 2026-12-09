import Foundation
import SwiftUI
import AppKit

@MainActor func accessibleText() {
    expect(StatTile.spokenValue(value: "2.0 h", detail: nil) == "2.0 hours", "tile: hours spoken in words")
    expect(StatTile.spokenValue(value: "—", detail: "676 cycles") == "not available, 676 cycles", "tile: a dash is spoken as not available")
    expect(FlowNode.spokenValue(value: "25.6 W", active: true) == "25.6 watts", "flow node: watts spoken in words")
    expect(FlowNode.spokenValue(value: "+0.0 W", active: false) == "+0.0 watts, idle", "flow node: idle is said, not only greyed")
    expect(FlowNode.spokenValue(value: "—", active: false) == "not measured, idle", "flow node: no reading is not measured")
}

func contrastProperties() {
    typealias RGB = Contrast.RGB
    let accents: [Color] = [.cyan, .orange, .purple, Color(red: 0.54, green: 0.85, blue: 0.61),
                            // Battery-health grade colours (EnhancementsHealth): the "good" green is
                            // lighter than any accent and the worst case for coloured card text.
                            Color(red: 0.55, green: 0.85, blue: 0.45), .green, .red]
    let colors = Hue.all + accents
    let contexts: [Color?] = [nil] + Hue.all
    var worst: [String: Double] = [:]
    func check(_ what: String, _ a: RGB, _ b: RGB, _ minimum: Double) {
        let ratio = Contrast.ratio(a, b)
        worst[what] = min(worst[what] ?? .infinity, ratio)
        if ratio < minimum - 0.005 { expect(false, String(format: "contrast: %@ is %.2f:1, needs %.1f:1", what, ratio, minimum)) }
    }
    for dark in [false, true] {
        let mode = dark ? "dark" : "light"
        for (index, color) in colors.enumerated() {
            let tile = Contrast.tile(color)
            check("\(mode) symbol tile top", RGB(tile.ink), RGB(tile.top), Contrast.graphic)
            check("\(mode) symbol tile bottom", RGB(tile.ink), RGB(tile.bottom), Contrast.graphic)
            let solid = Contrast.solid(RGB(color), minimum: Contrast.text)
            check("\(mode) prominent pill / chip top", solid.ink, solid.fill, Contrast.text)
            check("\(mode) prominent pill / chip bottom", solid.ink, RGB(Hue.deep(solid.fill.color)), Contrast.text)
            for context in contexts {
                let pill = Contrast.tinted(color, alpha: Contrast.pillAlpha, context: context, dark: dark)
                check("\(mode) tinted pill text", Contrast.ink(color, on: pill, dark: dark), pill, Contrast.text)
                let tileBackground = Contrast.tinted(color, alpha: Contrast.tileAlpha, context: context, dark: dark)
                check("\(mode) stat tile label", Contrast.ink(color, on: tileBackground, dark: dark), tileBackground, Contrast.text)
                check("\(mode) stat tile detail", Contrast.muted(on: tileBackground, dark: dark), tileBackground, Contrast.text)
            }
            let card = Contrast.cardBackground(hue: index < Hue.all.count ? color : nil, dark: dark)
            check("\(mode) section label on card", Contrast.muted(on: card, dark: dark), card, Contrast.text)
            // Small coloured status text on a plain card (the macOS-policy caption and watts pill
            // readouts): the ink path must hold 4.5:1 even for the light green accent.
            let plainCard = Contrast.card(dark: dark)
            check("\(mode) accent status text on card", Contrast.ink(color, on: plainCard, dark: dark), plainCard, Contrast.text)
            check("\(mode) bar or progress fill on card", Contrast.readable(RGB(color), on: card, minimum: Contrast.graphic, dark: dark), card, Contrast.graphic)
        }
        let window = Contrast.window(dark: dark)
        check("\(mode) section label on window", Contrast.muted(on: window, dark: dark), window, Contrast.text)
        // The flow strip is a power-to-adapter gradient over the window; check both ends.
        for strip in [Contrast.flowStrip(dark: dark), RGB(Hue.adapter).over(window, alpha: 0.08)] {
            for node in [Hue.adapter, Hue.charge, Hue.heat, Hue.time] {
                check("\(mode) flow node title", Contrast.ink(node, on: Contrast.flowStrip(dark: dark), dark: dark), strip, Contrast.text)
            }
            check("\(mode) flow node idle text", Contrast.muted(on: Contrast.flowStrip(dark: dark), dark: dark), strip, Contrast.text)
        }
    }
    // Any colour at all: the helpers always reach their target.
    var rng = SplitMix64(state: 0xC0_47_2A57)
    for trial in 0..<4000 {
        let color = RGB(r: rng.double(), g: rng.double(), b: rng.double())
        let background = RGB(r: rng.double(), g: rng.double(), b: rng.double())
        let dark = background.luminance < 0.18
        let solid = Contrast.solid(color, minimum: Contrast.text)
        expect(Contrast.ratio(solid.ink, solid.fill) >= Contrast.text - 0.005, "contrast fuzz \(trial): solid fill and ink")
        let readable = Contrast.readable(color, on: background, minimum: Contrast.text, dark: dark)
        let reachable = max(Contrast.ratio(.white, background), Contrast.ratio(.black, background)) >= Contrast.text
        expect(!reachable || Contrast.ratio(readable, background) >= Contrast.text - 0.005 || Contrast.ratio(dark ? .white : .black, background) < Contrast.text,
               "contrast fuzz \(trial): readable text reaches 4.5:1 when the background allows it")
    }
    let summary = worst.sorted { $0.key < $1.key }.map { String(format: "%@ %.2f", $0.key, $0.value) }.joined(separator: "; ")
    print("Contrast minimums: " + summary)
}

/// Enhancements contrast contracts: the exact production badge/scrim/bar colour logic,
/// not a parallel copy. Numbers before the item-12 pass: selected preset badge white-on-fill
/// 1.74–2.32:1 at the gradient top, unselected hue-on-tint 1.58–2.72:1 in light mode, battery
/// inline white on amber scrim 4.09:1, level-bar fill 1.48–2.64:1 on light cards.
func enhancementContrastChecks() {
    typealias RGB = Contrast.RGB
    for preset in ChargePreset.allCases {
        let badge = ChargePresetBadge.selected(preset.color)
        let top = RGB(badge.fill), bottom = RGB(Hue.deep(badge.fill)), ink = RGB(badge.ink)
        expect(Contrast.ratio(ink, top) >= Contrast.graphic - 0.005 && Contrast.ratio(ink, bottom) >= Contrast.graphic - 0.005,
               "preset \(preset.target)% selected badge: ink reads at both gradient stops")
        for dark in [false, true] {
            let tint = RGB(preset.color).over(Contrast.card(dark: dark), alpha: 0.16)
            let icon = RGB(ChargePresetBadge.unselectedIcon(preset.color, dark: dark))
            expect(Contrast.ratio(icon, tint) >= Contrast.graphic - 0.005,
                   "preset \(preset.target)% unselected badge: icon reads on its tint (dark \(dark))")
        }
    }
    // The battery-bar inline value is small bold text over the liquid fill: the adaptive scrim
    // must put white at 4.5:1 for the real fills and for arbitrary user accents.
    for fill in [Hue.power, Hue.charge, Hue.adapter, .orange, .yellow, .green] {
        let alpha = Contrast.scrimAlpha(on: RGB(fill))
        let scrimmed = RGB(fill).mixed(with: .black, alpha)
        expect(Contrast.ratio(.white, scrimmed) >= Contrast.text - 0.005,
               "battery bar scrim: white inline text reaches 4.5:1 over fill")
    }
    var rng = SplitMix64(state: 0xBAA7E31)
    for trial in 0..<500 {
        let fill = RGB(r: rng.double(), g: rng.double(), b: rng.double())
        let alpha = Contrast.scrimAlpha(on: fill)
        let scrimmed = fill.mixed(with: .black, alpha)
        expect(Contrast.ratio(.white, scrimmed) >= Contrast.text - 0.005,
               "battery bar scrim fuzz \(trial): arbitrary fill reaches 4.5:1")
    }
    // LevelBar uses Contrast.readable at full opacity: pin the light-card worst accents the
    // energy rows can carry.
    for color in [Color(red: 0.54, green: 0.85, blue: 0.61), .cyan, .orange, .purple, .yellow] {
        for dark in [false, true] {
            let card = Contrast.card(dark: dark)
            let fill = Contrast.readable(RGB(color), on: card, minimum: Contrast.graphic, dark: dark)
            expect(Contrast.ratio(fill, card) >= Contrast.graphic - 0.005,
                   "level bar fill reads against the card (dark \(dark))")
        }
    }
}

func chartAccessibilitySummaryChecks() {
    let t0 = Date(timeIntervalSinceReferenceDate: 786_000_000)
    let empty = TelemetryChart.accessibilitySummary(segments: [], title: "Battery Level")
    expect(empty == "Battery Level: no measured samples.", "chart accessibility summary names an empty chart")
    let enUS = Locale(identifier: "en_US")
    let one = TelemetryChart.accessibilitySummary(segments: [[ChartSample(time: t0, value: 75), ChartSample(time: t0.addingTimeInterval(60), value: 80)]], title: "Battery Level", valueText: { DisplayFormat.decimal($0, digits: 1, locale: enUS) })
    expect(one.contains("2 measured samples"), "chart accessibility summary counts samples")
    expect(one.contains("75.0 to 80.0"), "chart accessibility summary gives the measured value range")
    expect(one.contains("one continuous run"), "chart accessibility summary describes continuous data")
    let german = TelemetryChart.accessibilitySummary(segments: [[ChartSample(time: t0, value: 75.5)]], title: "Battery Temperature", valueText: { DisplayFormat.temperature($0, fahrenheit: false, locale: Locale(identifier: "de_DE")) })
    expect(german.contains("75,5 °C"), "chart accessibility summary carries localized units")
    let split = TelemetryChart.accessibilitySummary(segments: [[ChartSample(time: t0, value: 75)], [ChartSample(time: t0.addingTimeInterval(600), value: 80)]], title: "Battery Level")
    expect(split.contains("2 separated runs"), "chart accessibility summary exposes a visible gap")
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
