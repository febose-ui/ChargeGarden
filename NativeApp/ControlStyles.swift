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
    @Environment(\.accessibilityReduceMotionEffective) private var reduce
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
            .overlay(Capsule().strokeBorder(color.opacity(prominent ? 0 : DS.strokeOpacity(0.35, increaseContrast: DS.increaseContrast)), lineWidth: 1))
            .contentShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.78 : 1) : 0.4)
            .scaleEffect(configuration.isPressed && !reduce ? 0.97 : 1)
            .animation(reduce ? nil : Motion.press, value: configuration.isPressed)
    }
}

/// Disclosure rows whose entire header is a 24 pt-or-larger button target. Native disclosure
/// triangles expose only the small chevron as the focus/hit measurement in the hosted scanner;
/// this keeps the same collapsed/expanded behaviour without a sub-pointer-sized target.
struct AccessibleDisclosureGroup<Content: View>: View {
    var title: String
    @Binding var expanded: Bool
    @ViewBuilder var content: () -> Content
    @Environment(\.accessibilityReduceMotionEffective) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Button {
                Motion.run(reduceMotion) { expanded.toggle() }
            } label: {
                HStack(spacing: DS.Space.xs) {
                    Image(systemName: "chevron.right")
                        .dsFont(style: .caption, weight: .semibold)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .accessibilityHidden(true)
                    Text(title).foregroundStyle(.primary)
                    Spacer(minLength: DS.Space.s)
                }
                .frame(minHeight: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded { content() }
        }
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
            Rectangle().fill(DS.hairline(dark: colorScheme == .dark, increaseContrast: DS.increaseContrast)).frame(height: 1).offset(y: 4).accessibilityHidden(true)
        }
    }
}

/// The switch itself, tinted with the colour of the card it sits in.
private struct SettingsSwitch: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.cardHue) private var cardHue
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var body: some View {
        // AppKit keeps switch artwork at its fixed small-control size even when the app scales
        // settings text. Scaling the native control preserves its keyboard, click and VoiceOver
        // behaviour; the surrounding frame is scaled too, so the larger artwork is not clipped.
        let scale = DS.Font.typeScale(dynamicTypeSize)
        Toggle(isOn: configuration.$isOn) { configuration.label }
            .toggleStyle(.switch)
            .labelsHidden()
            .controlSize(.small)
            .tint(cardHue)
            .fixedSize()
            .scaleEffect(scale, anchor: .center)
            .frame(width: 54 * scale, height: 24 * scale)
    }
}

/// A settings row whose stepper label uses ChargeGarden's manually scaled type. The native
/// buttons stay native (keyboard, click-and-hold repeat and VoiceOver behaviour), while the
/// value-bearing label no longer freezes at 13 pt at accessibility text sizes.
struct ScaledStepper<Value: Strideable>: View where Value.Stride: SignedNumeric & ExpressibleByIntegerLiteral {
    var title: String
    @Binding var value: Value
    var range: ClosedRange<Value>
    var step: Value.Stride = 1
    var body: some View {
        Stepper(value: $value, in: range, step: step) {
            Text(title).dsFont(size: DS.Font.pageSubtitleSize)
        }
    }
}

