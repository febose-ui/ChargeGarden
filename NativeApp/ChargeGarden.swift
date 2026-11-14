import SwiftUI
import AppKit

extension BatteryModel {
    var accentColor: Color { switch state.preferences.accent { case "blue": return .cyan; case "orange": return .orange; case "purple": return .purple; default: return Color(red: 0.54, green: 0.85, blue: 0.61) } }
}
struct CareCard<Content: View>: View {
    var title: String
    var symbol: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: symbol).font(.headline)
            content()
        }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 16))
    }
}
struct PowerFlowView: View {
    @ObservedObject var model: BatteryModel
    func watts(_ value: Double?) -> String { value.map { String(format: "%.1f W", $0) } ?? "Unavailable" }
    var body: some View {
        CareCard(title: "Power flow", symbol: "point.3.connected.trianglepath.dotted") {
            PowerRibbonDiagram(adapter: model.battery.adapterWatts, battery: model.battery.watts, system: model.battery.systemWatts, accent: model.accentColor)
            HStack(spacing: 12) {
                VStack { Image(systemName: model.battery.plugged ? "powerplug.fill" : "battery.75percent"); Text(model.battery.plugged ? "Adapter" : "Battery").font(.caption); Text(watts(model.battery.plugged ? model.battery.adapterWatts : abs(model.battery.watts))).font(.headline) }.frame(maxWidth: .infinity)
                Image(systemName: "arrow.right").foregroundStyle(model.accentColor)
                VStack(alignment: .leading, spacing: 12) {
                    Label("Mac · " + watts(model.battery.systemWatts), systemImage: "laptopcomputer")
                    Label("Battery · " + String(format: "%+.1f W", model.battery.watts), systemImage: "battery.75percent")
                }.font(.caption).frame(maxWidth: .infinity)
            }.padding(.vertical, 4)
            if let loss = model.battery.adapterLossWatts, model.battery.plugged {
                HStack { Text("Charger conversion loss").foregroundStyle(.secondary); Spacer(); Text(watts(loss)).monospacedDigit() }.font(.caption)
            }
            if let soc = model.socPower {
                Divider()
                HStack { Text("Inside the chip").font(.caption.weight(.semibold)); Spacer(); Text(watts(soc.total)).font(.caption.weight(.semibold)).monospacedDigit() }
                ForEach(soc.rows.filter { $0.1 >= 0.05 }, id: \.0) { row in
                    HStack { Text(row.0).foregroundStyle(.secondary); Spacer(); Text(String(format: "%.2f W", row.1)).monospacedDigit() }.font(.caption)
                }
            } else if !model.socSampler.knownUnavailable {
                Text("Measuring chip power…").font(.caption).foregroundStyle(.secondary)
            }
            Text("Live readings from the battery controller and Apple silicon energy counters. Positive battery watts means charging; negative means discharging. Chip power is measured while this card is on screen.").font(.caption2).foregroundStyle(.secondary)
        }
    }
}
