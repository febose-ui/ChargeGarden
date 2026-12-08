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

/// The app's visual vocabulary in one place: a 4-pt spacing scale with a 2-pt micro-step
/// reserved for control interiors, two corner radii, a small type scale and the surface colours.
/// Every card, page header and row reads from here so the dashboard, the settings pages and the
/// popover look like one product in light and dark.
enum DS {
    enum Space {
        static let none: CGFloat = 0
        /// Micro-step for the inside of compact chips and tightly ruled rows, not page layout.
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }
    /// Semantic control and card insets. They are composed from `Space` so compact controls keep
    /// their density without each view inventing a nearby number.
    enum Inset {
        static let rowVertical = Space.xs + Space.xxs
        static let rowVerticalTight = Space.xs
        static let controlHorizontal = Space.m
        static let controlHorizontalCompact = Space.s + Space.xxs
        static let controlVertical = Space.xs + Space.xxs
        static let controlVerticalCompact = Space.xs
        static let chipHorizontal = Space.s + Space.xxs
        static let chipVertical = Space.xs
        static let miniChipHorizontal = Space.xs + Space.xxs
        static let miniChipVertical = Space.xxs
        static let badge = Space.xs
        static let badgeCompact = Space.xxs
        static let tileVertical = Space.s + Space.xxs
        static let callout = Space.m + Space.xxs
    }
    /// App chrome measurements shared by the main window, sheets and sidebar. Keeping these
    /// distinct from control insets makes it clear which values shape the window itself.
    enum Layout {
        static let pageHorizontal = Space.xl + Space.xs
        static let pageTop = Space.xl
        static let pageBottom = Space.xl + Space.xs
        static let sidebarBrandHorizontal = Space.m + Space.xxs
        static let sidebarBrandTop = Space.l
        static let sidebarBrandBottom = Space.m
        static let sidebarContentHorizontal = Space.s + Space.xxs
        static let sidebarRowHorizontal = Space.s
        static let sidebarRowVertical = Space.xs + Space.xxs
        static let footerHorizontal = Space.l + Space.xs
        static let footerTop = Space.xxs
        static let footerBottom = Space.s + Space.xxs
        static let sheetPadding = Space.xl
        static let onboardingPadding = Space.xl + Space.xs
    }
    enum Radius {
        static let card: CGFloat = 14
        static let control: CGFloat = 8
        static let tile: CGFloat = 10
        /// Inset chips and wells nested inside a card.
        static let inset: CGFloat = 9
        /// Small inline pills (status chips, legend swatches).
        static let chip: CGFloat = 6
        /// Segmented picker rows that sit between a tile and a card.
        static let picker: CGFloat = 12
        /// Legend keys and other tiny decorative swatches.
        static let micro: CGFloat = 2
        /// The battery terminal nub and similarly small silhouette details.
        static let terminal: CGFloat = 1.5
        /// One-point canvas details whose rounding is purely geometric.
        static let hairline: CGFloat = 1
    }
    enum Font {
        static let pageTitleSize: CGFloat = 22
        static let pageSubtitleSize: CGFloat = 13
        static let cardTitleSize: CGFloat = 13
        static let compactCardTitleSize: CGFloat = 12
        static let statValueSize: CGFloat = 19
        static let statLabelSize: CGFloat = 11
        static let sectionLabelSize: CGFloat = 11
        static let cardHeadlineSize: CGFloat = 15
        static let rowDetailSize: CGFloat = 12
        static let captionSize: CGFloat = 11
        static let caption2Size: CGFloat = 10
        static let popoverValueSize: CGFloat = 24
        static let popoverRowSize: CGFloat = 11.5
        static let actionLabelSize: CGFloat = 12
        static let actionLabelSmallSize: CGFloat = 11.5
        static let batteryIconCompactSize: CGFloat = 8.5
        static let batteryIconSize: CGFloat = 9.5
        static let batteryValueCompactSize: CGFloat = 10
        static let batteryValueSize: CGFloat = 11
        static let batteryBadgeCompactSize: CGFloat = 9
        static let batteryBadgeSize: CGFloat = 10
        static let heroSize: CGFloat = 46
        static let chartHeadlineSize: CGFloat = 32
        static let chartCaptionSize: CGFloat = 15
        static let gaugeValueSize: CGFloat = 24
        static let heroStatusSize: CGFloat = 28
        static let flowTileSize: CGFloat = 11
        static let flowLabelSize: CGFloat = 10
        static let flowValueSize: CGFloat = 13
        static let flowBadgeSize: CGFloat = 9
        static let presetBadgeSize: CGFloat = 10
        static let diagnosticsSize: CGFloat = 10
        static let sessionBadgeSize: CGFloat = 9
        static let snapshotLabelSize: CGFloat = 8
        static let emptyBadgeSymbolSize: CGFloat = 13
        static let statBadgeSymbolSize: CGFloat = 10

