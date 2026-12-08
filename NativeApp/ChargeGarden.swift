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

/// Neutral card surface shared by every card in the dashboard, popover and pages.
/// The accent color is reserved for interactive elements, so surfaces stay quiet:
/// a soft vertical gradient for elevation, a hairline border and a soft shadow.
struct CardSurface: ViewModifier {
    var hovered = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.cardAccent) private var cardAccent
    func body(content: Content) -> some View {
        let dark = colorScheme == .dark
        content
            .background {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(LinearGradient(
                        colors: dark
                            ? [Color(white: 0.185), Color(white: 0.140)]
                            : [Color(white: 1.0), Color(white: 0.972)],
                        startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .stroke(
                        hovered && !reduceMotion
                            ? cardAccent.opacity(0.42)
                            : dark ? Color.white.opacity(0.09) : Color.black.opacity(0.07),
                        lineWidth: 1)
            }
            .shadow(color: Color.black.opacity(dark ? 0.30 : 0.08), radius: dark ? 7 : 4, x: 0, y: dark ? 3 : 1.5)
    }
}

extension View {
    func cardSurface(hovered: Bool = false) -> some View { modifier(CardSurface(hovered: hovered)) }
}

struct CareCard<Content: View>: View {
    var title: String
    var symbol: String
    @ViewBuilder var content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.cardAccent) private var cardAccent
    @State private var hovered = false
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .foregroundStyle(cardAccent)
                    .frame(width: 16)
                Text(title).font(.headline)
            }
            content()
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
            .cardSurface(hovered: hovered && !reduceMotion)
            .animation(reduceMotion ? nil : Motion.gentle, value: hovered)
            .onHover { hovered = $0 }
    }
}
