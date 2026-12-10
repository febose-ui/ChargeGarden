import SwiftUI
import AppKit

// MARK: - Quick charge presets

enum ChargePreset: CaseIterable, Identifiable {
    case longevity, daily, full
    var id: Self { self }
    var target: Int { switch self { case .longevity: return 50; case .daily: return 80; case .full: return 100 } }
    var title: String { DisplayFormat.percent(Double(target)) }
    var caption: String { switch self { case .longevity: return AppText.EnhancementsPresets.storage; case .daily: return AppText.EnhancementsPresets.everyday; case .full: return AppText.EnhancementsPresets.travel } }
    var symbol: String { switch self { case .longevity: return "leaf.fill"; case .daily: return "sun.max.fill"; case .full: return "airplane" } }
    var color: Color { switch self { case .longevity: return Hue.adapter; case .daily: return Hue.charge; case .full: return Hue.time } }
}

/// Pure badge colours for the preset buttons, shared with the harness contrast audit.
/// The selected badge is a solid filled circle: white ink only where the (slightly deepened)
/// fill genuinely reaches 3:1, otherwise dark ink — the same rule as the active-mode chips.
/// The unselected icon sits on its own faint tint, where the raw hue can fall below 2:1 on a
/// light card, so it is deepened just far enough to read as a graphic.
enum ChargePresetBadge {
    static func selected(_ color: Color) -> (fill: Color, ink: Color) {
        let solid = Contrast.solid(Contrast.RGB(color), minimum: Contrast.graphic)
        return (solid.fill.color, solid.ink.color)
    }
    static func unselectedIcon(_ color: Color, dark: Bool) -> Color {
        let tint = Contrast.RGB(color).over(Contrast.card(dark: dark), alpha: 0.16)
        return Contrast.readable(Contrast.RGB(color), on: tint, minimum: Contrast.graphic, dark: dark).color
    }
}

/// One-tap charge limits for the three ways people actually use a Mac, with an animated selection.
struct ChargePresetBar: View {
    @ObservedObject var model: BatteryModel
    let apply: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var presetSelection
    var body: some View {
        let current = model.chargeLimitTarget
        HStack(spacing: DS.Space.s) {
            ForEach(ChargePreset.allCases) { preset in
                let selected = current == preset.target
                let gated = !model.chargeLimitRange.contains(preset.target)
                Button { apply(preset.target) } label: {
                    HStack(spacing: 6) {
                        let badge = ChargePresetBadge.selected(preset.color)
                        Image(systemName: preset.symbol)
                            .font(DS.Font.presetBadge)
                            .foregroundStyle(selected ? badge.ink : ChargePresetBadge.unselectedIcon(preset.color, dark: colorScheme == .dark))
                            .frame(width: 20, height: 20)
                            .background(selected ? AnyShapeStyle(LinearGradient(colors: [badge.fill, Hue.deep(badge.fill)], startPoint: .top, endPoint: .bottom))
                                                 : AnyShapeStyle(preset.color.opacity(0.16)), in: Circle())
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: DS.Space.none) {
                            Text(preset.title).dsFont(style: .caption, weight: .bold)
                            // One word per caption: tighten and scale a little rather than
                            // break it mid-word ("Armazenament/o" in Portuguese, relay5 R5-7).
                            Text(preset.caption).dsFont(style: .caption2).foregroundStyle(.secondary)
                                .lineLimit(1).allowsTightening(true).minimumScaleFactor(0.75)
                        }
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, DS.Inset.rowVertical)
                    .background(preset.color.opacity(0.07), in: RoundedRectangle(cornerRadius: DS.Radius.inset, style: .continuous))
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: DS.Radius.inset, style: .continuous)
                                .fill(preset.color.opacity(0.20))
                                .overlay(RoundedRectangle(cornerRadius: DS.Radius.inset, style: .continuous).strokeBorder(preset.color.opacity(0.7), lineWidth: 1.2))
                                .matchedGeometryEffect(id: "presetSelection", in: presetSelection)
                        }
                    }
                }
                .buttonStyle(SpringButtonStyle())
                .disabled(gated || !model.canSetChargeLimit)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(gated ? AppText.EnhancementsPresets.enableBelow80First : AppText.EnhancementsPresets.setChargeLimit(target: preset.target))
            }
        }
        .animation(reduce ? nil : Motion.tab, value: current)
    }
}