/// The scaled face shared by menu-button replacements. The pop-up itself remains a real macOS
/// menu; only the persistent in-window value text, which native Menu/Picker faces freeze at the
/// default size, is replaced with scaled typography.
private struct ScaledMenuFace: View {
    var title: String
    var symbol: String? = nil
    var dynamicTypeSize: DynamicTypeSize
    var showsChevron = true
    var body: some View {
        HStack(spacing: DS.Space.xs) {
            if let symbol {
                Image(systemName: symbol)
                    .font(DS.Font.scaled(size: DS.Font.pageSubtitleSize, weight: .medium, dynamicTypeSize: dynamicTypeSize))
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(DS.Font.scaled(size: DS.Font.pageSubtitleSize, weight: .medium, dynamicTypeSize: dynamicTypeSize))
                .foregroundStyle(.primary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
            if showsChevron {
                Image(systemName: "chevron.up.chevron.down")
                    .font(DS.Font.scaled(size: DS.Font.caption2Size, weight: .semibold, dynamicTypeSize: dynamicTypeSize))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// A System-Settings-like row: scaled label on the left and a real macOS pop-up menu on the
/// right. Unlike the native Picker face, the current value grows with the app's accessibility
/// text scale and wraps instead of truncating at accessibility-5.
struct ScaledMenuPicker<Value: Hashable>: View {
    var title: String
    @Binding var selection: Value
    var options: [(title: String, value: Value)]
    var showsLabel = true
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var body: some View {
        let selectedTitle = options.first { $0.value == selection }?.title ?? title
        if showsLabel && dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                menuLabel
                menu(selectedTitle: selectedTitle)
            }
        } else {
            HStack(alignment: .center, spacing: DS.Space.m) {
                if showsLabel { menuLabel.frame(maxWidth: .infinity, alignment: .leading) }
                menu(selectedTitle: selectedTitle)
            }
        }
    }
    private var menuLabel: some View {
        Text(title)
            .dsFont(size: DS.Font.pageSubtitleSize)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityHidden(true)
    }
    private func menu(selectedTitle: String) -> some View {
        Menu {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                Button {
                    selection = option.value
                } label: {
                    if option.value == selection { Label(option.title, systemImage: "checkmark") }
                    else { Text(option.title) }
                }
            }
        } label: {
            ScaledMenuFace(title: selectedTitle, dynamicTypeSize: dynamicTypeSize)
        }
        .tint(nil)
        .accessibilityLabel(title)
        .accessibilityValue(selectedTitle)
    }
}

/// A small scaled choice group for places where a segmented control used to freeze its labels.
/// It keeps the same one-of-two/one-of-few semantics, but wraps at accessibility sizes and exposes
/// the selected state both visually and to VoiceOver.
struct ScaledChoiceChips<Value: Hashable>: View {
    var title: String
    @Binding var selection: Value
    var options: [(title: String, value: Value)]
    @Environment(\.cardHue) private var cardHue
    var body: some View {
        FlowLayout(spacing: DS.Space.xs, lineSpacing: DS.Space.xs) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                Button(option.title) { selection = option.value }
                    .buttonStyle(PillButtonStyle(color: cardHue, prominent: option.value == selection))
                    .controlSize(.small)
                    .accessibilityLabel(option.title)
                    .accessibilityAddTraits(option.value == selection ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// Date/time entry with a real AppKit date picker underneath. SwiftUI's macOS DatePicker freezes
/// its text-field font at the default control size; setting the underlying control's font keeps
/// the native editing and stepper behaviour while letting the visible value follow the app text scale.
struct ScaledDatePicker: View {
    var title: String
    @Binding var selection: Date
    var range: ClosedRange<Date>? = nil
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                label
                AppKitScaledDatePicker(title: title, selection: $selection, range: range)
            }
        } else {
            HStack(alignment: .center, spacing: DS.Space.m) {
                label.frame(maxWidth: .infinity, alignment: .leading)
                AppKitScaledDatePicker(title: title, selection: $selection, range: range)
            }
        }
    }
    private var label: some View {
        Text(title)
            .dsFont(size: DS.Font.pageSubtitleSize)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityHidden(true)
    }
}

private struct AppKitScaledDatePicker: NSViewRepresentable {
    var title: String
    @Binding var selection: Date
    var range: ClosedRange<Date>?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.isEnabled) private var isEnabled
    final class Coordinator: NSObject {
        var selection: Binding<Date>
        init(selection: Binding<Date>) { self.selection = selection }
        @objc func dateChanged(_ sender: NSDatePicker) { selection.wrappedValue = sender.dateValue }
    }
    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }
    func makeNSView(context: Context) -> NSDatePicker {
        let picker = NSDatePicker()
        picker.datePickerStyle = .textFieldAndStepper
        picker.datePickerElements = [.yearMonthDay, .hourMinute]
        picker.target = context.coordinator
        picker.action = #selector(Coordinator.dateChanged(_:))
        picker.setAccessibilityLabel(title)
        return picker
    }
    func updateNSView(_ picker: NSDatePicker, context: Context) {
        context.coordinator.selection = $selection
        if abs(picker.dateValue.timeIntervalSince(selection)) > 0.5 { picker.dateValue = selection }
        picker.minDate = range?.lowerBound
        picker.maxDate = range?.upperBound
        picker.font = NSFont.systemFont(ofSize: DS.Font.pageSubtitleSize * DS.Font.typeScale(dynamicTypeSize))
        picker.isEnabled = isEnabled
        picker.setAccessibilityLabel(title)
        picker.invalidateIntrinsicContentSize()
    }
}

/// A menu action button with a scaled persistent title. The menu contents stay in the platform
/// menu font (they are a transient system menu), while the button in the settings/page surface
/// follows large text.
struct ScaledMenuButton<Content: View>: View {
    var title: String
    var symbol: String?
    var content: Content
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    init(title: String, symbol: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.symbol = symbol
        self.content = content()
    }
    var body: some View {
        Menu {
            content
        } label: {
            ScaledMenuFace(title: title, symbol: symbol, dynamicTypeSize: dynamicTypeSize)
        }
        .tint(nil)
        .accessibilityLabel(title)
    }
}
