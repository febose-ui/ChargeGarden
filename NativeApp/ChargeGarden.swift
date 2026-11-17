import SwiftUI
import AppKit

extension BatteryModel {
    var accentColor: Color { switch state.preferences.accent { case "blue": return .cyan; case "orange": return .orange; case "purple": return .purple; default: return Color(red: 0.54, green: 0.85, blue: 0.61) } }
}
struct CareCard<Content: View>: View {
    var title: String
    var symbol: String
    @ViewBuilder var content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: symbol).font(.headline)
            content()
        }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
            .background(Color.accentColor.opacity(hovered && !reduceMotion ? 0.085 : 0.045), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.accentColor.opacity(hovered && !reduceMotion ? 0.35 : 0), lineWidth: 1))
            .animation(reduceMotion ? nil : Motion.gentle, value: hovered)
            .onHover { hovered = $0 }
    }
}