        static let pageTitle = SwiftUI.Font.system(size: pageTitleSize, weight: .bold)
        static let pageSubtitle = SwiftUI.Font.system(size: pageSubtitleSize)
        static let cardTitle = SwiftUI.Font.system(size: cardTitleSize, weight: .semibold)
        static let compactCardTitle = SwiftUI.Font.system(size: compactCardTitleSize, weight: .semibold)
        static let hero = SwiftUI.Font.system(size: heroSize, weight: .bold, design: .rounded).monospacedDigit()
        static let statValue = SwiftUI.Font.system(size: statValueSize, weight: .bold, design: .rounded).monospacedDigit()
        static let statLabel = SwiftUI.Font.system(size: statLabelSize, weight: .medium)
        static let sectionLabel = SwiftUI.Font.system(size: sectionLabelSize, weight: .semibold)
        static let cardHeadline = SwiftUI.Font.system(size: cardHeadlineSize, weight: .semibold)
        static let rowDetail = SwiftUI.Font.system(size: rowDetailSize)
        static let sidebarRowSize: CGFloat = 13
        static let chartHeadline = SwiftUI.Font.system(size: chartHeadlineSize, weight: .bold, design: .rounded)
        static let chartCaption = SwiftUI.Font.system(size: chartCaptionSize, weight: .medium, design: .rounded)
        static let popoverValue = SwiftUI.Font.system(size: popoverValueSize, weight: .bold, design: .rounded).monospacedDigit()
        static let popoverRow = SwiftUI.Font.system(size: popoverRowSize, weight: .semibold)
        static let gaugeValue = SwiftUI.Font.system(size: gaugeValueSize, weight: .bold)
        static let heroStatus = SwiftUI.Font.system(size: heroStatusSize, weight: .bold, design: .rounded)
        static let flowTile = SwiftUI.Font.system(size: flowTileSize, weight: .bold)
        static let flowLabel = SwiftUI.Font.system(size: flowLabelSize, weight: .medium)
        static let flowValue = SwiftUI.Font.system(size: flowValueSize, weight: .semibold, design: .rounded).monospacedDigit()
        static let flowBadge = SwiftUI.Font.system(size: flowBadgeSize, weight: .heavy)
        static let presetBadge = SwiftUI.Font.system(size: presetBadgeSize, weight: .bold)
        static let diagnostics = SwiftUI.Font.system(size: diagnosticsSize, design: .monospaced)
        /// Compact battery-bar typography; the size steps are one visual family, not ad hoc values.
        static func batteryIcon(compact: Bool) -> SwiftUI.Font { SwiftUI.Font.system(size: compact ? batteryIconCompactSize : batteryIconSize, weight: .bold) }
        static func batteryValue(compact: Bool) -> SwiftUI.Font { SwiftUI.Font.system(size: compact ? batteryValueCompactSize : batteryValueSize, weight: .semibold, design: .rounded).monospacedDigit() }
        static func batteryBadge(compact: Bool) -> SwiftUI.Font { SwiftUI.Font.system(size: compact ? batteryBadgeCompactSize : batteryBadgeSize, weight: .medium).monospacedDigit() }
        static let sessionBadge = SwiftUI.Font.system(size: sessionBadgeSize, weight: .bold)
        static let snapshotLabel = SwiftUI.Font.system(size: snapshotLabelSize)
        static let codeCaption = SwiftUI.Font.system(.caption, design: .monospaced)
        static let emptyBadgeSymbol = SwiftUI.Font.system(size: emptyBadgeSymbolSize, weight: .semibold)
        static let statBadgeSymbol = SwiftUI.Font.system(size: statBadgeSymbolSize, weight: .bold)
        static func actionLabel(small: Bool) -> SwiftUI.Font { SwiftUI.Font.system(size: small ? actionLabelSmallSize : actionLabelSize, weight: .semibold) }
        static func symbolGlyph(tileSize: CGFloat) -> SwiftUI.Font { SwiftUI.Font.system(size: tileSize * 0.5, weight: .semibold) }

