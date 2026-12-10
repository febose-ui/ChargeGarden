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
        static let sessionBadge = SwiftUI.Font.system(size: sessionBadgeSize, weight: .bold)
        static let snapshotLabel = SwiftUI.Font.system(size: snapshotLabelSize)
        static let codeCaption = SwiftUI.Font.system(.caption, design: .monospaced)
        static let emptyBadgeSymbol = SwiftUI.Font.system(size: emptyBadgeSymbolSize, weight: .semibold)
        static let statBadgeSymbol = SwiftUI.Font.system(size: statBadgeSymbolSize, weight: .bold)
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
    static func hairline(dark: Bool, increaseContrast: Bool = false) -> Color {
        let base = dark ? 0.08 : 0.075
        return (dark ? Color.white : Color.black).opacity(strokeOpacity(base, increaseContrast: increaseContrast))
    }
    /// The system Increase Contrast display setting. Views strengthen hairlines,
    /// tracks and borders through `strokeOpacity` when it is on.
    static var increaseContrast: Bool {
        #if SELF_TEST
        if let overrideIncreaseContrast { return overrideIncreaseContrast }
        #endif
        return NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }
    #if SELF_TEST
    /// Test/render seam: simulates the system Increase Contrast setting, which SwiftUI
    /// environment keys cannot inject (they are read-only). Nil follows the real system.
    static var overrideIncreaseContrast: Bool? = nil
    #endif
    /// Strengthened alpha for hairlines and borders under Increase Contrast:
    /// faint 0.07–0.18 decoration becomes a legible 0.45+ boundary while already
    /// strong strokes (0.5+) stay unchanged.
    static func strokeOpacity(_ base: Double, increaseContrast: Bool) -> Double {
        increaseContrast ? min(1, max(base, 0.5)) : base
    }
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

/// Scales a semantic text style manually on macOS. At the default text size it resolves to the
/// semantic style itself — pixel-identical leading, weight and metrics, so nothing shifts for the
/// vast majority of users. Only when the user actually changes text size does it switch to the
/// measured point-size table times the type scale: the size table is NSFont.preferredFont's macOS
/// metrics (largeTitle 26, title 22, title2 17, title3 15, headline 13 semibold, body 13,
/// callout 12, subheadline 11, footnote/caption/caption2 10).
private struct AccessibilityScaledStyleFont: ViewModifier {
    var style: SwiftUI.Font.TextStyle
    var weight: SwiftUI.Font.Weight?
    var design: SwiftUI.Font.Design = .default
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    func body(content: Content) -> some View {
        let scale = DS.Font.typeScale(dynamicTypeSize)
        if scale == 1 {
            return content.font(.system(style, design: design, weight: weight))
        }
        let base: CGFloat
        var inherent: SwiftUI.Font.Weight = .regular
        switch style {
        case .largeTitle: base = 26
        case .title: base = 22
        case .title2: base = 17
        case .title3: base = 15
        case .headline: base = 13; inherent = .semibold
        case .body: base = 13
        case .callout: base = 12
        case .subheadline: base = 11
        case .footnote, .caption, .caption2: base = 10
        @unknown default: base = 13
        }
        return content.font(DS.Font.scaled(size: base, weight: weight ?? inherent, design: design, dynamicTypeSize: dynamicTypeSize))
    }
}

extension View {
    /// A design-token font that still honours an accessibility Dynamic Type size on macOS.
    func dsFont(size: CGFloat, weight: SwiftUI.Font.Weight = .regular, design: SwiftUI.Font.Design = .default) -> some View {
        modifier(AccessibilityScaledFont(size: size, weight: weight, design: design))
    }
    /// A semantic text style that still honours an accessibility Dynamic Type size on macOS.
    /// SwiftUI's `.dsFont(style: .caption)`-family styles never scale in a macOS view — verified in the
    /// design system above — so text using them stays frozen at the default size for exactly the
    /// low-vision users the sizes exist for. This maps each style to its measured macOS default
    /// point size (`NSFont.preferredFont`: largeTitle 26, title 22, title2 17, title3 15,
    /// headline 13 semibold, body 13, callout 12, subheadline 11, footnote/caption/caption2 10)
    /// and applies the same manual scale as `dsFont`. At the default `.large` size the result is
    /// identical to the semantic style; at accessibility sizes it grows.
    func dsFont(style: SwiftUI.Font.TextStyle, weight: SwiftUI.Font.Weight? = nil, design: SwiftUI.Font.Design = .default) -> some View {
        let base: CGFloat
        var inherent: SwiftUI.Font.Weight = .regular
        switch style {
        case .largeTitle: base = 26
        case .title: base = 22
        case .title2: base = 17
        case .title3: base = 15
        case .headline: base = 13; inherent = .semibold
        case .body: base = 13
        case .callout: base = 12
        case .subheadline: base = 11
        case .footnote, .caption, .caption2: base = 10
        @unknown default: base = 13
        }
        return modifier(AccessibilityScaledFont(size: base, weight: weight ?? inherent, design: design))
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
        case AppText.DesignSystem.batteryCycles, AppText.DesignSystem.cycleCount: return cycles
        case AppText.DesignSystem.taskHistory, AppText.DesignSystem.schedules: return automation
        case AppText.DesignSystem.chargingHelper: return settings
        case AppText.DesignSystem.chargingToday: return charge
        case AppText.DesignSystem.energyUse, AppText.DesignSystem.appsUsingSignificantEnergy, AppText.DesignSystem.highUsageApps: return power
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

    /// The black-overlay alpha needed over `fill` for white text to reach `minimum`. The inline
    /// battery-bar value sits on a scrimmed capsule over the liquid fill; a fixed alpha failed
    /// 4.5:1 on amber/orange fills, so the scrim deepens only as far as the fill requires.
    static func scrimAlpha(on fill: RGB, minimum: Double = text) -> Double {
        for step in 0...90 {
            let t = Double(step) / 100
            if ratio(.white, fill.mixed(with: .black, t)) >= minimum { return max(0.36, t) }
        }
        return 1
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
    /// The accent as the SwiftUI tint for system controls, links and borderless buttons (relay5
    /// R5-5). The default green measured 1.68:1 on a light card, so "Inspect samples", chart
    /// inspection arrows and remove buttons were nearly invisible. The hue is kept and moved only
    /// as far as needed for text contrast on the plain card, the window and every tinted card.
    static func accentTint(_ accent: Color, dark: Bool) -> RGB {
        var ink = readable(RGB(accent), on: card(dark: dark), minimum: text, dark: dark)
        let surfaces = [window(dark: dark)] + Hue.all.map { cardBackground(hue: $0, dark: dark) }
        for surface in surfaces where ratio(ink, surface) < text {
            ink = readable(ink, on: surface, minimum: text, dark: dark)
        }
        return ink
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

/// Root tint through `Contrast.accentTint`, resolved for the colour scheme actually in effect.
private struct ReadableAccentTint: ViewModifier {
    let accent: Color
    @Environment(\.colorScheme) private var colorScheme
    func body(content: Content) -> some View {
        content.tint(Contrast.accentTint(accent, dark: colorScheme == .dark).color)
    }
}
extension View {
    func readableAccentTint(_ accent: Color) -> some View { modifier(ReadableAccentTint(accent: accent)) }
}
