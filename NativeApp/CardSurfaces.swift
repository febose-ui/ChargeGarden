import SwiftUI
import AppKit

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
    @Environment(\.accessibilityReduceMotionEffective) private var reduceMotion
    @Environment(\.cardAccent) private var cardAccent
    func body(content: Content) -> some View {
        let dark = colorScheme == .dark
        let increasedContrast = DS.increaseContrast
        content
            .background {
                RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                    .fill(DS.cardFill(dark: dark))
                if let hue {
                    RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                        .fill(LinearGradient(colors: [hue.opacity(dark ? SurfaceTint.cardDark : SurfaceTint.cardLight), hue.opacity(0)], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.55)))
                }
                RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                    .strokeBorder(
                        hovered && !reduceMotion ? (hue ?? cardAccent).opacity(0.5) : (hue.map { $0.opacity(DS.strokeOpacity(dark ? 0.22 : 0.18, increaseContrast: increasedContrast)) } ?? DS.hairline(dark: dark, increaseContrast: increasedContrast)),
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
            .overlay(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).strokeBorder(.white.opacity(DS.strokeOpacity(0.18, increaseContrast: DS.increaseContrast)), lineWidth: 0.5))
            .accessibilityHidden(true)
    }
}

struct CareCard<Content: View>: View {
    var title: String
    var symbol: String
    /// nil picks the card's colour from its title and symbol (`Hue.of`).
    var hue: Color? = nil
    @ViewBuilder var content: () -> Content
    @Environment(\.accessibilityReduceMotionEffective) private var reduceMotion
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
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(message).dsFont(size: DS.Font.rowDetailSize).fixedSize(horizontal: false, vertical: true)
                if let hint { Text(hint).dsFont(size: DS.Font.captionSize).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
        }
        .padding(DS.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.insetFill(dark: dark), in: RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous).strokeBorder(DS.hairline(dark: dark, increaseContrast: DS.increaseContrast), lineWidth: 1))
    }
}
