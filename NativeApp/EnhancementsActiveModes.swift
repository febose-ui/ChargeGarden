import SwiftUI
import AppKit

// MARK: - Active modes

/// The features currently owning charging are shown as small status chips. The ordering is pure and
/// checked, so the strip shows the most important mode first.
enum ActiveModes {
    static func keys(calibrating: Bool, heatHeld: Bool, topUp: Bool, discharging: Bool, sailing: Bool, paused: Bool, lowPower: Bool) -> [String] {
        var keys: [String] = []
        if calibrating { keys.append("calibration") }
        if heatHeld { keys.append("heat") }
        if topUp { keys.append("topUp") }
        if discharging { keys.append("discharge") }
        if sailing { keys.append("sailing") }
        if paused { keys.append("paused") }
        if lowPower { keys.append("lowPower") }
        return keys
    }
    static func title(_ key: String) -> String {
        switch key {
        case "calibration": return AppText.EnhancementsActiveModes.calibrating; case "heat": return AppText.EnhancementsActiveModes.heatProtection; case "topUp": return AppText.EnhancementsActiveModes.topUp
        case "discharge": return AppText.EnhancementsActiveModes.discharging; case "sailing": return AppText.EnhancementsActiveModes.sailing; case "paused": return AppText.EnhancementsActiveModes.paused; case "lowPower": return AppText.EnhancementsActiveModes.lowPower
        default: return key.capitalized
        }
    }
    static func symbol(_ key: String) -> String {
        switch key {
        case "calibration": return "slider.vertical.3"; case "heat": return "thermometer.sun"; case "topUp": return "plus.circle"
        case "discharge": return "battery.0percent"; case "sailing": return "paperplane"; case "paused": return "pause.circle"; case "lowPower": return "leaf"
        default: return "circle"
        }
    }
    static func color(_ key: String, accent: Color) -> Color {
        switch key {
        case "heat": return Hue.heat; case "topUp": return Hue.charge; case "discharge": return Hue.power
        case "calibration": return Hue.cycles; case "paused": return Hue.settings
        case "sailing": return Hue.time; case "lowPower": return Hue.power
        default: return accent
        }
    }
}

struct ActiveModesStrip: View, Equatable {
    /// The strip shows only the active-mode key set. Battery percent/watts matter only insofar as
    /// they cross a mode boundary, so those inputs are resolved once here instead of observing the
    /// whole model and laying out the fitted chip variants for every live reading.
    let keys: [String]
    let accent: Color
    let copyLanguage: String
    @Environment(\.accessibilityReduceMotionEffective) private var reduce
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.cardHue) private var cardHue

    init(model: BatteryModel) {
        keys = ActiveModes.keys(
            calibrating: model.calibrationActive,
            heatHeld: model.care?.heatHeld == true,
            topUp: model.care?.topUp == true,
            discharging: model.care?.ownsAdapter == true,
            sailing: ChargePolicy.sailingActive(model.policyInputs),
            paused: model.care?.paused == true,
            lowPower: model.lowPowerBattery || model.lowPowerAdapter
        )
        accent = model.accentColor
        copyLanguage = model.state.preferences.copyLanguage
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.keys == rhs.keys && lhs.accent == rhs.accent && lhs.copyLanguage == rhs.copyLanguage
    }

    var body: some View {
        if !keys.isEmpty {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DS.Space.s) {
                    ForEach(keys, id: \.self) { chip($0) }
                }
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    ForEach(keys, id: \.self) { chip($0) }
                }
            }
            .animation(reduce ? nil : Motion.gentle, value: keys)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(AppText.EnhancementsActiveModes.activeModes + keys.map(ActiveModes.title).joined(separator: ", "))
        }
    }

    @ViewBuilder private func chip(_ key: String) -> some View {
        let dark = colorScheme == .dark
        let color = ActiveModes.color(key, accent: accent)
        let background = Contrast.tinted(color, alpha: Contrast.pillAlpha, context: cardHue, dark: dark)
        let ink = Contrast.ink(color, on: background, dark: dark)
        Label(ActiveModes.title(key), systemImage: ActiveModes.symbol(key))
            .dsFont(size: DS.Font.captionSize, weight: .bold)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, DS.Inset.chipHorizontal).padding(.vertical, DS.Inset.chipVertical)
            .foregroundStyle(ink.color)
            .background(background.color, in: Capsule())
            .overlay(Capsule().strokeBorder(color.opacity(dark ? 0.34 : 0.26), lineWidth: 1))
            .transition(reduce ? AnyTransition.opacity : .scale.combined(with: .opacity))
    }
}
