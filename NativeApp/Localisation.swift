import Foundation

/// Locale-aware display formatting for user-facing text. Export formats stay elsewhere and pin
/// en_US_POSIX explicitly; these functions are for people, so the locale is an input rather than
/// an accident of the process environment.
enum DisplayFormat {
    private struct Key: Hashable {
        var locale: String
        var minimumFractionDigits: Int
        var maximumFractionDigits: Int
        var minimumIntegerDigits: Int
        var percent: Bool
        var grouped: Bool
    }
    private static let lock = NSLock()
    private static var formatters: [Key: NumberFormatter] = [:]

    private static func number(_ value: Double, key: Key) -> String {
        lock.lock()
        defer { lock.unlock() }
        let formatter: NumberFormatter
        if let cached = formatters[key] {
            formatter = cached
        } else {
            let created = NumberFormatter()
            created.locale = Locale(identifier: key.locale)
            created.numberStyle = key.percent ? .percent : .decimal
            created.minimumFractionDigits = key.minimumFractionDigits
            created.maximumFractionDigits = key.maximumFractionDigits
            created.minimumIntegerDigits = key.minimumIntegerDigits
            created.usesGroupingSeparator = key.grouped
            formatters[key] = created
            formatter = created
        }
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    static func decimal(_ value: Double, digits: Int, signed: Bool = false, grouped: Bool = false, locale: Locale = .current) -> String {
        guard value.isFinite else { return "—" }
        let key = Key(locale: locale.identifier, minimumFractionDigits: digits, maximumFractionDigits: digits,
                      minimumIntegerDigits: 1, percent: false, grouped: grouped)
        let text = number(value, key: key)
        return signed && value.sign == .plus ? "+" + text : text
    }

    /// `value` is already a percentage (0…100), not a fraction. NumberFormatter's percent style
    /// owns the sign's position and spacing instead of hard-coding one language's convention.
    static func percent(_ value: Double, digits: Int = 0, locale: Locale = .current) -> String {
        guard value.isFinite else { return "—" }
        let key = Key(locale: locale.identifier, minimumFractionDigits: digits, maximumFractionDigits: digits,
                      minimumIntegerDigits: 1, percent: true, grouped: false)
        return number(value / 100, key: key)
    }

    static func watts(_ value: Double, digits: Int = 1, signed: Bool = false, locale: Locale = .current) -> String {
        decimal(value, digits: digits, signed: signed, locale: locale) + " W"
    }
    static func volts(_ value: Double, digits: Int = 2, locale: Locale = .current) -> String {
        decimal(value, digits: digits, locale: locale) + " V"
    }
    static func amps(_ value: Double, digits: Int = 2, signed: Bool = false, locale: Locale = .current) -> String {
        decimal(value, digits: digits, signed: signed, locale: locale) + " A"
    }
    static func temperature(_ celsius: Double, fahrenheit: Bool, locale: Locale = .current) -> String {
        decimal(fahrenheit ? celsius * 1.8 + 32 : celsius, digits: 1, locale: locale) + (fahrenheit ? " °F" : " °C")
    }
    static func milliampHours(_ value: Int, locale: Locale = .current) -> String {
        decimal(Double(value), digits: 0, grouped: true, locale: locale) + " mAh"
    }
    static func hours(_ value: Double, digits: Int = 1, locale: Locale = .current) -> String {
        decimal(value, digits: digits, locale: locale) + " h"
    }

    /// Compact durations keep the popover's aligned `2h 05m` shape while formatting the numbers
    /// in the active locale. Long-form sentences should use a date components formatter instead.
    static func compactDuration(minutes totalMinutes: Int, locale: Locale = .current) -> String {
        guard totalMinutes >= 0 else { return "—" }
        let hours = decimal(Double(totalMinutes / 60), digits: 0, locale: locale)
        let minuteKey = Key(locale: locale.identifier, minimumFractionDigits: 0, maximumFractionDigits: 0,
                            minimumIntegerDigits: 2, percent: false, grouped: false)
        return hours + "h " + number(Double(totalMinutes % 60), key: minuteKey) + "m"
    }

    static func time(_ date: Date, locale: Locale = .current) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .standard).locale(locale))
    }
    static func shortenedTime(_ date: Date, locale: Locale = .current) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale))
    }
    static func abbreviatedDateTime(_ date: Date, time: Date.FormatStyle.TimeStyle = .shortened, locale: Locale = .current) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: time).locale(locale))
    }
    static func abbreviatedDate(_ date: Date, locale: Locale = .current) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale))
    }
}

/// Central copy for application chrome and high-traffic surfaces. Feature-specific explanatory
/// copy lives with the readout/model type that computes it; view files should not invent their
/// own variants of these shared labels.
enum AppText {
    enum Common {
        static let done = "Done"
        static let page = "Page"
        static let style = "Style"
        static let full = "Full"
        static let compact = "Compact"
        static let quitChargeGarden = "Quit ChargeGarden"
    }

    enum Navigation {
        static let dashboardTitle = "Dashboard"
        static let dashboardSubtitle = "Your battery at a glance."
        static let insightsTitle = "Insights"
        static let insightsSubtitle = "How you charge, and how the battery is ageing."
        static let chargingTitle = "Charging"
        static let chargingSubtitle = "Charge limit, longevity, heat protection and calibration."
        static let chargeControlTab = "Charge Control"
        static let magSafeTab = "MagSafe LED"
        static let energyTitle = "Power & Sleep"
        static let energySubtitle = "Power modes, energy use and what happens while the Mac sleeps."
        static let energyTab = "Energy"
        static let sleepTab = "Sleep"
        static let automationTitle = "Automation"
        static let automationSubtitle = "Scheduled actions, Shortcuts and automation links."
        static let schedulesTab = "Schedules"
        static let shortcutsTab = "Shortcuts & Links"
        static let settingsTitle = "Settings"
        static let settingsSubtitle = "How ChargeGarden looks and behaves."
        static let generalTab = "General"
        static let appearanceTab = "Appearance"
        static let menuBarTab = "Menu Bar"
        static let popoverTab = "Popover"
        static let helpTitle = "Help"
        static let helpSubtitle = "Find any feature, export diagnostics and get support."
        static let featureFinderTab = "Feature Finder"
        static let diagnosticsTab = "Diagnostics"
    }

    enum Popover {
        static let widgets: [(id: String, title: String)] = [
            ("status", "Status"), ("flow", "Power Flow"), ("specs", "Specifications"), ("activity", "High Usage Apps"),
            ("powerMode", "Power Mode"), ("sleep", "Sleep Control"), ("health", "Battery Health"), ("healthGauge", "Health Gauge"), ("adapter", "Power Adapter")
        ]
        static let graphs: [(id: String, title: String)] = [
            ("levelGraph", "Battery Level"), ("temperatureGraph", "Battery Temperature"), ("powerGraph", "Power Consumption"),
            ("healthGraph", "Maximum Capacity"), ("cyclesGraph", "Cycle Count")
        ]
        static let edit = "Edit popover"
        static let openDashboard = "Open Dashboard and Settings"
        static let holdToEdit = "Press and hold to edit the popover"
        static let addWidgets = "Add Widgets"
        static let widgetsSection = "Widgets"
        static let graphsSection = "Graphs"
        static let startFromStyle = "Start from a style"
    }
}
