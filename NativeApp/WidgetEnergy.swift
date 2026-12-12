import SwiftUI
import Charts
import AppKit

struct EnergyWidget: View, Equatable {
    /// Not observed: live battery movement is irrelevant to powermetrics rows. Immutable inputs
    /// capture the measured apps, threshold/filter, helper availability, accent and copy language.
    let model: BatteryModel
    private let apps: [EnergyApp]
    private let thresholdLevel: String
    private let includeBackground: Bool
    private let helperReady: Bool
    private let helperIsCurrent: Bool
    private let samplerError: String
    private let accent: Color
    private let copyLanguage: String
    @State private var hovered: Int32?
    @FocusState private var focusedQuit: Int32?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.cardHue) private var cardHue

    init(model: BatteryModel) {
        self.model = model
        apps = model.energyApps
        thresholdLevel = model.state.preferences.energyUsageThreshold
        includeBackground = model.state.preferences.includeBackground
        helperReady = model.gardenReady
        helperIsCurrent = model.helperCurrent
        samplerError = model.energyError
        accent = model.accentColor
        copyLanguage = model.state.preferences.copyLanguage
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.apps == rhs.apps && lhs.thresholdLevel == rhs.thresholdLevel && lhs.includeBackground == rhs.includeBackground &&
        lhs.helperReady == rhs.helperReady && lhs.helperIsCurrent == rhs.helperIsCurrent && lhs.samplerError == rhs.samplerError &&
        lhs.accent == rhs.accent && lhs.copyLanguage == rhs.copyLanguage
    }
    var body: some View {
        let dark = colorScheme == .dark
        let muted = Contrast.muted(on: Contrast.cardBackground(hue: cardHue, dark: dark), dark: dark).color
        let rows = EnergyUsage.rows(apps, threshold: thresholdLevel, includeBackground: includeBackground)
        let peak = max(1, rows.first?.impact ?? 1)
        let state = Self.contentState(gardenReady: helperReady, helperCurrent: helperIsCurrent, energyError: samplerError, rowsEmpty: rows.isEmpty)
        return CareCard(title: AppText.WidgetEnergy.appsUsingSignificantEnergy, symbol: "waveform.path.ecg") {
            switch state {
            case .unavailable(let message):
                EmptyState(symbol: "waveform.path.ecg", message: message)
            case .empty:
                EmptyState(symbol: "waveform.path.ecg", message: AppText.WidgetEnergy.noAppsAboveTheSelectedEnergyLevel, hint: AppText.WidgetEnergy.lowerTheThresholdInEnergyUseOr)
            case .ready:
                EmptyView()
            }
            if state == .ready { ForEach(rows) { row in
                HStack(spacing: DS.Space.s) {
                    if let icon = row.icon { Image(nsImage: icon).resizable().frame(width: 16, height: 16).accessibilityHidden(true) } else { Image(systemName: "gearshape").frame(width: 16).accessibilityHidden(true) }
                    Text(row.name).lineLimit(1)
                    Spacer()
                    LevelBar(fraction: min(1, row.impact / peak), color: accent, height: 4,
                             label: AppText.WidgetEnergy.rowAccessibility(name: row.name, impactLabel: EnergyUsage.label(row.impact)))
                        .frame(width: 56)
                    if row.canQuit {
                        let quitVisible = hovered == row.pid || focusedQuit == row.pid
                        ZStack(alignment: .trailing) {
                            Text(EnergyUsage.label(row.impact))
                                .fontWeight(.medium)
                                .foregroundStyle(muted)
                                .opacity(quitVisible ? 0 : 1)
                            Button(AppText.WidgetEnergy.quit) { NSRunningApplication(processIdentifier: row.pid)?.terminate() }
                                .controlSize(.small)
                                .opacity(quitVisible ? 1 : 0)
                                .allowsHitTesting(quitVisible)
                                .focused($focusedQuit, equals: row.pid)
                                .accessibilityLabel(AppText.WidgetEnergy.quit + " " + row.name)
                                .accessibilityValue(EnergyUsage.label(row.impact))
                        }
                    } else { Text(EnergyUsage.label(row.impact)).fontWeight(.medium).foregroundStyle(muted) }
                }.dsFont(style: .caption).frame(height: 20).contentShape(Rectangle())
                .onHover { inside in hovered = inside ? row.pid : (hovered == row.pid ? nil : hovered) }
            } }
            Text(AppText.WidgetEnergy.measuredEnergyImpactMacosPowermetricsAveragedOver).dsFont(style: .caption2).foregroundStyle(muted)
        }.onAppear { model.widgetAppeared("activity") }.onDisappear { model.widgetDisappeared("activity") }
    }
}

