import SwiftUI
import AppKit

/// Coloured capsule buttons for the charge actions: a tinted fill for ordinary actions and a
/// solid gradient for the prominent one. Disabled actions fade instead of turning grey.
struct PillButtonStyle: ButtonStyle {
    /// nil takes the colour of the card the button sits in; destructive buttons are always red.
    var color: Color? = nil
    var prominent = false
    @Environment(\.cardHue) private var cardHue
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.controlSize) private var controlSize
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    func makeBody(configuration: Configuration) -> some View {
        let dark = colorScheme == .dark
        let color = configuration.role == .destructive ? Hue.automation : (self.color ?? cardHue ?? Hue.settings)
        let solid = Contrast.solid(Contrast.RGB(color), minimum: Contrast.text)
        let ink = Contrast.ink(color, on: Contrast.tinted(color, alpha: Contrast.pillAlpha, context: cardHue, dark: dark), dark: dark)
        // Small controls (the popover) drop the icon so three actions still fit on one row.
        let small = controlSize == .small || controlSize == .mini
        Group {
            if small { configuration.label.labelStyle(.titleOnly) } else { configuration.label.labelStyle(.titleAndIcon) }
        }
            .dsFont(size: small ? DS.Font.actionLabelSmallSize : DS.Font.actionLabelSize, weight: .semibold)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, small ? DS.Inset.controlHorizontalCompact : DS.Inset.controlHorizontal)
            .padding(.vertical, small ? DS.Inset.controlVerticalCompact : DS.Inset.controlVertical)
            .frame(minHeight: small ? 24 : 26)
            .foregroundStyle(prominent ? solid.ink.color : ink.color)
            .background {
                if prominent {
                    Capsule().fill(LinearGradient(colors: [solid.fill.color, Hue.deep(solid.fill.color)], startPoint: .top, endPoint: .bottom))
                } else {
                    Capsule().fill(color.opacity(dark ? Contrast.pillAlpha.dark : Contrast.pillAlpha.light))
                }
            }
            .overlay(Capsule().strokeBorder(color.opacity(prominent ? 0 : 0.35), lineWidth: 1))
            .contentShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.78 : 1) : 0.4)
            .scaleEffect(configuration.isPressed && !reduce ? 0.97 : 1)
            .animation(reduce ? nil : Motion.press, value: configuration.isPressed)
    }
}

/// Settings rows read like System Settings: the label on the left, a small switch on the right.
/// The label stays attached to the switch for VoiceOver.
struct SettingsSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        SettingsSwitchRow(configuration: configuration)
    }
}

/// One switch row with a hairline under it, so a stack of switches reads as a ruled list.
private struct SettingsSwitchRow: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        HStack(alignment: .center, spacing: DS.Space.m) {
            configuration.label
                .dsFont(size: DS.Font.pageSubtitleSize)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
            SettingsSwitch(configuration: configuration)
        }
        .padding(.vertical, DS.Inset.rowVerticalTight)
        .overlay(alignment: .bottom) {
            Rectangle().fill(DS.hairline(dark: colorScheme == .dark)).frame(height: 1).offset(y: 4).accessibilityHidden(true)
        }
    }
}

/// The switch itself, tinted with the colour of the card it sits in.
private struct SettingsSwitch: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.cardHue) private var cardHue
    var body: some View {
        Toggle(isOn: configuration.$isOn) { configuration.label }
            .toggleStyle(.switch)
            .labelsHidden()
            .controlSize(.small)
            .tint(cardHue)
    }
}
