import SwiftUI
import AppKit

private struct CardAccentKey: EnvironmentKey {
    static let defaultValue = Color(red: 0.54, green: 0.85, blue: 0.61)
}
extension EnvironmentValues {
    /// The app's user-configurable accent as a real environment value: `Color.accentColor`
    /// does not follow `.tint()` (it resolves to the macOS system accent), so any decorative
    /// use of the brand accent reads it from here instead.
    var cardAccent: Color {
        get { self[CardAccentKey.self] }
        set { self[CardAccentKey.self] = newValue }
    }
}

extension BatteryModel {
    var accentColor: Color { switch state.preferences.accent { case "blue": return .cyan; case "orange": return .orange; case "purple": return .purple; default: return Color(red: 0.54, green: 0.85, blue: 0.61) } }
}

// MARK: - Design system

/// The app's visual vocabulary in one place: an 4-pt spacing scale, two corner radii, a small
/// type scale and the surface colours. Every card, page header and row reads from here so the
/// dashboard, the settings pages and the popover look like one product in light and dark.
enum DS {
    enum Space {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }
    enum Radius {
        static let card: CGFloat = 14
        static let control: CGFloat = 8
        static let tile: CGFloat = 10
    }
    enum Font {
        static let pageTitle = SwiftUI.Font.system(size: 22, weight: .bold)
        static let pageSubtitle = SwiftUI.Font.system(size: 13)
        static let cardTitle = SwiftUI.Font.system(size: 13, weight: .semibold)
        static let compactCardTitle = SwiftUI.Font.system(size: 12, weight: .semibold)
        static let hero = SwiftUI.Font.system(size: 46, weight: .bold, design: .rounded).monospacedDigit()
        static let statValue = SwiftUI.Font.system(size: 19, weight: .bold, design: .rounded).monospacedDigit()
        static let statLabel = SwiftUI.Font.system(size: 11, weight: .medium)
        static let sectionLabel = SwiftUI.Font.system(size: 11, weight: .semibold)
    }
    /// Window and card backgrounds. Cards sit one step above the window in both themes, so
    /// elevation reads from contrast rather than heavy shadows.
    static func windowBackground(dark: Bool) -> Color { dark ? Color(white: 0.115) : Color(red: 0.955, green: 0.958, blue: 0.962) }
    static func cardFill(dark: Bool) -> Color { dark ? Color(white: 0.165) : .white }
    static func hairline(dark: Bool) -> Color { dark ? Color.white.opacity(0.08) : Color.black.opacity(0.075) }
    static func insetFill(dark: Bool) -> Color { dark ? Color.white.opacity(0.055) : Color.black.opacity(0.035) }
}

/// Every kind of information has its own colour, used the same way everywhere: card headers,
/// sidebar icons, stat tiles and charts. Green is charge, blue is time, pink is health, orange
/// is heat, amber is power, indigo is cycles and sleep, purple is insights.
enum Hue {
    static let charge = Color(red: 0.20, green: 0.80, blue: 0.47)
    static let time = Color(red: 0.20, green: 0.56, blue: 1.00)
    static let health = Color(red: 1.00, green: 0.29, blue: 0.48)
    static let heat = Color(red: 1.00, green: 0.52, blue: 0.16)
    static let power = Color(red: 1.00, green: 0.72, blue: 0.08)
    static let cycles = Color(red: 0.40, green: 0.38, blue: 1.00)
    static let insights = Color(red: 0.66, green: 0.36, blue: 1.00)
    static let adapter = Color(red: 0.06, green: 0.74, blue: 0.76)
    static let sleep = Color(red: 0.36, green: 0.40, blue: 0.98)
    static let automation = Color(red: 1.00, green: 0.33, blue: 0.33)
    static let settings = Color(red: 0.42, green: 0.50, blue: 0.66)
    static let help = Color(red: 0.10, green: 0.70, blue: 0.96)
    static let appearance = Color(red: 0.93, green: 0.32, blue: 0.80)

