import SwiftUI
import AppKit

// Split from DesignSystem.swift (relay5 R5-8): the colour system — the information palette,
// the WCAG contrast engine and the readable root tint — separate from spacing/type tokens.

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
        let rgb = Contrast.RGB(color)
        return Color(red: rgb.r * 0.78, green: rgb.g * 0.78, blue: rgb.b * 0.86)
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

/// Strengths for decorative colour washes. These are deliberately much quieter than the
/// semantic accents: colour identifies the kind of information, but large surfaces stay neutral
/// enough that readings, controls and hairlines remain the visual hierarchy.
enum SurfaceTint {
    static let pageWash = 0.055
    static let sidebarSelection = 0.12
    static let cardLight = 0.045
    static let cardDark = 0.075
    static let heroLight = 0.09
    static let heroDark = 0.14
    static let heroDeepLight = 0.025
    static let heroDeepDark = 0.055
    static let heroGlowLight = 0.15
    static let heroGlowDark = 0.20
    static let heroRingGlowLight = 0.09
    static let heroRingGlowDark = 0.12
    static let flowStrip = 0.055
    static let flowStripHover = 0.085
    static let flowAdapter = 0.025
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
        init(_ color: Color) { self = ResolvedColours.shared.rgb(color) }
        /// The uncached conversion, for the appearance now in effect.
        init(resolving color: Color) {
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
        return RGB(hue).over(card(dark: dark), alpha: dark ? SurfaceTint.heroDark : SurfaceTint.heroLight)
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
        ResolvedColours.shared.accentTint(accent, dark: dark)
    }
    static func computedAccentTint(_ accent: Color, dark: Bool) -> RGB {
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
    static func flowStrip(dark: Bool) -> RGB { RGB(Hue.power).over(window(dark: dark), alpha: SurfaceTint.flowStripHover) }
    /// The adapter end of that strip's gradient.
    static func flowAdapterStrip(dark: Bool) -> RGB { RGB(Hue.adapter).over(window(dark: dark), alpha: SurfaceTint.flowAdapter) }
    /// The end that needs the strongest ink correction. In light mode ink moves toward black,
    /// so the darker end is hardest; in dark mode ink moves toward white, so the lighter end is.
    static func flowNodeTextBackdrop(dark: Bool) -> RGB {
        let power = flowStrip(dark: dark), adapter = flowAdapterStrip(dark: dark)
        return dark ? (power.luminance > adapter.luminance ? power : adapter) : (power.luminance < adapter.luminance ? power : adapter)
    }

    static let pillAlpha = (dark: 0.14, light: 0.10)
    static let tileAlpha = (dark: 0.085, light: 0.055)
}

/// Resolved palette colours and accent tints. Every coloured view asks for the same few on every
/// update, and each answer costs a colour-space conversion or a contrast search over fourteen
/// surfaces. System colours depend on the appearance, so it is part of the key, and on the accent
/// and contrast chosen in System Settings, so a change there empties the cache.
final class ResolvedColours: @unchecked Sendable {
    static let shared = ResolvedColours()
    private struct Key: Hashable { let color: Color; let appearance: NSAppearance.Name; let tintDark: Bool? }
    private static let capacity = 256
    private let lock = NSLock()
    private var values: [Key: Contrast.RGB] = [:]
    private var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(forName: NSColor.systemColorsDidChangeNotification, object: nil, queue: nil) { [weak self] _ in self?.removeAll() }
    }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    func rgb(_ color: Color) -> Contrast.RGB {
        value(Key(color: color, appearance: NSAppearance.currentDrawing().name, tintDark: nil)) { Contrast.RGB(resolving: color) }
    }
    func accentTint(_ accent: Color, dark: Bool) -> Contrast.RGB {
        value(Key(color: accent, appearance: NSAppearance.currentDrawing().name, tintDark: dark)) { Contrast.computedAccentTint(accent, dark: dark) }
    }
    func removeAll() { lock.withLock { values.removeAll(keepingCapacity: true) } }

    private func value(_ key: Key, _ make: () -> Contrast.RGB) -> Contrast.RGB {
        if let cached = lock.withLock({ values[key] }) { return cached }
        let made = make()
        lock.withLock {
            if values.count >= Self.capacity { values.removeAll(keepingCapacity: true) }
            values[key] = made
        }
        return made
    }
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

/// Coloured text or status symbols on cards (relay5 R5-10). Text drawn straight in the accent
/// (or orange) measured as low as 1.30:1; this resolves the colour through `Contrast.accentTint`
/// for the colour scheme in effect, which reaches 4.5:1 on the card, the window and every tinted
/// card while keeping the hue. nil uses `fallback`, standard secondary ink unless the call site
/// needs primary (a node glyph that was already primary when inactive).
private struct ReadableForeground: ViewModifier {
    let color: Color?
    var fallback: Color = .secondary
    @Environment(\.colorScheme) private var colorScheme
    func body(content: Content) -> some View {
        if let color {
            content.foregroundStyle(Contrast.accentTint(color, dark: colorScheme == .dark).color)
        } else {
            content.foregroundStyle(fallback)
        }
    }
}
extension View {
    func readableForeground(_ color: Color?, fallback: Color = .secondary) -> some View {
        modifier(ReadableForeground(color: color, fallback: fallback))
    }

    /// Shows a reason tooltip and VoiceOver hint only when there is one, so enabled actions keep
    /// their existing copy and disabled ones explain the real blocker (relay7 R7-8).
    @ViewBuilder func disabledHelp(_ reason: String?) -> some View {
        if let reason, !reason.isEmpty {
            self.help(reason).accessibilityHint(reason)
        } else {
            self
        }
    }
}
