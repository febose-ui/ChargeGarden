import SwiftUI

struct FeatureDirectoryEntry: Equatable {
    let title: String
    let detail: String
    let page: String
    let requirement: String
}

enum FeatureCatalog {
    static let entries: [FeatureDirectoryEntry] = [
        .init(title: "Dashboard Hero and Widgets", detail: "See charge, health, power and history at a glance; add or rearrange dashboard widgets.", page: "dashboard", requirement: "none"),
        .init(title: "Charge Limit, Top Up and Pause", detail: "Set a target, charge to full for a trip, or pause and resume charging.", page: "charge", requirement: "charge"),
        .init(title: "Discharge and Automatic Discharge", detail: "Use battery power down to your target; stop a manual discharge from Charge Control.", page: "charge", requirement: "adapter"),
        .init(title: "Sailing Mode", detail: "Allow a configurable range below the charge limit before charging again.", page: "charge", requirement: "charge"),
        .init(title: "Heat Protection", detail: "Pause charging at your chosen temperature.", page: "charge", requirement: "charge"),
        .init(title: "Calibration Mode", detail: "Full-charge and discharge sequence with pause, resume and cancel controls.", page: "charge", requirement: "calibration"),
        .init(title: "Sleep and Clamshell Controls", detail: "Control charging during sleep, lid-closed discharge and manual sleep prevention.", page: "sleep", requirement: "sleep"),
        .init(title: "Display, Audio and Lock", detail: "Keep the display awake, mute while sleeping and lock on lid close.", page: "sleep", requirement: "sleep"),
        .init(title: "Low Power Mode", detail: "Choose power modes separately for battery and adapter.", page: "energy", requirement: "helper"),
        .init(title: "High Power Mode", detail: "Available only on Macs whose hardware supports this power mode.", page: "energy", requirement: "high"),
        .init(title: "Apps Using Significant Energy", detail: "Measured energy impact and controls for background apps and thresholds.", page: "energy", requirement: "helper"),
        .init(title: "Schedules", detail: "Recurring charge, discharge, calibration and power-mode actions with history.", page: "schedule", requirement: "helper"),
        .init(title: "Battery Insights", detail: "Charging sessions, plug exposure, health and cycle trends, a charge-before-time planner and CSV export.", page: "insights", requirement: "none"),
        .init(title: "Shortcuts", detail: "Individual battery actions and URL automation.", page: "shortcuts", requirement: "helper"),
        .init(title: "MagSafe LED", detail: "Charge-limit indication, always off, discharge blink and sleep options.", page: "magsafe", requirement: "magsafe"),
        .init(title: "Popover Widgets and Graphs", detail: "Enable hidden battery, health, adapter, flow, history and calibration widgets.", page: "popover", requirement: "none"),
        .init(title: "Popover Styles", detail: "Minimalist, Health Focused and Power User popover layouts.", page: "popover", requirement: "none"),
        .init(title: "Menu Bar", detail: "Configure ordered metrics, icon styles, spacing and quick actions.", page: "menubar", requirement: "none"),
        .init(title: "Login, Backups and Helper Setup", detail: "Set launch at login, back up settings, and install or update the charging helper.", page: "general", requirement: "none"),
        .init(title: "Appearance and Dashboard Layout", detail: "Change the theme, accent, Dock icon, or dashboard spacing.", page: "appearance", requirement: "none"),
        .init(title: "Feature Finder", detail: "Search every page and open the controls directly.", page: "features", requirement: "none"),
        .init(title: "Diagnostics and Helper Logging", detail: "Export a privacy-redacted debug report or enable detailed charging decision logs.", page: "help", requirement: "none"),
        .init(title: "Onboarding, Quick Setup Survey and Reset Settings", detail: "Guided setup with recommended settings, or reset everything to defaults.", page: "general", requirement: "none"),
        .init(title: "macOS Charge Limit and Optimized Charging Check", detail: "Detects when macOS's own limit stops ChargeGarden charging higher.", page: "charge", requirement: "none"),
        .init(title: "Notifications", detail: "Alerts for blocked actions, charging above the limit and reconnecting the cable during macOS calibration.", page: "general", requirement: "none")
    ]
    static func matching(_ search: String) -> [FeatureDirectoryEntry] {
        entries.filter { search.isEmpty || ($0.title + " " + $0.detail).localizedCaseInsensitiveContains(search) }
    }
}

struct FeatureDirectory: View {
    @ObservedObject var model: BatteryModel
    @State private var search = ""
    private let features = FeatureCatalog.entries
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
            let matches = FeatureCatalog.matching(search)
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