    /// A slightly deeper partner for gradients, so tiles read as lit from the top.
    static func deep(_ color: Color) -> Color {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .systemGray
        return Color(red: ns.redComponent * 0.78, green: ns.greenComponent * 0.78, blue: ns.blueComponent * 0.86)
    }

    /// The colour of a card from what it shows. Titles disambiguate shared symbols.
    static func of(title: String, symbol: String) -> Color {
        switch title {
        case "Battery Cycles", "Cycle Count": return cycles
        case "Task history", "Schedules": return automation
        case "Charging Helper": return settings
        case "Charging Today": return charge
        case "Energy Use", "Apps Using Significant Energy", "High Usage Apps": return power
        default: break
        }
        let rules: [(String, Color)] = [
            ("heart", health), ("cross.case", health), ("thermometer", heat), ("battery", charge), ("leaf", charge), ("percent", charge),
            ("bolt.badge", charge), ("powerplug", adapter), ("externaldrive", adapter), ("bolt", power), ("lightbulb", power),
            ("arrow.triangle.branch", power), ("waveform", power), ("moon", sleep), ("clock.arrow", cycles), ("gauge", cycles),
            ("slider.vertical", cycles), ("calendar", automation), ("alarm", automation), ("command", automation),
            ("chart", insights), ("sparkles", insights), ("clock", time), ("paperplane", time), ("laptopcomputer", time),
            ("square.and.arrow", time), ("paintpalette", appearance), ("questionmark", help), ("list.bullet", help),
            ("menubar", help), ("rectangle", help), ("square.grid", help), ("line.3", help), ("plus", charge)
        ]
        return rules.first { symbol.hasPrefix($0.0) || symbol.contains($0.0) }?.1 ?? settings
    }
}

private struct CardHueKey: EnvironmentKey { static let defaultValue: Color? = nil }
extension EnvironmentValues {
    /// Set by a card for its own content, so nested controls can pick up the card's colour.
    var cardHue: Color? {
        get { self[CardHueKey.self] }
        set { self[CardHueKey.self] = newValue }
    }
}

/// Cards in the popover are tighter than on the dashboard: less padding, a smaller title.
enum CardDensity { case regular, compact }
private struct CardDensityKey: EnvironmentKey { static let defaultValue = CardDensity.regular }
extension EnvironmentValues {
    var cardDensity: CardDensity {
        get { self[CardDensityKey.self] }
        set { self[CardDensityKey.self] = newValue }
    }
}

/// Neutral card surface shared by every card in the dashboard, popover and pages.
/// The accent color is reserved for interactive elements, so surfaces stay quiet:
/// a flat fill one step above the window, a hairline border and a barely-there shadow.
struct CardSurface: ViewModifier {
    var hovered = false
    /// A faint wash of the card's colour from the top edge; nil keeps the card neutral.
    var hue: Color? = nil
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.cardAccent) private var cardAccent
    func body(content: Content) -> some View {
        let dark = colorScheme == .dark
        content
            .background {
                RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                    .fill(DS.cardFill(dark: dark))
                if let hue {
                    RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                        .fill(LinearGradient(colors: [hue.opacity(dark ? 0.16 : 0.10), hue.opacity(0)], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.55)))
                }
                RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                    .strokeBorder(
                        hovered && !reduceMotion ? (hue ?? cardAccent).opacity(0.5) : (hue.map { $0.opacity(dark ? 0.22 : 0.18) } ?? DS.hairline(dark: dark)),
                        lineWidth: 1)
            }
            .shadow(color: Color.black.opacity(dark ? 0.18 : 0.045), radius: dark ? 3 : 2, x: 0, y: 1)
    }
}

extension View {
    func cardSurface(hovered: Bool = false, hue: Color? = nil) -> some View { modifier(CardSurface(hovered: hovered, hue: hue)) }
}