struct EnergyApp: Equatable, Identifiable {
    var pid: Int32; var name: String; var impact: Double; var regular: Bool
    var id: Int32 { pid }
}

enum EnergyContentState: Equatable {
    case ready, empty, unavailable(String)
}

extension EnergyWidget {
    /// Selects the card's state before any rows are drawn. Helper problems are unavailable
    /// states, an empty result is a real empty state, and neither is ever presented as zero use.
    static func contentState(gardenReady: Bool, helperCurrent: Bool, energyError: String, rowsEmpty: Bool) -> EnergyContentState {
        guard gardenReady else { return .unavailable(AppText.WidgetEnergy.installTheHelperToMeasureEnergyUsage) }
        guard helperCurrent else { return .unavailable(AppText.WidgetEnergy.updateTheHelperToMeasureEnergyUsage) }
        if !energyError.isEmpty {
            return .unavailable(energyError.hasPrefix(AppText.WidgetEnergy.energySamplerUnavailable) ? energyError : AppText.WidgetEnergy.energyMeasurementIsnTAvailableRightNow)
        }
        return rowsEmpty ? .empty : .ready
    }
}


enum EnergyUsage {
    /// Energy-impact levels (per second, as powermetrics reports them) for "Show Apps Above".
    /// Medium is the default and is where macOS's own battery menu starts listing apps.
    static func threshold(_ level: String) -> Double { level == "low" ? 5 : level == "high" ? 100 : 20 }
    static func label(_ impact: Double) -> String { impact >= 100 ? AppText.WidgetEnergy.high : impact >= 20 ? AppText.WidgetEnergy.medium : AppText.WidgetEnergy.low }
    struct Row: Identifiable { var pid: Int32; var name: String; var impact: Double; var canQuit: Bool; var icon: NSImage?; var id: Int32 { pid } }
    private static var iconCache: [Int32: (name: String, icon: NSImage?)] = [:]
    private static func cachedIcon(pid: Int32, name: String) -> NSImage? {
        if let entry = iconCache[pid], entry.name == name { return entry.icon }
        let icon = NSRunningApplication(processIdentifier: pid)?.icon
        if iconCache.count > 48 { iconCache.removeAll(keepingCapacity: true) }
        iconCache[pid] = (name, icon)
        return icon
    }
    static func rows(_ apps: [EnergyApp], threshold level: String, includeBackground: Bool) -> [Row] {
        let minimum = threshold(level)
        let selfPID = ProcessInfo.processInfo.processIdentifier
        return apps.filter { $0.impact >= minimum && ($0.regular || includeBackground) }.sorted { $0.impact > $1.impact }.prefix(8).map { app in
            Row(pid: app.pid, name: app.name, impact: app.impact, canQuit: app.regular && app.pid != selfPID, icon: cachedIcon(pid: app.pid, name: app.name))
        }
    }
    /// Groups per-process samples under the app responsible for them and smooths each app's value
    /// with the previous reading, so one busy second doesn't make an app jump in and out of the list.
    static func group(_ processes: [EnergyProcess], previous: [EnergyApp], responsible: (Int32) -> Int32, apps: [Int32: (name: String, regular: Bool)]) -> [EnergyApp] {
        var totals: [Int32: Double] = [:], names: [Int32: String] = [:]
        for p in processes {
            let owner = responsible(p.pid)
            let key = apps[owner] != nil ? owner : p.pid
            totals[key, default: 0] += p.impact
            if names[key] == nil { names[key] = apps[key]?.name ?? (key == p.pid ? p.name : nil) }
        }
        let before = Dictionary(previous.map { ($0.pid, $0.impact) }, uniquingKeysWith: { a, _ in a })
        return totals.map { pid, impact in
            let smoothed = before[pid].map { ($0 + impact) / 2 } ?? impact
            return EnergyApp(pid: pid, name: names[pid] ?? AppText.WidgetEnergy.processName(pid: pid), impact: smoothed, regular: apps[pid]?.regular ?? false)
        }
    }
    private typealias Responsible = @convention(c) (pid_t) -> pid_t
    private static let responsibleFunction: Responsible? = dlsym(dlopen(nil, RTLD_NOW), "responsibility_get_pid_responsible_for_pid").map { unsafeBitCast($0, to: Responsible.self) }
    static func responsiblePID(_ pid: Int32) -> Int32 { let owner = responsibleFunction?(pid) ?? pid; return owner > 0 ? owner : pid }
}
/// Sleep Control (spec section 19): prevent sleep on demand for a chosen time.