        /// Dynamic Type does not scale fonts automatically in a macOS SwiftUI view. These compact-surface
        /// proportions keep text meaningfully larger without letting one label consume the whole popover;
        /// they are applied manually when the environment carries an accessibility size.
        static func typeScale(_ size: DynamicTypeSize) -> CGFloat {
            switch size {
            case .xSmall: return 0.82
            case .small: return 0.88
            case .medium: return 0.94
            case .large: return 1
            case .xLarge: return 1.06
            case .xxLarge: return 1.12
            case .xxxLarge: return 1.18
            case .accessibility1: return 1.25
            case .accessibility2: return 1.35
            case .accessibility3: return 1.45
            case .accessibility4: return 1.55
            case .accessibility5: return 1.65
            @unknown default: return 1
            }
        }
        static func scaled(size: CGFloat, weight: SwiftUI.Font.Weight = .regular, design: SwiftUI.Font.Design = .default,
                           dynamicTypeSize: DynamicTypeSize) -> SwiftUI.Font {
            SwiftUI.Font.system(size: size * typeScale(dynamicTypeSize), weight: weight, design: design)
        }
    }
    /// Window and card backgrounds. Cards sit one step above the window in both themes, so
    /// elevation reads from contrast rather than heavy shadows.
    static func windowBackground(dark: Bool) -> Color { dark ? Color(white: 0.115) : Color(red: 0.955, green: 0.958, blue: 0.962) }
    static func cardFill(dark: Bool) -> Color { dark ? Color(white: 0.165) : .white }
    static func hairline(dark: Bool) -> Color { dark ? Color.white.opacity(0.08) : Color.black.opacity(0.075) }
    static func insetFill(dark: Bool) -> Color { dark ? Color.white.opacity(0.055) : Color.black.opacity(0.035) }
}


private struct AccessibilityScaledFont: ViewModifier {
    var size: CGFloat
    var weight: SwiftUI.Font.Weight = .regular
    var design: SwiftUI.Font.Design = .default
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    func body(content: Content) -> some View {
        content.font(DS.Font.scaled(size: size, weight: weight, design: design, dynamicTypeSize: dynamicTypeSize))
    }
}

extension View {
    /// A design-token font that still honours an accessibility Dynamic Type size on macOS.
    func dsFont(size: CGFloat, weight: SwiftUI.Font.Weight = .regular, design: SwiftUI.Font.Design = .default) -> some View {
        modifier(AccessibilityScaledFont(size: size, weight: weight, design: design))
    }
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

    /// Every palette colour, for the contrast checks.
    static let all: [Color] = [charge, time, health, heat, power, cycles, insights, adapter, sleep, automation, settings, help, appearance]
}

/// WCAG 2 contrast maths in sRGB, shared by the views and the headless contrast checks, so a
/// colour that is drawn is the colour that was checked. Text needs 4.5:1 against what is
/// behind it; symbols and other meaningful graphics need 3:1.
enum Contrast {
    static let text = 4.5
    static let graphic = 3.0

