import Foundation
import SwiftUI
import AppKit

@MainActor func accessibleText() {
    expect(StatTile.spokenValue(value: "2.0\u{00A0}h", detail: nil) == "2.0 hours", "tile: hours spoken in words")
    expect(StatTile.spokenValue(value: "—", detail: "676 cycles") == "not available, 676 cycles", "tile: a dash is spoken as not available")
    expect(FlowNode.spokenValue(value: "25.6\u{00A0}W", active: true) == "25.6 watts", "flow node: watts spoken in words")
    expect(FlowNode.spokenValue(value: "+0.0\u{00A0}W", active: false) == "+0.0 watts, idle", "flow node: idle is said, not only greyed")
    expect(FlowNode.spokenValue(value: "—", active: false) == "not measured, idle", "flow node: no reading is not measured")
}


/// Fourth accessibility pass (item 17). SwiftUI does not suppress `.contentTransition` or honor
/// Increase Contrast automatically on macOS, so both are enforced here as permanent ratchets:
/// every numeric readout must route through `numericTextUnlessReduced`, hairlines strengthen
/// through `DS.strokeOpacity`/`DS.hairline(dark:increaseContrast:)`, and every action must be a
/// real control (Button/Toggle/Slider/Picker/TextField) so keyboard focus and VoiceOver activation
/// come by construction — an action-bearing `.onTapGesture` is invisible to both.
func accessibilityPass4Checks() {
    // Pure stroke strengthening logic used by CardSurface, SymbolTile and hairlines.
    expect(DS.strokeOpacity(0.075, increaseContrast: false) == 0.075, "increase contrast: off leaves hairline alpha unchanged")
    expect(DS.strokeOpacity(0.075, increaseContrast: true) >= 0.5, "increase contrast: faint hairline strengthens to a legible boundary")
    expect(DS.strokeOpacity(0.18, increaseContrast: true) >= 0.5, "increase contrast: tile overlay strengthens")
    expect(DS.strokeOpacity(0.5, increaseContrast: true) == 0.5, "increase contrast: already-legible strokes are not exaggerated")
    expect(DS.strokeOpacity(0.9, increaseContrast: true) == 0.9, "increase contrast: strong strokes unchanged, never exceeding 1")
    expect(DS.strokeOpacity(1.2, increaseContrast: true) == 1, "increase contrast: result is capped at full opacity")

    let appDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("NativeApp")
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: appDirectory.path)) ?? []).sorted()
    expect(!names.isEmpty, "accessibility pass 4: NativeApp sources are readable")
    var rawTransitions: [String] = []
    var tapGestures: [String] = []
    var unlabeledIconButtons: [String] = []
    var gatedTransitions = 0
    var labelCount = 0
    var materialCount = 0
    for name in names where name.hasSuffix(".swift") && !name.hasPrefix("Checks") && name != "ParityChecks.swift" {
        guard let text = try? String(contentsOf: appDirectory.appendingPathComponent(name), encoding: .utf8) else {
            expect(false, "accessibility pass 4: cannot read \(name)")
            continue
        }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        for (index, line) in lines.enumerated() {
            if line.contains(".contentTransition(.numericText())") {
                rawTransitions.append("\(name):\(index + 1)")
            }
            if line.contains("numericTextUnlessReduced(") && !line.contains("static func numericTextUnlessReduced") {
                gatedTransitions += 1
            }
            if line.contains(".onTapGesture") {
                tapGestures.append("\(name):\(index + 1)")
            }
            if line.contains(".accessibilityLabel") {
                labelCount += line.components(separatedBy: ".accessibilityLabel").count - 1
            }
            if line.range(of: #"(?:^|[^\w])\.(?:thin|regular|thick|ultraThin|ultraThick)Material"#, options: .regularExpression) != nil {
                materialCount += 1
            }
        }
        // Icon-only button scan: a Button whose label content has no visible Text must carry an
        // explicit accessibility label within the button's modifier chain. The scan window covers
        // the label closure plus the trailing modifiers (25 lines), matching how these buttons are
        // written in this codebase.
        for (index, line) in lines.enumerated() {
            guard line.range(of: #"Button\s*(\{|\()"#, options: .regularExpression) != nil else { continue }
            let window = lines[index..<min(index + 25, lines.count)].joined(separator: "\n")
            guard window.contains("Image(systemName") || window.contains("Label(") else { continue }
            let labelRegion = window.components(separatedBy: "label:").count > 1 ? window.components(separatedBy: "label:")[1] : window
            // `Label(title, systemImage:)` always carries a visible text title, so only
            // a bare `Image(systemName:` label without any Text or Label title is icon-only.
            let hasVisibleText = labelRegion.range(of: #"Text\("#, options: .regularExpression) != nil
                || labelRegion.range(of: #"Label\("#, options: .regularExpression) != nil
                || line.range(of: #"Button\(""#, options: .regularExpression) != nil
            if !hasVisibleText && !window.contains(".accessibilityLabel") {
                unlabeledIconButtons.append("\(name):\(index + 1)")
            }
        }
    }
    expect(rawTransitions.isEmpty, "accessibility pass 4: raw numericText transitions bypass reduce-motion gating at \(rawTransitions.prefix(10).joined(separator: ", "))")
    expect(gatedTransitions >= 11, "accessibility pass 4: only \(gatedTransitions) gated numeric transitions, expected at least the audited 11")
    expect(tapGestures.isEmpty, "accessibility pass 4: action-bearing tap gestures are keyboard/VoiceOver-invisible at \(tapGestures.prefix(10).joined(separator: ", "))")
    expect(unlabeledIconButtons.isEmpty, "accessibility pass 4: icon-only buttons without labels at \(unlabeledIconButtons.prefix(10).joined(separator: ", "))")
    expect(labelCount >= 43, "accessibility pass 4: accessibility label coverage regressed to \(labelCount) (audited 43)")
    expect(materialCount == 0, "accessibility pass 4: \(materialCount) Material uses appeared — translucency must degrade deliberately under Reduce Transparency")
}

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

/// Relay7: the Enhancements presets explain the real reason they are disabled, and calibration
/// progress is one VoiceOver step instead of four loose labels.
@MainActor func enhancementAccessibilityChecks() {
    func blocker(charging: Bool = true, ready: Bool = true, garden: Bool = true, busy: Bool = false,
                 calibrating: Bool = false, override: Bool = false, stopped: Bool = false, fits: Bool = true) -> ChargePresetAvailability.Blocker {
        ChargePresetAvailability.blocker(chargingSupported: charging, ready: ready, gardenReady: garden,
                                         busy: busy, calibrating: calibrating, systemOverride: override,
                                         calibrationStopped: stopped, presetFitsRange: fits)
    }
    expect(blocker(charging: false, ready: false) == .unsupported, "presets: unsupported hardware is the root reason")
    expect(blocker(ready: false, busy: true, fits: false) == .needsHelper, "presets: a missing helper is named before busy or range")
    expect(blocker(garden: false) == .needsHelper, "presets: a missing helper garden is the helper reason")
    expect(blocker(busy: true, calibrating: true) == .calibration, "presets: calibration is named before busy")
    expect(blocker(busy: true, calibrating: true, stopped: true, fits: false) == .calibrationStopped, "presets: a stopped calibration has its own reason before an active one")
    expect(blocker(override: true) == .calibration, "presets: a macOS override is the calibration reason")
    expect(blocker(busy: true, fits: false) == .busy, "presets: a running action is named before the range")
    expect(blocker(fits: false) == .gated, "presets: only the below-80 gate maps to the permission message")
    expect(blocker() == .none, "presets: a usable preset has no blocker")

    CopyText.setPreference("english")
    expect(ChargePresetAvailability.message(.none, target: 50) == "Set the charge limit to 50%", "presets: enabled tooltip keeps its English wording")
    expect(ChargePresetAvailability.message(.needsHelper, target: 50) == "Charge controls need the charging helper.", "presets: helper reason in English")
    expect(ChargePresetAvailability.message(.calibrationStopped, target: 50) == "End the stopped calibration to change charge controls.", "presets: stopped-calibration reason in English")
    // Charge actions (R7-8): capability reasons outrank transient busy, and each action names
    // the blocker the user can actually fix.
    expect(ChargeActionAvailability.topUpBlocker(ready: false, gardenReady: true, busy: true, calibrating: true, calibrationStopped: false, physicalAdapter: true) == .helper,
           "actions: Top Up names the helper first")
    expect(ChargeActionAvailability.topUpBlocker(ready: true, gardenReady: true, busy: true, calibrating: false, calibrationStopped: false, physicalAdapter: false) == .noAdapter,
           "actions: Top Up names the adapter before busy")
    expect(ChargeActionAvailability.topUpBlocker(ready: true, gardenReady: true, busy: false, calibrating: true, calibrationStopped: false, physicalAdapter: true) == .calibration,
           "actions: Top Up names calibration")
    expect(ChargeActionAvailability.topUpBlocker(ready: true, gardenReady: true, busy: true, calibrating: false, calibrationStopped: true, physicalAdapter: true) == .calibrationStopped,
           "actions: Top Up names a stopped calibration")
    expect(ChargeActionAvailability.topUpBlocker(ready: true, gardenReady: true, busy: false, calibrating: false, calibrationStopped: false, physicalAdapter: true) == .none,
           "actions: a possible Top Up has no blocker")
    expect(ChargeActionAvailability.dischargeBlocker(ready: true, gardenReady: true, busy: false, calibrating: false, calibrationStopped: false,
                                                     adapterControl: false, physicalAdapter: false, targetBelowLevel: false) == .firmware,
           "actions: Discharge names firmware capability before the adapter")
    expect(ChargeActionAvailability.dischargeBlocker(ready: true, gardenReady: true, busy: false, calibrating: false, calibrationStopped: false,
                                                     adapterControl: true, physicalAdapter: true, targetBelowLevel: false) == .target,
           "actions: Discharge names a target that is not below the level")
    expect(ChargeActionAvailability.dischargeBlocker(ready: true, gardenReady: true, busy: true, calibrating: false, calibrationStopped: false,
                                                     adapterControl: true, physicalAdapter: true, targetBelowLevel: true) == .busy,
           "actions: Discharge names a running action last")
    expect(ChargeActionAvailability.stopBlocker(ready: true, gardenReady: true, busy: false, calibrating: false, calibrationStopped: false, directControl: false) == .firmware,
           "actions: Pause names firmware control")
    expect(ChargeActionAvailability.stopBlocker(ready: true, gardenReady: true, busy: false, calibrating: false, calibrationStopped: false, directControl: true) == .none,
           "actions: a possible Pause has no blocker")
    expect(ChargeActionAvailability.message(.noAdapter, for: .topUp) == "Top Up is only possible when the power adapter is connected.", "actions: Top Up adapter reason in English")
    expect(ChargeActionAvailability.message(.target, for: .discharge) == "Enter a target below the current battery level.", "actions: discharge target reason in English")
    expect(ChargeActionAvailability.message(.firmware, for: .stop) == "This helper can't pause charging directly.", "actions: pause firmware reason in English")
    expect(ChargeActionAvailability.message(.none, for: .topUp) == nil, "actions: enabled actions have no reason")
    expect(ChargeActionAvailability.resumeBlocker(ready: false, gardenReady: true, busy: false, calibrating: false, calibrationStopped: false) == .helper
           && ChargeActionAvailability.resumeBlocker(ready: true, gardenReady: true, busy: true, calibrating: false, calibrationStopped: false) == .busy
           && ChargeActionAvailability.resumeBlocker(ready: true, gardenReady: true, busy: false, calibrating: false, calibrationStopped: false) == .none,
           "actions: resume needs the helper/calibration gates but not direct pause control")
    expect(CalibrationAvailability.unavailableReason(ready: false, supported: true) == "Install or update the charging helper first."
           && CalibrationAvailability.unavailableReason(ready: true, supported: false) == "Calibration is unavailable on this hardware."
           && CalibrationAvailability.unavailableReason(ready: true, supported: true) == nil,
           "calibration: a missing helper is not reported as missing hardware")
    expect(AppText.WidgetCalibration.progressValue(step: 2, count: 4, stage: "10%") == "Step 2 of 4: 10%", "calibration: progress value in English")
    expect(AppText.FeatureDirectory.openFeature("Dashboard") == "Open Dashboard", "accessibility: Feature Finder Open names the feature")
    expect(AppText.SettingsViews.editTask("Morning top-up") == "Edit Morning top-up", "accessibility: a schedule Edit names the task")
    expect(AppText.ReferenceLayout.useStyle("Minimalist") == "Use Minimalist", "accessibility: popover style button names the style")
    expect(AppText.ReferenceLayout.applySailingRange == "Apply sailing range" && AppText.ReferenceLayout.applyMaximumTemperature == "Apply maximum temperature" && AppText.WidgetCharge.applyChargeLimit == "Apply charge limit",
           "accessibility: the three Apply buttons are distinguishable in English")
    CopyText.setPreference("portuguese")
    expect(ChargePresetAvailability.message(.none, target: 50) == "Defina o limite de carga para 50%", "presets: enabled tooltip in Portuguese")
    expect(ChargePresetAvailability.message(.needsHelper, target: 50) == "Os controlos de carga precisam do auxiliar de carregamento.", "presets: helper reason in Portuguese")
    expect(ChargePresetAvailability.message(.calibrationStopped, target: 50) == "Termine a calibração parada para alterar os controlos de carga.", "presets: stopped-calibration reason in Portuguese")
    expect(AppText.WidgetCalibration.stoppedDetail == "A calibração parou antes de terminar. Verifique o adaptador de corrente, pare-a e tente novamente.", "calibration: stopped detail is translated")
    expect(ChargeActionAvailability.message(.noAdapter, for: .topUp) == "A carga completa só é possível com o adaptador de corrente ligado.", "actions: Top Up adapter reason in Portuguese")
    expect(ChargeActionAvailability.message(.target, for: .discharge) == "Introduza um objetivo abaixo do nível atual da bateria.", "actions: discharge target reason in Portuguese")
    expect(ChargeActionAvailability.message(.firmware, for: .stop) == "Este auxiliar não pode pausar o carregamento diretamente.", "actions: pause firmware reason in Portuguese")
    expect(AppText.ActionCopy.lowPowerUnavailable == "O modo de baixo consumo não está disponível neste Mac.", "actions: low-power menu reason in Portuguese")
    expect(ChargePresetAvailability.message(.gated, target: 50) == "Ative primeiro os limites de carga abaixo de 80% no Controlo de carga.", "presets: below-80 reason in Portuguese")
    expect(AppText.ReferenceLayout.fullAlwaysShowsPowerModeControlsCompact == "Completo mostra sempre os controlos do modo de energia; Compacto oculta o widget até que o modo de baixo ou alto consumo de energia esteja ativo.",
           "settings: the power-mode widget description uses the translated option names")
    expect(AppText.ReferenceLayout.chargeControlModeText("legacy") == "controlo direto" && AppText.ReferenceLayout.chargeControlModeText("firmware") == "controlo por firmware" && AppText.ReferenceLayout.chargeControlModeText("unknown") == "não comunicado",
           "diagnostics: Portuguese hardware backend values are localised, never raw protocol identifiers")
    expect(AppText.Guidance.setupProgress == "Progresso da configuração" && AppText.Guidance.setupStep(step: 3, count: 6) == "Passo 3 de 6", "onboarding: progress is announced in Portuguese")
    expect(CalibrationAvailability.unavailableReason(ready: false, supported: true) == "Instale ou atualize primeiro o auxiliar de carregamento."
           && CalibrationAvailability.unavailableReason(ready: true, supported: false) == "A calibração está indisponível neste hardware.",
           "calibration: the helper and hardware reasons are distinguished in Portuguese")
    expect(AppText.ActionCopy.settingsFileInvalid == "Esse ficheiro não é uma cópia de segurança das definições do ChargeGarden.", "settings restore: an invalid file is explained in Portuguese")
    expect(AppText.Popover.addsWidget == "Adiciona este widget ao popover.", "popover: the add-widget hint is Portuguese")
    expect(MenuBarLayout.moving("b", in: ["a", "b", "c"], offset: -1) == ["b", "a", "c"], "menu bar: an item moves up one place")
    expect(MenuBarLayout.moving("b", in: ["a", "b", "c"], offset: 1) == ["a", "c", "b"], "menu bar: an item moves down one place")
    expect(MenuBarLayout.moving("a", in: ["a", "b", "c"], offset: -1) == ["a", "b", "c"], "menu bar: the first item cannot move up")
    expect(MenuBarLayout.moving("c", in: ["a", "b", "c"], offset: 1) == ["a", "b", "c"], "menu bar: the last item cannot move down")
    expect(MenuBarLayout.moving("x", in: ["a", "b", "c"], offset: 1) == ["a", "b", "c"], "menu bar: a missing item is a no-op")
    expect(AppText.WidgetCalibration.progressValue(step: 2, count: 4, stage: "10%") == "Passo 2 de 4: 10%", "calibration: progress value in Portuguese")
    expect(AppText.FeatureDirectory.openFeature("Painel") == "Abrir Painel" && AppText.ReferenceLayout.useStyle("Minimalista") == "Utilizar Minimalista", "accessibility: repeated Open/Use buttons name their target in Portuguese")
    expect(AppText.SettingsViews.editTask("Carga da manhã") == "Editar Carga da manhã", "accessibility: the schedule Edit names the task in Portuguese")
    expect(AppText.ReferenceLayout.applySailingRange == "Aplicar intervalo de oscilação" && AppText.ReferenceLayout.applyMaximumTemperature == "Aplicar temperatura máxima" && AppText.WidgetCharge.applyChargeLimit == "Aplicar limite de carga",
           "accessibility: the three Apply buttons are distinguishable in Portuguese")
    CopyText.setPreference("system")

    let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("NativeApp")
    let calibration = (try? String(contentsOf: directory.appendingPathComponent("WidgetCalibration.swift"), encoding: .utf8)) ?? ""
    expect(calibration.contains(".accessibilityLabel(AppText.WidgetCalibration.progressLabel)"),
           "calibration: the progress row has one explicit accessibility label")
    expect(calibration.contains(".accessibilityValue(AppText.WidgetCalibration.progressValue("),
           "calibration: the progress row speaks the current step and stage")
    expect(calibration.contains("Contrast.readable(Contrast.RGB(model.accentColor), on: card, minimum: Contrast.graphic"),
           "calibration: step capsules use the contrast-checked fill, not the raw accent")
    let presets = (try? String(contentsOf: directory.appendingPathComponent("EnhancementsPresets.swift"), encoding: .utf8)) ?? ""
    expect(presets.contains(".accessibilityHint(presetHelp(preset, gated: gated))") && presets.contains("calibrationStopped: model.calibrationStopped"),
           "presets: VoiceOver gets the same disabled reason as the tooltip and the stopped-calibration state is wired in")
    let menu = (try? String(contentsOf: directory.appendingPathComponent("StatusBarActions.swift"), encoding: .utf8)) ?? ""
    expect(menu.contains("action.isEnabled = topUpBlocker == .none") && menu.contains("action.isEnabled = chargeBlocker == .none") && menu.contains("action.isEnabled = lowPowerReason == nil") && menu.contains("menu.autoenablesItems = false"),
           "menu bar: Top Up, charging and Low Power items are enabled only when the action can run, and auto-enabling cannot override it")
    let features = (try? String(contentsOf: directory.appendingPathComponent("FeatureDirectory.swift"), encoding: .utf8)) ?? ""
    expect(features.contains(".accessibilityLabel(AppText.FeatureDirectory.openFeature(feature.title))"), "accessibility: Feature Finder rows label their Open button with the feature")
    let scheduleRows = (try? String(contentsOf: directory.appendingPathComponent("SettingsViews.swift"), encoding: .utf8)) ?? ""
    let insightsSource = (try? String(contentsOf: directory.appendingPathComponent("Insights.swift"), encoding: .utf8)) ?? ""
    expect(insightsSource.contains(".dsFont(style: .callout)\n                        .accessibilityElement(children: .combine)"),
           "accessibility: a session's time, gain and watts read as one element")
    expect(scheduleRows.contains(".accessibilityLabel(AppText.SettingsViews.editTask(task.name))"), "accessibility: schedule rows label their Edit button with the task")
    let general = (try? String(contentsOf: directory.appendingPathComponent("SettingsGeneral.swift"), encoding: .utf8)) ?? ""
    expect(general.contains(".accessibilityLabel(AppText.ReferenceLayout.useStyle(preset.title))"), "accessibility: popover style rows label their Use button with the style")
    expect(general.contains("AppText.WidgetSpecifications.unavailable") && !general.contains("metric?.title ?? id"), "menu bar: an unknown persisted item falls back to localised Unavailable, never a raw id")
    let chargeSettings = (try? String(contentsOf: directory.appendingPathComponent("SettingsCharge.swift"), encoding: .utf8)) ?? ""
    let chargeWidget = (try? String(contentsOf: directory.appendingPathComponent("WidgetCharge.swift"), encoding: .utf8)) ?? ""
    expect(chargeSettings.contains(".accessibilityLabel(AppText.ReferenceLayout.applySailingRange)") && chargeSettings.contains(".accessibilityLabel(AppText.ReferenceLayout.applyMaximumTemperature)") && chargeWidget.contains(".accessibilityLabel(AppText.WidgetCharge.applyChargeLimit)"),
           "accessibility: every generic Apply button has a specific label")
    let popoverEditing = (try? String(contentsOf: directory.appendingPathComponent("PopoverEditing.swift"), encoding: .utf8)) ?? ""
    expect(popoverEditing.contains(".accessibilityHint(AppText.Popover.addsWidget)"), "popover: every add chip explains that it adds a widget")
    let menuSettings = (try? String(contentsOf: directory.appendingPathComponent("SettingsGeneral.swift"), encoding: .utf8)) ?? ""
    expect(menuSettings.contains("MenuBarLayout.moving(id, in: $0.menuItems, offset: -1)") && menuSettings.contains("MenuBarLayout.moving(id, in: $0.menuItems, offset: 1)"),
           "menu bar: the selected list has keyboard up/down reorder buttons")
    let appSource = (try? String(contentsOf: directory.appendingPathComponent("App.swift"), encoding: .utf8)) ?? ""
    expect(appSource.contains("@ObservedObject private var copyModel = BatteryModel.shared"), "app menu: the scene observes the model so command titles follow a live language switch")
    let primitives = (try? String(contentsOf: directory.appendingPathComponent("LayoutPrimitives.swift"), encoding: .utf8)) ?? ""
    expect(primitives.contains(".accessibilityElement(children: .combine)"), "accessibility: each spec row reads its label and value as one element")
    let featureSource = (try? String(contentsOf: directory.appendingPathComponent("FeatureDirectory.swift"), encoding: .utf8)) ?? ""
    expect(featureSource.contains(".accessibilityHint(status)"), "accessibility: a disabled Feature Finder Open button says why through its status")
    let scheduleEditor = (try? String(contentsOf: directory.appendingPathComponent("SettingsViews.swift"), encoding: .utf8)) ?? ""
    expect(scheduleEditor.contains(".formStyle(.grouped)\n                .dsFont(style: .body)") && scheduleEditor.contains("Text(AppText.SettingsViews.saveTask).dsFont(style: .body)"),
           "accessibility: the schedule editor form and footer scale with large text")
    let styles = (try? String(contentsOf: directory.appendingPathComponent("ControlStyles.swift"), encoding: .utf8)) ?? ""
    expect(styles.contains("configuration.label\n                .dsFont(size: DS.Font.pageSubtitleSize)"), "accessibility: every settings switch label scales with large text")
    let layout = (try? String(contentsOf: directory.appendingPathComponent("ReferenceLayout.swift"), encoding: .utf8)) ?? ""
    expect(layout.contains("settingsPage(tab).dsFont(size: DS.Font.pageSubtitleSize)"), "accessibility: settings pages scale their native control labels")
    let reference = (try? String(contentsOf: directory.appendingPathComponent("ReferenceLayout.swift"), encoding: .utf8)) ?? ""
    expect(reference.contains("dynamicTypeSize.isAccessibilitySize ? 280 : 220") && reference.contains(".dsFont(size: DS.Font.sidebarRowSize"),
           "accessibility: sidebar labels scale and the sidebar widens at accessibility sizes")
    let primitivesHeader = (try? String(contentsOf: directory.appendingPathComponent("LayoutPrimitives.swift"), encoding: .utf8)) ?? ""
    expect(primitivesHeader.contains("ViewThatFits(in: .horizontal)") && primitivesHeader.contains(".dsFont(size: DS.Font.pageTitleSize"),
           "accessibility: a page header reflows below the title and scales the title")
    let search = (try? String(contentsOf: directory.appendingPathComponent("SettingsSearch.swift"), encoding: .utf8)) ?? ""
    expect(search.contains(".dsFont(size: DS.Font.pageSubtitleSize)"), "accessibility: the settings search field scales")
    let primitivesSource = (try? String(contentsOf: directory.appendingPathComponent("LayoutPrimitives.swift"), encoding: .utf8)) ?? ""
    expect(primitivesSource.contains(".dsFont(size: DS.Font.statLabelSize, weight: .medium)") && primitivesSource.contains(".dsFont(size: DS.Font.statValueSize, weight: .bold, design: .rounded)"),
           "accessibility: stat tile label and value scale with large text")
    let heroSource = (try? String(contentsOf: directory.appendingPathComponent("WidgetCharge.swift"), encoding: .utf8)) ?? ""
    let heroLabels = (try? String(contentsOf: directory.appendingPathComponent("WidgetHero.swift"), encoding: .utf8)) ?? ""
    expect(heroSource.contains(".dsFont(size: DS.Font.heroStatusSize, weight: .bold, design: .rounded)") && heroLabels.contains(".dsFont(size: DS.Font.sectionLabelSize, weight: .semibold)"),
           "accessibility: the hero status and section labels scale with large text")
    let insightsLayout = (try? String(contentsOf: directory.appendingPathComponent("Insights.swift"), encoding: .utf8)) ?? ""
    expect(insightsLayout.contains("ViewThatFits(in: .horizontal)") && insightsLayout.contains(".dsFont(size: DS.Font.popoverValueSize, weight: .bold, design: .rounded)"),
           "accessibility: health-window tiles stack and their delta scales at large text")
    let tabsSource = (try? String(contentsOf: directory.appendingPathComponent("ReferenceLayout.swift"), encoding: .utf8)) ?? ""
    expect(tabsSource.contains("PageTabs(tabs: section.tabs") && tabsSource.contains(".accessibilityAddTraits(tab.id == selection ? .isSelected : [])") && tabsSource.contains("FlowLayout(spacing: DS.Space.xs, lineSpacing: DS.Space.xs)"),
           "accessibility: settings page tabs are scalable, wrapping pills with a selected trait")
    let exportCard = (try? String(contentsOf: directory.appendingPathComponent("InsightsExportCard.swift"), encoding: .utf8)) ?? ""
    expect(exportCard.contains("ForEach(TelemetryExportRange.allCases)") && exportCard.contains(".accessibilityAddTraits(range == option ? .isSelected : [])") && !exportCard.contains(".pickerStyle(.segmented)"),
           "accessibility: telemetry range is a scalable pill group, not a fixed segmented control")
    let chartSource = (try? String(contentsOf: directory.appendingPathComponent("WidgetsChartsTelemetryChart.swift"), encoding: .utf8)) ?? ""
    expect(chartSource.contains(".dsFont(size: DS.Font.caption2Size)") && chartSource.contains("typeSize.isAccessibilitySize ? 160 : 95"),
           "accessibility: chart axis labels scale and the plot grows with large text")
    let onboarding = (try? String(contentsOf: directory.appendingPathComponent("GuidanceViews.swift"), encoding: .utf8)) ?? ""
    expect(onboarding.range(of: #"}\s*\n\s*\.id\(step\)"#, options: .regularExpression) != nil,
           "onboarding: the ScrollView is recreated per step so each step opens at the top")
    expect(onboarding.contains("ScrollView {") && onboarding.contains("dynamicTypeSize.isAccessibilitySize ? 640 : 470") && onboarding.contains(".fixedSize(horizontal: false, vertical: true)") && onboarding.components(separatedBy: "footerButton(").count >= 6,
           "accessibility: onboarding scrolls, grows at large text, wraps its bullets and uses the scaled footer at every action")
    let onboardingSource = (try? String(contentsOf: directory.appendingPathComponent("GuidanceViews.swift"), encoding: .utf8)) ?? ""
    expect(onboardingSource.contains(".accessibilityAddTraits(selection.wrappedValue == item.0 ? .isSelected : [])") && onboardingSource.contains(".accessibilityValue(AppText.Guidance.setupStep(step: step + 1, count: last + 1))"),
           "onboarding: the chosen option and the current step are exposed to VoiceOver")
    expect(onboardingSource.contains(".keyboardShortcut(.defaultAction)"),
           "onboarding: the primary next action is reachable with the keyboard default-action shortcut")
    let addEditor = (try? String(contentsOf: directory.appendingPathComponent("PopoverEditing.swift"), encoding: .utf8)) ?? ""
    expect(addEditor.contains(".buttonStyle(.plain)") && addEditor.contains(".background(Color.primary.opacity(0.06), in: Capsule())"),
           "accessibility: popover add chips use scaled labels in a plain capsule instead of a native button font")
    let modelStatus = (try? String(contentsOf: directory.appendingPathComponent("ModelStatus.swift"), encoding: .utf8)) ?? ""
    expect(modelStatus.contains("return AppText.ActionCopy.careStatus(care.status)"), "helper status: the raw care status is mapped through copy")
    let calibrationSource = (try? String(contentsOf: directory.appendingPathComponent("WidgetCalibration.swift"), encoding: .utf8)) ?? ""
    expect(calibrationSource.contains("CalibrationAvailability.unavailableReason(ready: model.ready"), "calibration: the helper vs hardware reason is wired into the card")
    let barActions = (try? String(contentsOf: directory.appendingPathComponent("StatusBarActions.swift"), encoding: .utf8)) ?? ""
    let widgetActions = ((try? String(contentsOf: directory.appendingPathComponent("WidgetCharge.swift"), encoding: .utf8)) ?? "")
        + ((try? String(contentsOf: directory.appendingPathComponent("WidgetChargeActions.swift"), encoding: .utf8)) ?? "")
    expect(barActions.contains("ChargeActionAvailability.resumeBlocker(") && widgetActions.contains("ChargeActionAvailability.resumeBlocker("),
           "charge actions: resume uses the resume blocker, not the stop rule")
    let rendererURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("scripts/offscreen-render/Render.swift")
    let renderer = (try? String(contentsOf: rendererURL, encoding: .utf8)) ?? ""
    let modes = (try? NSRegularExpression(pattern: #"if only == \["([a-z0-9]+)"\]"#))?.matches(in: renderer, range: NSRange(renderer.startIndex..., in: renderer)).compactMap {
        Range($0.range(at: 1), in: renderer).map { String(renderer[$0]) }
    } ?? []
    expect(!modes.isEmpty && Set(modes).count == modes.count, "renderer: every named mode is unique (a duplicate shadows the later block) — \(modes)")
    let pagesA11yAnchor = renderer.range(of: #"if only == \["pagesa11y"\]"#, options: .regularExpression)
    let pagesA11yTail = pagesA11yAnchor.map { String(renderer[$0.upperBound...]) } ?? ""
    let pagesA11y = pagesA11yTail.range(of: #"for page in \[([^\]]+)\]"#, options: .regularExpression).map { String(pagesA11yTail[$0]) } ?? ""
    let pageLiteralRegex = try? NSRegularExpression(pattern: #"\"([a-z]+)\""#)
    let renderedPages = Set(pageLiteralRegex?.matches(in: pagesA11y, range: NSRange(pagesA11y.startIndex..., in: pagesA11y)).compactMap {
        Range($0.range(at: 1), in: pagesA11y).map { String(pagesA11y[$0]) }
    } ?? [])
    let settingsTabs = Set(NavSection.all.flatMap(\.tabs).map(\.id)).subtracting(["dashboard", "insights"])
    expect(settingsTabs.isSubset(of: renderedPages), "renderer: the accessibility sweep covers every settings tab — missing \(settingsTabs.subtracting(renderedPages))")
    let ring = (try? String(contentsOf: directory.appendingPathComponent("EnhancementsChargeRing.swift"), encoding: .utf8)) ?? ""
    expect(ring.contains("Contrast.readable(Contrast.RGB(rawColor), on: card, minimum: Contrast.graphic"),
           "charge ring: the arc uses the contrast-checked colour, not the raw accent")
    let gauge = (try? String(contentsOf: directory.appendingPathComponent("EnhancementsHealth.swift"), encoding: .utf8)) ?? ""
    expect(gauge.contains("Contrast.readable(Contrast.RGB(grade.color), on: ringCard, minimum: Contrast.graphic"),
           "health gauge: the arc uses the contrast-checked grade colour")
    expect(gauge.contains("dash: [2, 6]"),
           "health gauge: the no-reading placeholder is a dashed ring, not a solid donut")
    // Adaptive dashboard stats: the fixed five-column row truncated Portuguese at the minimum
    // window width. Adaptive minimums still permit five columns on wide windows, while narrow and
    // accessibility-width rows wrap instead of ellipsizing meaningful detail copy.
    expect(DashboardStats.minimumTileWidth(for: .large) == 150 && DashboardStats.minimumTileWidth(for: .xxxLarge) == 150,
           "dashboard stats: normal text sizes use the adaptive 150 pt tile minimum")
    expect(DashboardStats.minimumTileWidth(for: .accessibility1) == 220 && DashboardStats.minimumTileWidth(for: .accessibility5) == 220,
           "dashboard stats: accessibility sizes use the adaptive 220 pt tile minimum")
    // Calibration error state: the daemon's canPause/canCancel flags win, and an error hides Pause.
    let failed = CalibrationControlState.resolve(active: true, failed: true, canPause: false, canStop: true)
    expect(!failed.showsPause && failed.showsStop && failed.showsStoppedDetail, "calibration: the error phase has no Pause, keeps Stop and explains itself")
    let failedLegacy = CalibrationControlState.resolve(active: true, failed: true, canPause: nil, canStop: nil)
    expect(!failedLegacy.showsPause && failedLegacy.showsStop && failedLegacy.showsStoppedDetail, "calibration: older helpers still hide Pause on error")
    let running = CalibrationControlState.resolve(active: true, failed: false, canPause: true, canStop: true)
    expect(running.showsPause && running.showsStop && !running.showsStoppedDetail, "calibration: a running phase keeps Pause and Stop")
    let restoring = CalibrationControlState.resolve(active: true, failed: false, canPause: false, canStop: true)
    expect(!restoring.showsPause && restoring.showsStop && !restoring.showsStoppedDetail, "calibration: Restore cannot pause, as the daemon reports")
}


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
    expect(charge.contains(".frame(minWidth: 320)"),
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

func chartAccessibilitySummaryChecks() {
    let t0 = Date(timeIntervalSinceReferenceDate: 786_000_000)
    let empty = TelemetryChart.accessibilitySummary(segments: [], title: "Battery Level")
    expect(empty == "Battery Level: no measured samples.", "chart accessibility summary names an empty chart")
    let enUS = Locale(identifier: "en_US")
    let one = TelemetryChart.accessibilitySummary(segments: [[ChartSample(time: t0, value: 75), ChartSample(time: t0.addingTimeInterval(60), value: 80)]], title: "Battery Level", valueText: { DisplayFormat.decimal($0, digits: 1, locale: enUS) })
    expect(one.contains("2 measured samples"), "chart accessibility summary counts samples")
    expect(one.contains("75.0 to 80.0"), "chart accessibility summary gives the measured value range")
    expect(one.contains("one continuous run"), "chart accessibility summary describes continuous data")
    expect(one.contains("Trend: rising from 75.0 to 80.0"), "chart accessibility summary describes the overall rising trend — \(one)")
    let steadySamples = [ChartSample(time: t0, value: 75), ChartSample(time: t0.addingTimeInterval(60), value: 80), ChartSample(time: t0.addingTimeInterval(120), value: 75.2)]
    let steady = TelemetryChart.accessibilitySummary(segments: [steadySamples], title: "Battery Level", valueText: { DisplayFormat.decimal($0, digits: 1, locale: enUS) })
    expect(steady.contains("Trend: roughly steady around"), "chart accessibility summary does not turn endpoint noise into a direction — \(steady)")
    let falling = TelemetryChart.accessibilitySummary(segments: [[ChartSample(time: t0, value: 80), ChartSample(time: t0.addingTimeInterval(60), value: 75)]], title: "Battery Level", valueText: { DisplayFormat.decimal($0, digits: 1, locale: enUS) })
    expect(falling.contains("Trend: falling from 80.0 to 75.0"), "chart accessibility summary describes the overall falling trend — \(falling)")
    let german = TelemetryChart.accessibilitySummary(segments: [[ChartSample(time: t0, value: 75.5)]], title: "Battery Temperature", valueText: { DisplayFormat.temperature($0, fahrenheit: false, locale: Locale(identifier: "de_DE")) })
    expect(german.contains("75,5\u{00A0}°C"), "chart accessibility summary carries localized units")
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