/// The card's symbol in a small tinted tile, so every card header has the same anchor.
struct SymbolTile: View {
    var symbol: String
    var size: CGFloat = 22
    var color: Color? = nil
    @Environment(\.cardAccent) private var cardAccent
    var body: some View {
        let hue = color ?? cardAccent
        Image(systemName: symbol)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.18), radius: 0.5, y: 0.5)
            .frame(width: size, height: size)
            .background(LinearGradient(colors: [hue, Hue.deep(hue)], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
            .accessibilityHidden(true)
    }
}

struct CareCard<Content: View>: View {
    var title: String
    var symbol: String
    /// nil picks the card's colour from its title and symbol (`Hue.of`).
    var hue: Color? = nil
    @ViewBuilder var content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.cardDensity) private var density
    @State private var hovered = false
    var body: some View {
        let compact = density == .compact
        let color = hue ?? Hue.of(title: title, symbol: symbol)
        VStack(alignment: .leading, spacing: compact ? DS.Space.s + 2 : DS.Space.m) {
            HStack(spacing: DS.Space.s) {
                SymbolTile(symbol: symbol, size: compact ? 20 : 24, color: color)
                Text(title).font(compact ? DS.Font.compactCardTitle : DS.Font.cardTitle)
                    .accessibilityAddTraits(.isHeader)
            }
            content().environment(\.cardHue, color)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(compact ? DS.Space.m : DS.Space.l)
            .cardSurface(hovered: hovered && !reduceMotion, hue: color)
            .animation(reduceMotion ? nil : Motion.gentle, value: hovered)
            .onHover { hovered = $0 }
    }
}

/// Label/value rows with hairline separators: the shared look of every spec table.
struct SpecRows: View {
    var rows: [(String, String)]
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, item in
                HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
                    Text(item.0).foregroundStyle(.secondary)
                    Spacer(minLength: DS.Space.s)
                    Text(item.1).monospacedDigit().fontWeight(.medium).multilineTextAlignment(.trailing)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                .font(.caption)
                .padding(.vertical, 6)
                if index < rows.count - 1 {
                    Rectangle().fill(DS.hairline(dark: colorScheme == .dark)).frame(height: 1)
                }
            }
        }
    }
}

/// Title, one line of context and an optional trailing control at the top of every page.
struct PageHeader<Accessory: View>: View {
    var title: String
    var subtitle: String?
    var symbol: String? = nil
    var color: Color? = nil
    @ViewBuilder var accessory: () -> Accessory
    var body: some View {
        HStack(alignment: .center, spacing: DS.Space.m) {
            if let symbol { SymbolTile(symbol: symbol, size: 40, color: color) }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(DS.Font.pageTitle).accessibilityAddTraits(.isHeader)
                if let subtitle { Text(subtitle).font(DS.Font.pageSubtitle).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: DS.Space.m)
            accessory()
        }
    }
}
extension PageHeader where Accessory == EmptyView {
    init(title: String, subtitle: String? = nil, symbol: String? = nil, color: Color? = nil) {
        self.init(title: title, subtitle: subtitle, symbol: symbol, color: color) { EmptyView() }
    }
}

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
    func makeBody(configuration: Configuration) -> some View {
        let dark = colorScheme == .dark
        let color = configuration.role == .destructive ? Hue.automation : (self.color ?? cardHue ?? Hue.settings)
        // Small controls (the popover) drop the icon so three actions still fit on one row.
        let small = controlSize == .small || controlSize == .mini
        Group {
            if small { configuration.label.labelStyle(.titleOnly) } else { configuration.label.labelStyle(.titleAndIcon) }
        }
            .font(.system(size: small ? 11.5 : 12, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, small ? 10 : 12)
            .padding(.vertical, small ? 5 : 6)
            .foregroundStyle(prominent ? Color.white : (dark ? color : Hue.deep(color)))
            .background {
                if prominent {
                    Capsule().fill(LinearGradient(colors: [color, Hue.deep(color)], startPoint: .top, endPoint: .bottom))
                } else {
                    Capsule().fill(color.opacity(dark ? 0.20 : 0.14))
                }
            }
            .overlay(Capsule().strokeBorder(color.opacity(prominent ? 0 : 0.35), lineWidth: 1))
            .contentShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.78 : 1) : 0.4)
            .scaleEffect(configuration.isPressed && !reduce ? 0.97 : 1)
            .animation(reduce ? nil : .snappy(duration: 0.14), value: configuration.isPressed)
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
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
            SettingsSwitch(configuration: configuration)
        }
        .padding(.vertical, 3)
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

