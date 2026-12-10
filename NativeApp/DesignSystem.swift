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
