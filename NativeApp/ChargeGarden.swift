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
        static let statValue = SwiftUI.Font.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit()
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
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.cardAccent) private var cardAccent
    func body(content: Content) -> some View {
        let dark = colorScheme == .dark
        content
            .background {
                RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                    .fill(DS.cardFill(dark: dark))
                RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                    .strokeBorder(
                        hovered && !reduceMotion ? cardAccent.opacity(0.38) : DS.hairline(dark: dark),
                        lineWidth: 1)
            }
            .shadow(color: Color.black.opacity(dark ? 0.18 : 0.045), radius: dark ? 3 : 2, x: 0, y: 1)
    }
}

extension View {
    func cardSurface(hovered: Bool = false) -> some View { modifier(CardSurface(hovered: hovered)) }
}

/// The card's symbol in a small tinted tile, so every card header has the same anchor.
struct SymbolTile: View {
    var symbol: String
    var size: CGFloat = 22
    @Environment(\.cardAccent) private var cardAccent
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(cardAccent)
            .frame(width: size, height: size)
            .background(cardAccent.opacity(0.15), in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct CareCard<Content: View>: View {
    var title: String
    var symbol: String
    @ViewBuilder var content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.cardDensity) private var density
    @State private var hovered = false
    var body: some View {
        let compact = density == .compact
        VStack(alignment: .leading, spacing: compact ? DS.Space.s + 2 : DS.Space.m) {
            HStack(spacing: DS.Space.s) {
                SymbolTile(symbol: symbol, size: compact ? 18 : 22)
                Text(title).font(compact ? DS.Font.compactCardTitle : DS.Font.cardTitle)
                    .accessibilityAddTraits(.isHeader)
            }
            content()
        }.frame(maxWidth: .infinity, alignment: .leading).padding(compact ? DS.Space.m : DS.Space.l)
            .cardSurface(hovered: hovered && !reduceMotion)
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
    @ViewBuilder var accessory: () -> Accessory
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Space.m) {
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
    init(title: String, subtitle: String? = nil) { self.init(title: title, subtitle: subtitle) { EmptyView() } }
}

/// Settings rows read like System Settings: the label on the left, a small switch on the right.
/// The label stays attached to the switch for VoiceOver.
struct SettingsSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: DS.Space.m) {
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
        }
    }
}

/// One headline number with a label, used in the dashboard hero.
struct StatTile: View {
    var label: String
    var value: String
    var detail: String?
    var symbol: String
    var tint: Color? = nil
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(label, systemImage: symbol)
                .font(DS.Font.statLabel)
                .foregroundStyle(.secondary)
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
            Text(value)
                .font(DS.Font.statValue)
                .foregroundStyle(tint ?? .primary)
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
        .background(DS.insetFill(dark: colorScheme == .dark), in: RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