    struct RGB: Equatable {
        var r: Double, g: Double, b: Double
        static let white = RGB(r: 1, g: 1, b: 1)
        static let black = RGB(r: 0, g: 0, b: 0)
        init(r: Double, g: Double, b: Double) {
            func unit(_ x: Double) -> Double { x.isFinite ? min(1, max(0, x)) : 0 }
            self.r = unit(r); self.g = unit(g); self.b = unit(b)
        }
        init(white: Double) { self.init(r: white, g: white, b: white) }
        init(_ color: Color) {
            let ns = NSColor(color).usingColorSpace(.sRGB) ?? .gray
            self.init(r: Double(ns.redComponent), g: Double(ns.greenComponent), b: Double(ns.blueComponent))
        }
        var color: Color { Color(.sRGB, red: r, green: g, blue: b) }
        /// `self` moved toward `other` by `t` (0 keeps self, 1 is other).
        func mixed(with other: RGB, _ t: Double) -> RGB {
            RGB(r: r + (other.r - r) * t, g: g + (other.g - g) * t, b: b + (other.b - b) * t)
        }
        /// `self` drawn at `alpha` over `bottom`.
        func over(_ bottom: RGB, alpha: Double) -> RGB { bottom.mixed(with: self, alpha) }
        var luminance: Double {
            func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        }
    }

    static func ratio(_ a: RGB, _ b: RGB) -> Double {
        let (l1, l2) = (max(a.luminance, b.luminance), min(a.luminance, b.luminance))
        return (l1 + 0.05) / (l2 + 0.05)
    }

    /// `foreground` moved toward black (light mode) or white (dark mode) in small steps until it
    /// reaches `minimum` against `background`. A colour that already passes is returned unchanged.
    static func readable(_ foreground: RGB, on background: RGB, minimum: Double, dark: Bool) -> RGB {
        let target: RGB = dark ? .white : .black
        for step in 0...40 {
            let candidate = foreground.mixed(with: target, Double(step) / 40)
            if ratio(candidate, background) >= minimum { return candidate }
        }
        // Neither direction can fail both: the far end always exceeds 4.5:1 against a mid tone.
        return ratio(.white, background) > ratio(.black, background) ? .white : .black
    }

    /// A solid fill and the ink to draw on it (white where it can be, else near-black), with the
    /// fill darkened only as far as needed. `maxDarken` caps how far the hue may move before
    /// switching to dark ink, so amber stays amber instead of turning brown.
    static func solid(_ color: RGB, minimum: Double, maxDarken: Double = 0.36) -> (fill: RGB, ink: RGB) {
        for step in 0...36 {
            let t = Double(step) / 100
            guard t <= maxDarken else { break }
            let fill = color.mixed(with: .black, t)
            if ratio(.white, fill) >= minimum { return (fill, .white) }
        }
        let ink = RGB(white: 0.08)
        if ratio(ink, color) >= minimum { return (color, ink) }
        return (color.mixed(with: .black, 0.6), .white)
    }

    /// The top and bottom of a solid gradient tile and the symbol colour on it, at 3:1.
    static func tile(_ color: Color) -> (top: Color, bottom: Color, ink: Color) {
        let solid = solid(RGB(color), minimum: graphic)
        return (solid.fill.color, Hue.deep(solid.fill.color), solid.ink.color)
    }

    // MARK: Surfaces the app draws on

    static func window(dark: Bool) -> RGB { RGB(white: dark ? 0.115 : 0.958) }
    static func card(dark: Bool) -> RGB { RGB(white: dark ? 0.165 : 1) }
    /// The darkest/most saturated point of a card tinted with `hue`: the hero's top-left wash is
    /// the strongest tint any card uses, so text that passes here passes on every card.
    static func cardBackground(hue: Color?, dark: Bool) -> RGB {
        guard let hue else { return card(dark: dark) }
        return RGB(hue).over(card(dark: dark), alpha: dark ? 0.30 : 0.20)
    }
    /// A tinted chip, tile or pill drawn at `alpha` of its own colour on that card.
    static func tinted(_ color: Color, alpha: (dark: Double, light: Double), context: Color?, dark: Bool) -> RGB {
        RGB(color).over(cardBackground(hue: context ?? color, dark: dark), alpha: dark ? alpha.dark : alpha.light)
    }

