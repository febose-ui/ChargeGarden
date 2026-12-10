import SwiftUI

struct FeatureDirectory: View {
    @ObservedObject var model: BatteryModel
    @State private var search = ""
    @Environment(\.colorScheme) private var colorScheme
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
        ("macOS Charge Limit and Optimized Charging Check", "Detects when macOS's own charging policy can conflict with ChargeGarden control.", "charge", "none"),
        ("Notifications", "Alerts for blocked actions, charging above the limit and reconnecting the cable during macOS calibration.", "general", "none"),
        ("Popover Styles", "Minimalist, Health Focused and Power User popover layouts.", "popover", "none"),
        ("Keyboard Shortcuts", "Command shortcuts for pages, Settings, Refresh and Quit.", "help", "none")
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
    private var matches: [(title: String, detail: String, page: String, requirement: String)] {
        features.filter { search.isEmpty || ($0.title + " " + $0.detail).localizedCaseInsensitiveContains(search) }
    }
    var body: some View {
        CareCard(title: "Feature Finder", symbol: "list.bullet.rectangle") {
            Text("Open any feature below to find its controls. Hardware support and the charging helper determine which controls can be used.").font(.caption).foregroundStyle(.secondary)
            searchField
            if matches.isEmpty {
                EmptyState(symbol: "magnifyingglass", message: "No matching features.", hint: "Try a feature name, page or keyword.")
            } else {
                SettingsGroup {
                    ForEach(Array(matches.enumerated()), id: \.offset) { index, feature in
                        FeatureDirectoryRow(feature: feature,
                                            status: availability(feature.requirement),
                                            statusColor: statusColor(availability(feature.requirement)),
                                            first: index == 0) {
                            model.selectedTab = feature.page
                        }
                    }
                }
                Text(search.isEmpty ? "\(features.count) features" : "\(matches.count) of \(features.count) features")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
    private var searchField: some View {
        let dark = colorScheme == .dark
        return HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Find a feature", text: $search)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(DS.insetFill(dark: dark), in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).strokeBorder(DS.hairline(dark: dark), lineWidth: 1))
    }
    /// Green when usable, blue while the answer is still unknown, amber when an action would fix it,
    /// and quiet gray when the hardware cannot do it.
    private func statusColor(_ status: String) -> Color {
        if status == "Available" { return Hue.charge }
        if status.hasPrefix("Checking") || status.hasPrefix("Requires") { return Hue.time }
        if status == "Unavailable on this Mac" { return Hue.settings }
        return Hue.heat
    }
}

/// One feature in the directory: name, explanation, availability chip and the page's Open action.
struct FeatureDirectoryRow: View {
    var feature: (title: String, detail: String, page: String, requirement: String)
    var status: String
    var statusColor: Color
    var first: Bool
    var open: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    private var usable: Bool { status == "Available" || status.hasPrefix("Checking") || status.hasPrefix("Requires") }
    private var statusSymbol: String {
        if status == "Available" { return "checkmark.circle.fill" }
        if status.hasPrefix("Checking") || status.hasPrefix("Requires") { return "clock" }
        return "exclamationmark.circle.fill"
    }
    var body: some View {
        let dark = colorScheme == .dark
        let fill = Contrast.tinted(statusColor, alpha: Contrast.pillAlpha, context: Hue.help, dark: dark)
        VStack(spacing: 0) {
            if !first { Rectangle().fill(DS.hairline(dark: dark)).frame(height: 1) }
            HStack(alignment: .center, spacing: DS.Space.m) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(feature.title).font(.system(size: 12.5, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(feature.detail).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 4) {
                        Image(systemName: statusSymbol).font(.system(size: 9, weight: .bold)).accessibilityHidden(true)
                        Text(status).font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(Contrast.ink(statusColor, on: fill, dark: dark).color)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(fill.color, in: Capsule())
                    .overlay(Capsule().strokeBorder(statusColor.opacity(dark ? 0.35 : 0.28), lineWidth: 1))
                }
                Spacer(minLength: DS.Space.s)
                Button("Open", action: open)
                    .buttonStyle(PillButtonStyle())
                    .controlSize(.small)
                    .disabled(!usable)
                    .accessibilityLabel("Open \(feature.title)")
            }
            .padding(.horizontal, DS.Space.m)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hovered ? Color.primary.opacity(dark ? 0.035 : 0.022) : Color.clear)
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : Motion.gentle, value: hovered)
        }
    }
}
