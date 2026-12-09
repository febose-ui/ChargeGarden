import SwiftUI
import AppKit

// MARK: - Quick charge presets

enum ChargePreset: CaseIterable, Identifiable {
    case longevity, daily, full
    var id: Self { self }
    var target: Int { switch self { case .longevity: return 50; case .daily: return 80; case .full: return 100 } }
    var title: String { "\(target)%" }
    var caption: String { switch self { case .longevity: return AppText.EnhancementsPresets.storage; case .daily: return AppText.EnhancementsPresets.everyday; case .full: return AppText.EnhancementsPresets.travel } }
    var symbol: String { switch self { case .longevity: return "leaf.fill"; case .daily: return "sun.max.fill"; case .full: return "airplane" } }
    var color: Color { switch self { case .longevity: return Hue.adapter; case .daily: return Hue.charge; case .full: return Hue.time } }
}

/// One-tap charge limits for the three ways people actually use a Mac, with an animated selection.
struct ChargePresetBar: View {
    @ObservedObject var model: BatteryModel
    let apply: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Namespace private var presetSelection
    var body: some View {
        let current = model.chargeLimitTarget
        HStack(spacing: DS.Space.s) {
            ForEach(ChargePreset.allCases) { preset in
                let selected = current == preset.target
                let gated = !model.chargeLimitRange.contains(preset.target)
                Button { apply(preset.target) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: preset.symbol)
                            .font(DS.Font.presetBadge)
                            .foregroundStyle(selected ? Color.white : preset.color)
                            .frame(width: 20, height: 20)
                            .background(selected ? AnyShapeStyle(LinearGradient(colors: [preset.color, Hue.deep(preset.color)], startPoint: .top, endPoint: .bottom))
                                                 : AnyShapeStyle(preset.color.opacity(0.16)), in: Circle())
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: DS.Space.none) {
                            Text(preset.title).font(.caption.weight(.bold))
                            Text(preset.caption).font(.caption2).foregroundStyle(.secondary)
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