    // MARK: Text and symbol colours used by the views

    /// Coloured text on a tinted pill, tile or node: the hue itself in dark mode, its deeper
    /// partner in light mode, moved further only if the pair would fall below 4.5:1.
    static func ink(_ color: Color, on background: RGB, dark: Bool) -> RGB {
        readable(dark ? RGB(color) : RGB(Hue.deep(color)), on: background, minimum: text, dark: dark)
    }
    /// Secondary text (small-caps labels, tile details) that still reaches 4.5:1.
    static func muted(on background: RGB, dark: Bool) -> RGB {
        readable(RGB(white: dark ? 0.66 : 0.42), on: background, minimum: text, dark: dark)
    }
    /// Background of the dashboard's power-flow strip at its strongest (hovered) tint.
    static func flowStrip(dark: Bool) -> RGB { RGB(Hue.power).over(window(dark: dark), alpha: 0.20) }

    static let pillAlpha = (dark: 0.20, light: 0.14)
    static let tileAlpha = (dark: 0.17, light: 0.105)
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
        let solid = Contrast.solid(Contrast.RGB(color ?? cardAccent), minimum: Contrast.graphic)
        Image(systemName: symbol)
            .font(DS.Font.symbolGlyph(tileSize: size))
            .foregroundStyle(solid.ink.color)
            .frame(width: size, height: size)
            .background(LinearGradient(colors: [solid.fill.color, Hue.deep(solid.fill.color)], startPoint: .top, endPoint: .bottom),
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
        VStack(alignment: .leading, spacing: compact ? DS.Inset.rowVertical : DS.Space.m) {
            HStack(spacing: DS.Space.s) {
                SymbolTile(symbol: symbol, size: compact ? 20 : 24, color: color)
                Text(title)
                    .dsFont(size: compact ? DS.Font.compactCardTitleSize : DS.Font.cardTitleSize, weight: .semibold)
                    .accessibilityAddTraits(.isHeader)
            }
            content().environment(\.cardHue, color)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(compact ? DS.Space.m : DS.Space.l)
            .cardSurface(hovered: hovered && !reduceMotion, hue: color)
            .animation(reduceMotion ? nil : Motion.gentle, value: hovered)
            .onHover { hovered = $0 }
    }
}

/// What a card or list shows when it has no data yet: the card's symbol as a tinted badge,
/// the message and an optional hint inside a quiet inset well. First-run and empty screens are
/// part of the product, not leftover captions, so every "nothing yet" shares one look. The
/// badge is decorative — the text carries the meaning — and stays out of the accessibility tree.
struct EmptyState: View {
    var symbol: String
    var message: String
    var hint: String? = nil
    @Environment(\.cardHue) private var cardHue
    @Environment(\.cardAccent) private var cardAccent
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        let dark = colorScheme == .dark
        let hue = cardHue ?? cardAccent
        let badge = Contrast.tinted(hue, alpha: Contrast.tileAlpha, context: cardHue, dark: dark)
        HStack(alignment: .center, spacing: DS.Space.m) {
            Image(systemName: symbol)
                .font(DS.Font.emptyBadgeSymbol)
                .foregroundStyle(Contrast.ink(hue, on: badge, dark: dark).color)
                .frame(width: 30, height: 30)
                .background(badge.color, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(message).dsFont(size: DS.Font.rowDetailSize).fixedSize(horizontal: false, vertical: true)
                if let hint { Text(hint).dsFont(size: DS.Font.captionSize).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
        }
        .padding(DS.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.insetFill(dark: dark), in: RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous))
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
                .dsFont(size: DS.Font.captionSize)
                .padding(.vertical, DS.Inset.rowVertical)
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

/// One headline number with a label, used in the dashboard hero.
struct StatTile: View {
    var label: String
    var value: String
    var detail: String?
    var symbol: String
    var color: Color = Hue.settings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.cardHue) private var cardHue
    var body: some View {
        let dark = colorScheme == .dark
        let background = Contrast.tinted(color, alpha: Contrast.tileAlpha, context: cardHue, dark: dark)
        let disc = Contrast.solid(Contrast.RGB(color), minimum: Contrast.graphic)
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(spacing: DS.Space.s) {
                Image(systemName: symbol)
                    .font(DS.Font.statBadgeSymbol)
                    .foregroundStyle(disc.ink.color)
                    .frame(width: 20, height: 20)
                    .background(LinearGradient(colors: [disc.fill.color, Hue.deep(disc.fill.color)], startPoint: .top, endPoint: .bottom), in: Circle())
                    .accessibilityHidden(true)
                Text(label)
                    .font(DS.Font.statLabel)
                    .foregroundStyle(Contrast.ink(color, on: background, dark: dark).color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Text(value)
                .font(DS.Font.statValue)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.numericText())
            if let detail {
                Text(detail).font(.caption2).foregroundStyle(Contrast.muted(on: background, dark: dark).color).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DS.Space.m)
        .padding(.vertical, DS.Inset.tileVertical)
        .background(LinearGradient(colors: [color.opacity(dark ? Contrast.tileAlpha.dark : Contrast.tileAlpha.light), color.opacity(dark ? 0.10 : 0.06)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous).strokeBorder(DS.hairline(dark: dark), lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(Self.spokenValue(value: value, detail: detail))
    }
    /// "2.0 h" reads as "2.0 hours"; a dash reads as "not available"; the detail follows.
    static func spokenValue(value: String, detail: String?) -> String {
        let spoken = value == "—" || value.isEmpty ? "not available" : value.replacingOccurrences(of: " h", with: " hours")
        return [spoken, detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// Cards of different heights packed into columns: each card goes under the shortest column,
/// so a short card never leaves a hole beside a tall one the way a row-aligned grid does.
/// Placement is greedy in the given order, so card tops never move up as the order advances:
/// the visual reading order stays the saved widget order, and VoiceOver (which follows the
/// subview order) reads the same sequence. Below two comfortable columns it falls back to one.
struct MasonryLayout: Layout {
    var columns = 2
    var spacing: CGFloat = DS.Space.l
    /// Narrower than this per column and the layout uses fewer columns.
    var minColumnWidth: CGFloat = 300

    /// The last arrangement and the width it was made for, so placing reuses the measurement
    /// made while sizing instead of measuring every card twice per layout pass. SwiftUI resets
    /// the cache whenever the subviews change.
    struct Cache {
        var width: CGFloat?
        var arrangement: (frames: [CGRect], height: CGFloat) = ([], 0)
    }
    func makeCache(subviews: Subviews) -> Cache { Cache() }
    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = Cache() }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let width = Self.width(proposal)
        return CGSize(width: width, height: arrangement(width: width, subviews: subviews, cache: &cache).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let arrangement = arrangement(width: bounds.width, subviews: subviews, cache: &cache)
        for (index, frame) in arrangement.frames.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading,
                                  proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }

    private static func width(_ proposal: ProposedViewSize) -> CGFloat {
        guard let width = proposal.width, width.isFinite else { return 720 }
        return max(0, width)
    }

    private func arrangement(width: CGFloat, subviews: Subviews, cache: inout Cache) -> (frames: [CGRect], height: CGFloat) {
        if cache.width == width, cache.arrangement.frames.count == subviews.count { return cache.arrangement }
        let result = arrange(width: width, subviews: subviews)
        cache = Cache(width: width, arrangement: result)
        return result
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (frames: [CGRect], height: CGFloat) {
        let count = Self.columnCount(width: width, maximum: columns, minColumnWidth: minColumnWidth, spacing: spacing)
        let columnWidth = Self.columnWidth(width: width, columns: count, spacing: spacing)
        let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: columnWidth, height: nil)).height }
        return Self.frames(heights: heights, width: width, columns: count, spacing: spacing)
    }

    /// How many columns fit at `minColumnWidth` each, between 1 and `maximum`.
    static func columnCount(width: CGFloat, maximum: Int, minColumnWidth: CGFloat, spacing: CGFloat) -> Int {
        let maximum = max(1, maximum)
        guard width.isFinite, width > 0, minColumnWidth > 0 else { return 1 }
        let fitting = Int(((width + spacing) / (minColumnWidth + spacing)).rounded(.down))
        return min(maximum, max(1, fitting))
    }

    static func columnWidth(width: CGFloat, columns: Int, spacing: CGFloat) -> CGFloat {
        let count = max(1, columns)
        guard width.isFinite else { return 0 }
        return max(0, (width - spacing * CGFloat(count - 1)) / CGFloat(count))
    }

    /// Frames for cards of the given heights, in order, and the total height. Each card goes
    /// where the next card can start highest up (an empty column starts at 0, a used one a gap
    /// below its last card); ties go to the leftmost column. That start only ever moves down,
    /// so tops follow the order even with zero-height cards. Negative or non-finite heights
    /// are treated as zero.
    static func frames(heights: [CGFloat], width: CGFloat, columns: Int, spacing: CGFloat) -> (frames: [CGRect], height: CGFloat) {
        let count = max(1, columns)
        let gap = spacing.isFinite ? max(0, spacing) : 0
        let columnWidth = columnWidth(width: width, columns: count, spacing: gap)
        var bottoms = Array(repeating: CGFloat(0), count: count)
        // Where the next card in each column would start.
        var starts = Array(repeating: CGFloat(0), count: count)
        var frames: [CGRect] = []
        frames.reserveCapacity(heights.count)
        for raw in heights {
            let height = raw.isFinite ? max(0, raw) : 0
            var column = 0
            for candidate in 1..<count where starts[candidate] < starts[column] { column = candidate }
            let y = starts[column]
            frames.append(CGRect(x: CGFloat(column) * (columnWidth + gap), y: y, width: columnWidth, height: height))
            bottoms[column] = y + height
            starts[column] = y + height + gap
        }
        return (frames, bottoms.max() ?? 0)
    }
}

/// A labelled progress bar toward a fixed count, for things that are still being collected.
/// The count is shown as text too, so the bar's colour and length are never the only signal.
struct CollectingProgress: View {
    var label: String
    var done: Int
    var total: Int
    var color: Color
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.cardHue) private var cardHue

    /// Clamped numbers for display: `shown` is within 0...total and `fraction` within 0...1.
    static func counts(done: Int, total: Int) -> (shown: Int, total: Int, fraction: Double) {
        let total = max(0, total)
        let shown = min(max(0, done), total)
        return (shown, total, total > 0 ? Double(shown) / Double(total) : 0)
    }

    var body: some View {
        let dark = colorScheme == .dark
        let counts = Self.counts(done: done, total: total)
        let background = Contrast.cardBackground(hue: cardHue, dark: dark)
        let fill = Contrast.readable(Contrast.RGB(color), on: background, minimum: Contrast.graphic, dark: dark)
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).font(.caption.weight(.medium))
                Spacer(minLength: DS.Space.s)
                Text("\(counts.shown) of \(counts.total) days").font(.caption.monospacedDigit())
                    .foregroundStyle(Contrast.muted(on: background, dark: dark).color)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(DS.insetFill(dark: dark))
                    Capsule()
                        .fill(fill.color)
                        .frame(width: counts.fraction > 0 ? min(proxy.size.width, max(6, proxy.size.width * counts.fraction)) : 0)
                }
            }
            .frame(height: 6)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(counts.shown) of \(counts.total) days collected")
    }
}
