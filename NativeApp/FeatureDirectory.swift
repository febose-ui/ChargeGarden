import SwiftUI

struct FeatureDirectory: View {
    @ObservedObject var model: BatteryModel
    @State private var search = ""
    private let features: [(title: String, detail: String, page: String, requirement: String)] = [
        ("Charge Limit, Top Up and Pause", "Set a target, charge to full for a trip, or pause and resume charging.", "charge", "charge"),
        ("Discharge and Automatic Discharge", "Use battery power down to your target; stop a manual discharge from Charge Control.", "charge", "adapter"),
        ("Sailing Mode", "Allow a configurable range below the charge limit before charging again.", "charge", "charge"),
        ("Heat Protection", "Pause charging at your chosen temperature.", "charge", "charge"),
        ("Calibration Mode", "Full-charge and discharge sequence with pause, resume and cancel controls.", "charge", "calibration"),
        ("Sleep and Clamshell Controls", "Control charging during sleep, lid-closed discharge and manual sleep prevention.", "sleep", "sleep"),
        ("Display, Audio and Lock", "Keep the display awake, mute while sleeping and lock on lid close.", "sleep", "sleep"),
        ("Low Power Mode", "Choose power modes separately for battery and adapter.", "energy", "helper"),
        ("High Power Mode", "Available only on Macs whose hardware supports this power mode.", "energy", "high"),
        ("Apps Using Significant Energy", "Measured energy impact and controls for background apps and thresholds.", "energy", "helper"),
        ("Schedules", "Recurring charge, discharge, calibration and power-mode actions with history.", "schedule", "helper"),
        ("Battery Insights", "Charging sessions, plug exposure, health and cycle trends, a charge-before-time planner and CSV export.", "insights", "none"),
        ("Shortcuts", "Individual battery actions and URL automation.", "shortcuts", "helper"),
        ("MagSafe LED", "Charge-limit indication, always off, discharge blink and sleep options.", "magsafe", "magsafe"),
        ("Popover Widgets and Graphs", "Enable hidden battery, health, adapter, flow, history and calibration widgets.", "popover", "none"),
        ("Menu Bar", "Configure ordered metrics, icon styles, spacing and quick actions.", "menubar", "none"),
        ("Login, Backups and Helper Setup", "Set launch at login, back up settings, and install or update the charging helper.", "general", "none"),
        ("Appearance and Dashboard Layout", "Change the theme, accent, Dock icon, or dashboard spacing.", "appearance", "none"),
        ("Diagnostics and Helper Logging", "Export a debug report or enable detailed charging decision logs.", "help", "none"),
        ("Onboarding, Quick Setup Survey and Reset Settings", "Guided setup with recommended settings, or reset everything to defaults.", "general", "none"),
        ("macOS Charge Limit and Optimized Charging Check", "Detects when macOS's own limit stops ChargeGarden charging higher.", "charge", "none"),
        ("Notifications", "Alerts for blocked actions, charging above the limit and reconnecting the cable during macOS calibration.", "general", "none"),
        ("Popover Styles", "Minimalist, Health Focused and Power User popover layouts.", "popover", "none")
    ]
    private func availability(_ requirement: String) -> String {
        if requirement == "none" { return "Available" }
        if !model.gardenReady { return "Connect helper in General" }
        switch requirement {
        case "charge": return model.directControl ? "Available" : "Limited by firmware"
        case "adapter": return model.capabilities.adapterControl ? "Available" : "Unavailable on this Mac"
        case "calibration": return model.capabilities.calibration ? "Available" : "Unavailable on this Mac"
        case "sleep": return model.capabilities.sleepHooks ? "Available" : "Unavailable on this Mac"
        case "magsafe": return model.capabilities.magSafeLED ? "Requires a compatible MagSafe cable" : "Unavailable on this Mac"
        case "high":
            guard let supported = model.powerModes["highSupported"] as? Bool else { return "Checking hardware support…" }
            return supported ? "Available" : "Unavailable on this Mac"
        default: return "Available"
        }
    }
    var body: some View {
        CareCard(title: "Feature Finder", symbol: "list.bullet.rectangle") {
            Text("Open any feature below to find its controls. Hardware support and the charging helper determine which controls can be used.").font(.caption).foregroundStyle(.secondary)
            TextField("Find a feature", text: $search).textFieldStyle(.roundedBorder)
            let matches = features.filter { search.isEmpty || ($0.title + " " + $0.detail).localizedCaseInsensitiveContains(search) }
            if matches.isEmpty { Text("No matching features.").foregroundStyle(.secondary) }
            ForEach(matches, id: \.title) { feature in
                let status = availability(feature.requirement)
                let usable = status == "Available" || status.hasPrefix("Checking") || status.hasPrefix("Requires")
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(feature.title).font(.headline)
                        Spacer()
                        Button("Open") { model.selectedTab = feature.page }.disabled(!usable)
                    }
                    Text(feature.detail).font(.caption).foregroundStyle(.secondary)
                    Text(status).font(.caption2).foregroundStyle(usable ? model.accentColor : .secondary)
                }.padding(.vertical, DS.Space.s)
                Divider()
            }
        }
    }
}