/// One headline number with a label, used in the dashboard hero.
struct StatTile: View {
    var label: String
    var value: String
    var detail: String?
    var symbol: String
    var color: Color = Hue.settings
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        let dark = colorScheme == .dark
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(LinearGradient(colors: [color, Hue.deep(color)], startPoint: .top, endPoint: .bottom), in: Circle())
                    .accessibilityHidden(true)
                Text(label)
                    .font(DS.Font.statLabel)
                    .foregroundStyle(dark ? color : Hue.deep(color))
                    .lineLimit(1)
            }
            Text(value)
                .font(DS.Font.statValue)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.numericText())
            if let detail {
                Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DS.Space.m)
        .padding(.vertical, 10)
        .background(LinearGradient(colors: [color.opacity(dark ? 0.24 : 0.16), color.opacity(dark ? 0.10 : 0.06)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous).strokeBorder(color.opacity(dark ? 0.30 : 0.22), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

/// Cards of different heights packed into columns: each card goes under the shortest column,
/// so a short card never leaves a hole beside a tall one the way a row-aligned grid does.
/// Placement is greedy in the given order, so the reading order stays left-to-right, top-down,
/// and VoiceOver follows the widget order unchanged.
struct MasonryLayout: Layout {
    var columns = 2
    var spacing: CGFloat = DS.Space.l

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = Self.width(proposal)
        return CGSize(width: width, height: arrange(width: width, subviews: subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let arrangement = arrange(width: bounds.width, subviews: subviews)
        for (index, frame) in arrangement.frames.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading,
                                  proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }

    private static func width(_ proposal: ProposedViewSize) -> CGFloat {
        guard let width = proposal.width, width.isFinite else { return 720 }
        return max(0, width)
    }

    /// Frames for every subview and the total height. Ties go to the leftmost column.
    func arrange(width: CGFloat, subviews: Subviews) -> (frames: [CGRect], height: CGFloat) {
        let count = max(1, columns)
        let columnWidth = max(0, (width - spacing * CGFloat(count - 1)) / CGFloat(count))
        var bottoms = Array(repeating: CGFloat(0), count: count)
        var used = Array(repeating: false, count: count)
        var frames: [CGRect] = []
        frames.reserveCapacity(subviews.count)
        for subview in subviews {
            let height = subview.sizeThatFits(ProposedViewSize(width: columnWidth, height: nil)).height
            var column = 0
            for candidate in 1..<count where bottoms[candidate] < bottoms[column] { column = candidate }
            let y = used[column] ? bottoms[column] + spacing : 0
            frames.append(CGRect(x: CGFloat(column) * (columnWidth + spacing), y: y, width: columnWidth, height: height))
            bottoms[column] = y + height
            used[column] = true
        }
        return (frames, bottoms.max() ?? 0)
    }
}

/// A labelled progress bar toward a fixed count, for things that are still being collected.
struct CollectingProgress: View {
    var label: String
    var done: Int
    var total: Int
    var color: Color
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        let fraction = total > 0 ? min(1, max(0, Double(done) / Double(total))) : 0
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).font(.caption.weight(.medium))
                Spacer(minLength: DS.Space.s)
                Text("\(min(done, total)) of \(total) days").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(DS.insetFill(dark: colorScheme == .dark))
                    Capsule()
                        .fill(LinearGradient(colors: [color, Hue.deep(color)], startPoint: .leading, endPoint: .trailing))
                        .frame(width: fraction > 0 ? max(6, proxy.size.width * fraction) : 0)
                }
            }
            .frame(height: 6)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(min(done, total)) of \(total) days collected")
    }
}
