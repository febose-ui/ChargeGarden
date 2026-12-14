import Foundation
import SwiftUI
import AppKit

/// Quiet-surface visual hierarchy (relay8b): colour identifies information, but large surfaces
/// must stay neutral enough that readings and controls dominate. The exact strengths are small
/// by design; doubling them recreates the candy/muddy audit appearance in light and dark themes.
func quietSurfaceRegression() {
    expect(SurfaceTint.pageWash == 0.055 && SurfaceTint.sidebarSelection == 0.12,
           "quiet surfaces: page wash and sidebar selection keep their restrained strengths")
    expect(SurfaceTint.cardLight == 0.045 && SurfaceTint.cardDark == 0.075,
           "quiet surfaces: card colour wash stays below one-tenth opacity")
    expect(SurfaceTint.heroLight == 0.09 && SurfaceTint.heroDark == 0.14,
           "quiet surfaces: hero colour wash stays restrained")
    expect(SurfaceTint.heroDeepLight == 0.025 && SurfaceTint.heroDeepDark == 0.055 &&
           SurfaceTint.heroGlowLight == 0.15 && SurfaceTint.heroGlowDark == 0.20,
           "quiet surfaces: hero secondary and radial glows stay restrained")
    expect(Contrast.pillAlpha.light == 0.10 && Contrast.pillAlpha.dark == 0.14 &&
           Contrast.tileAlpha.light == 0.055 && Contrast.tileAlpha.dark == 0.085,
           "quiet surfaces: pill and stat-tile fills keep their reduced strengths")
    expect(SurfaceTint.heroRingGlowLight == 0.09 && SurfaceTint.heroRingGlowDark == 0.12 &&
           SurfaceTint.flowStrip == 0.055 && SurfaceTint.flowStripHover == 0.085 && SurfaceTint.flowAdapter == 0.025,
           "quiet surfaces: hero-ring glow and power-flow strip stay restrained")

    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("NativeApp")
    func source(_ name: String) -> String {
        (try? String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)) ?? ""
    }
    let cards = source("CardSurfaces.swift")
    expect(cards.contains("hue.opacity(dark ? SurfaceTint.cardDark : SurfaceTint.cardLight)"),
           "quiet surfaces: cards use the shared tint token")
    expect(cards.contains("strokeBorder(DS.hairline(dark: dark, increaseContrast: DS.increaseContrast)"),
           "quiet surfaces: empty-state wells keep a legible hairline rather than becoming flat slabs")
    let hero = source("WidgetHero.swift")
    expect(hero.contains("SurfaceTint.heroDark") && hero.contains("SurfaceTint.heroGlowLight") && !hero.contains("dark ? 0.45 : 0.32"),
           "quiet surfaces: hero backdrop uses shared tint tokens rather than hard-coded saturated washes")
    let layout = source("ReferenceLayout.swift")
    expect(layout.contains("SurfaceTint.pageWash") && layout.contains("SurfaceTint.sidebarSelection") && !layout.contains("color.opacity(0.13)"),
           "quiet surfaces: page and sidebar use shared tint tokens")
    let tiles = source("LayoutPrimitives.swift")
    expect(tiles.contains("color.opacity(dark ? 0.04 : 0.025)") && !tiles.contains("color.opacity(dark ? 0.10 : 0.06)"),
           "quiet surfaces: stat-tile gradient bottoms remain subdued")
    let contrast = source("DesignColour.swift")
    expect(contrast.contains("alpha: dark ? SurfaceTint.heroDark : SurfaceTint.heroLight"),
           "quiet surfaces: contrast model uses the real strongest hero tint")
    expect(contrast.contains("alpha: SurfaceTint.flowStripHover") && contrast.contains("flowAdapterStrip") && contrast.contains("flowNodeTextBackdrop"),
           "quiet surfaces: power-flow contrast model uses the real strip endpoint tints")
    let charge = source("WidgetCharge.swift")
    expect(charge.contains("SurfaceTint.heroRingGlowDark") && !charge.contains("model.stateHue.opacity(0.30)"),
           "quiet surfaces: hero charge ring does not restore the duplicate saturated halo")
    let flow = source("PowerFlow.swift")
    expect(flow.contains("SurfaceTint.flowStripHover") && flow.contains("SurfaceTint.flowAdapter") && !flow.contains("hovered && !reduce ? 0.20 : 0.13"),
           "quiet surfaces: power-flow strip uses shared tint tokens")
    let modes = source("EnhancementsActiveModes.swift")
    expect(modes.contains("Contrast.tinted(color, alpha: Contrast.pillAlpha") && modes.contains("strokeBorder(color.opacity") &&
           !modes.contains("Contrast.solid") && !modes.contains(".shadow("),
           "quiet surfaces: active-mode chips are tinted hairline pills rather than saturated shadowed solids")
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
        let flowTextBackdrop = Contrast.flowNodeTextBackdrop(dark: dark)
        for strip in [Contrast.flowStrip(dark: dark), Contrast.flowAdapterStrip(dark: dark)] {
            for node in [Hue.adapter, Hue.charge, Hue.heat, Hue.time] {
                check("\(mode) flow node title", Contrast.ink(node, on: flowTextBackdrop, dark: dark), strip, Contrast.text)
            }
            check("\(mode) flow node idle text", Contrast.muted(on: flowTextBackdrop, dark: dark), strip, Contrast.text)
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
    // Calibration progress (relay7): the step capsules are the value's visual encoding on the
    // cycles-tinted card, so the same readable path must hold 3:1 there for every accent.
    for color in [Color(red: 0.54, green: 0.85, blue: 0.61), .cyan, .orange, .purple] {
        for dark in [false, true] {
            let card = Contrast.cardBackground(hue: Hue.cycles, dark: dark)
            let fill = Contrast.readable(RGB(color), on: card, minimum: Contrast.graphic, dark: dark)
            expect(Contrast.ratio(fill, card) >= Contrast.graphic - 0.005,
                   "calibration progress fill reads against its card (dark \(dark))")
        }
    }
    // Circular gauges (relay7): the charge arc and health arc are the value, not decoration.
    // Raw accents/grade colours measured 1.6–2.4:1 on their cards; the readable path fixes them.
    for color in [Color(red: 0.54, green: 0.85, blue: 0.61), .cyan, .orange, .purple] {
        for dark in [false, true] {
            let card = Contrast.card(dark: dark)
            let fill = Contrast.readable(RGB(color), on: card, minimum: Contrast.graphic, dark: dark)
            expect(Contrast.ratio(fill, card) >= Contrast.graphic - 0.005,
                   "charge ring arc reads against the plain card (dark \(dark))")
        }
    }
    for color in [Color.green, Color(red: 0.55, green: 0.85, blue: 0.45), Color.orange, Color.red] {
        for dark in [false, true] {
            let card = Contrast.cardBackground(hue: Hue.health, dark: dark)
            let fill = Contrast.readable(RGB(color), on: card, minimum: Contrast.graphic, dark: dark)
            expect(Contrast.ratio(fill, card) >= Contrast.graphic - 0.005,
                   "health gauge arc reads against its card (dark \(dark))")
        }
    }
}
