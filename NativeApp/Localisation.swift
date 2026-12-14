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
    static let unitSpace = "\u{00A0}"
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

    static func decimal(_ value: Double, digits: Int, signed: Bool = false, grouped: Bool = false, locale: Locale = CopyText.locale) -> String {
        guard value.isFinite else { return "—" }
        let key = Key(locale: locale.identifier, minimumFractionDigits: digits, maximumFractionDigits: digits,
                      minimumIntegerDigits: 1, percent: false, grouped: grouped)
        let text = number(value, key: key)
        return signed && value.sign == .plus ? "+" + text : text
    }

    /// `value` is already a percentage (0…100), not a fraction. NumberFormatter's percent style
    /// owns the sign's position and spacing instead of hard-coding one language's convention.
    static func percent(_ value: Double, digits: Int = 0, signed: Bool = false, locale: Locale = CopyText.locale) -> String {
        guard value.isFinite else { return "—" }
        let key = Key(locale: locale.identifier, minimumFractionDigits: digits, maximumFractionDigits: digits,
                      minimumIntegerDigits: 1, percent: true, grouped: false)
        let text = number(value / 100, key: key)
        return signed && value.sign == .plus ? "+" + text : text
    }

    static func watts(_ value: Double, digits: Int = 1, signed: Bool = false, locale: Locale = CopyText.locale) -> String {
        decimal(value, digits: digits, signed: signed, locale: locale) + unitSpace + "W"
    }
    static func volts(_ value: Double, digits: Int = 2, locale: Locale = CopyText.locale) -> String {
        decimal(value, digits: digits, locale: locale) + unitSpace + "V"
    }
    static func amps(_ value: Double, digits: Int = 2, signed: Bool = false, locale: Locale = CopyText.locale) -> String {
        decimal(value, digits: digits, signed: signed, locale: locale) + unitSpace + "A"
    }
    static func temperature(_ celsius: Double, fahrenheit: Bool, digits: Int = 1, locale: Locale = CopyText.locale) -> String {
        decimal(fahrenheit ? celsius * 1.8 + 32 : celsius, digits: digits, locale: locale) + unitSpace + (fahrenheit ? "°F" : "°C")
    }
    static func milliampHours(_ value: Int, locale: Locale = CopyText.locale) -> String {
        decimal(Double(value), digits: 0, grouped: true, locale: locale) + unitSpace + "mAh"
    }
    static func hours(_ value: Double, digits: Int = 1, locale: Locale = CopyText.locale) -> String {
        decimal(value, digits: digits, locale: locale) + unitSpace + "h"
    }
    static func milliampHoursDelta(_ value: Double, locale: Locale = CopyText.locale) -> String {
        decimal(value, digits: 0, signed: true, locale: locale) + unitSpace + "mAh"
    }

    /// Compact durations keep the popover's aligned `2h 05m` shape while formatting the numbers
    /// in the active locale. Long-form sentences should use a date components formatter instead.
    static func compactDuration(minutes totalMinutes: Int, locale: Locale = CopyText.locale) -> String {
        guard totalMinutes >= 0 else { return "—" }
        let hours = decimal(Double(totalMinutes / 60), digits: 0, locale: locale)
        let minuteKey = Key(locale: locale.identifier, minimumFractionDigits: 0, maximumFractionDigits: 0,
                            minimumIntegerDigits: 2, percent: false, grouped: false)
        return hours + "h" + unitSpace + number(Double(totalMinutes % 60), key: minuteKey) + "m"
    }

    /// Locale-aware abbreviated duration for compact controls. Foundation owns the translated
    /// unit abbreviations and plurals; whitespace is made non-breaking after formatting.
    static func abbreviatedDuration(minutes: Int, locale: Locale = CopyText.locale) -> String {
        guard minutes >= 0 else { return "—" }
        let formatter = DateComponentsFormatter()
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        formatter.calendar = calendar
        formatter.unitsStyle = .abbreviated
        formatter.allowedUnits = minutes >= 60 && minutes % 60 == 0 ? [.hour] : minutes >= 60 ? [.hour, .minute] : [.minute]
        formatter.zeroFormattingBehavior = .dropLeading
        let text = formatter.string(from: TimeInterval(minutes * 60)) ?? compactDuration(minutes: minutes, locale: locale)
        return text.replacingOccurrences(of: " ", with: unitSpace)
    }

    /// Whole-word durations for menus and sentences ("30 minutes", "1 hour" / "30 minutos",
    /// "1 hora"), pluralised by Foundation in the copy language rather than by English keys.
    static func spokenDuration(minutes: Int, locale: Locale = CopyText.locale) -> String {
        let formatter = DateComponentsFormatter()
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        formatter.calendar = calendar
        formatter.unitsStyle = .full
        formatter.allowedUnits = minutes >= 60 && minutes % 60 == 0 ? [.hour] : minutes >= 60 ? [.hour, .minute] : [.minute]
        return formatter.string(from: TimeInterval(max(0, minutes) * 60)) ?? compactDuration(minutes: minutes, locale: locale)
    }

    static func time(_ date: Date, locale: Locale = CopyText.locale) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .standard).locale(locale))
    }
    static func shortenedTime(_ date: Date, locale: Locale = CopyText.locale) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale))
    }
    static func abbreviatedDateTime(_ date: Date, time: Date.FormatStyle.TimeStyle = .shortened, locale: Locale = CopyText.locale) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: time).locale(locale))
    }
    static func abbreviatedDate(_ date: Date, locale: Locale = CopyText.locale) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale))
    }
}


enum CopyLanguage: String, Codable, CaseIterable, Identifiable {
    case system, english, portuguese, pseudo
    var id: String { rawValue }
}

/// Runtime copy language and lookup. The English source string is the stable key: it is already
/// unique in the copy inventory, keeps every call site readable, and makes a missing translation
/// an English fallback rather than a blank control. The setting is process-local state updated
/// from Preferences; CG_COPY_LANGUAGE is a test/render override and never persists.
enum CopyCalendar {
    /// Calendar carrying the copy language's locale, so weekday/month names follow the app's
    /// language choice rather than the system locale. `Calendar.current` otherwise renders
    /// English weekday symbols inside a Portuguese UI.
    static var current: Calendar {
        var calendar = Calendar.current
        calendar.locale = CopyText.locale
        return calendar
    }
}

enum CopyText {
    private static let lock = NSLock()
    private static var storedPreference = "system"

    static func setPreference(_ rawValue: String) {
        lock.lock(); storedPreference = rawValue; lock.unlock()
    }

    static var preference: CopyLanguage {
        lock.lock(); defer { lock.unlock() }
        return CopyLanguage(rawValue: storedPreference) ?? .system
    }

    /// Every visible string resolves the language, thousands of times per window update. This
    /// used to build `ProcessInfo.environment` (a fresh dictionary of the whole environment) and
    /// read `Locale.preferredLanguages` on every call — 25.7 µs per lookup (relay5 R5-9). The
    /// render/test override cannot change after launch, so it is read once; the system language
    /// is cached and dropped whenever macOS reports a locale change.
    private static let forcedLanguage: CopyLanguage? = ProcessInfo.processInfo.environment["CG_COPY_LANGUAGE"].flatMap(CopyLanguage.init(rawValue:))
    private static var cachedSystemLanguage: CopyLanguage?
    private static let localeObserver: NSObjectProtocol = NotificationCenter.default.addObserver(
        forName: NSLocale.currentLocaleDidChangeNotification, object: nil, queue: nil) { _ in
        lock.lock(); cachedSystemLanguage = nil; lock.unlock()
    }
    private static func systemLanguage() -> CopyLanguage {
        _ = localeObserver
        lock.lock(); defer { lock.unlock() }
        if let cachedSystemLanguage { return cachedSystemLanguage }
        let resolved: CopyLanguage = Locale.preferredLanguages.first?.lowercased().hasPrefix("pt") == true ? .portuguese : .english
        cachedSystemLanguage = resolved
        return resolved
    }

    static var language: CopyLanguage {
        if let forcedLanguage { return forcedLanguage }
        let chosen = preference
        guard chosen == .system else { return chosen }
        return systemLanguage()
    }

    private static let portugueseLocale = Locale(identifier: "pt_PT")
    private static let englishLocale = Locale(identifier: "en_US")
    private static let pseudoLocale = Locale(identifier: "en_US_PSEUDO")
    /// Number/date locale paired with the selected copy language. System mode keeps the user's
    /// normal regional locale instead of assuming that language and region are the same setting.
    static var locale: Locale {
        switch language {
        case .portuguese: return portugueseLocale
        case .english: return englishLocale
        case .pseudo: return pseudoLocale
        case .system: return .current
        }
    }

    static func tr(_ english: String) -> String {
        switch language {
        case .english, .system:
            return english
        case .portuguese:
            return PortugueseCopy.table[english] ?? english
        case .pseudo:
            return pseudo(english)
        }
    }

    /// Formats a translated `{name}` template. Templates live in the same English-keyed table as
    /// static copy, so plural/word-order choices belong to the translation rather than the code.
    static func format(_ english: String, values: [String: String]) -> String {
        var text = tr(english)
        for (key, value) in values { text = text.replacingOccurrences(of: "{\(key)}", with: value) }
        return text
    }

    /// Test locale that stretches every user-visible string by at least 40% without making it
    /// empty or identical. It keeps ASCII letters readable so layout defects remain attributable.
    static func pseudo(_ english: String) -> String {
        guard !english.isEmpty else { return english }
        let target = Int((Double(english.count) * 1.4).rounded(.up))
        let fill = max(0, target - english.count)
        return "⟦" + english + String(repeating: "·", count: fill) + "⟧"
    }
}

/// Re-renders persisted app-generated copy in the currently selected language. Older task-history
/// rows store sentences rather than semantic result types. Exact matches and `{placeholder}`
/// templates are recognised in either English or Portuguese, while arbitrary user/task/error text
/// is returned unchanged instead of being guessed at.
enum StoredCopyLocalization {
    private struct Template {
        var literals: [String] = []
        var placeholders: [String] = []
        init(_ source: String) {
            var rest = source[...]
            while let open = rest.firstIndex(of: "{") {
                literals.append(String(rest[..<open]))
                guard let close = rest[open...].firstIndex(of: "}") else { literals = [source]; placeholders = []; return }
                let nameStart = rest.index(after: open)
                placeholders.append(String(rest[nameStart..<close]))
                rest = rest[rest.index(after: close)...]
            }
            literals.append(String(rest))
            if placeholders.count + 1 != literals.count { literals = [source]; placeholders = [] }
        }
        func match(_ text: String) -> [String: String]? {
            guard !placeholders.isEmpty else { return text == literals.first ? [:] : nil }
            var position = text.startIndex
            guard text[position...].hasPrefix(literals[0]) else { return nil }
            position = text.index(position, offsetBy: literals[0].count)
            var values: [String: String] = [:]
            for index in placeholders.indices {
                let valueStart = position
                let nextLiteral = literals[index + 1]
                let valueEnd: String.Index
                if nextLiteral.isEmpty {
                    guard index == placeholders.indices.last else { return nil }
                    valueEnd = text.endIndex
                    position = text.endIndex
                } else {
                    guard let range = text[position...].range(of: nextLiteral) else { return nil }
                    valueEnd = range.lowerBound
                    position = range.upperBound
                }
                values[placeholders[index]] = String(text[valueStart..<valueEnd])
            }
            return position == text.endIndex ? values : nil
        }
    }
    private enum LegacyGeneratedTitle: String {
        case stopChargingWhenAppClosed = "Stop Charging when App Closed"
        case longevityProfile = "Longevity profile"
        case lockScreen = "Lock Screen"
        case quickSetup = "Quick Setup"
    }
    private static let templates: [(key: String, english: Template, portuguese: Template)] = PortugueseCopy.table.keys
        .filter { $0.contains("{") }
        .sorted { $0.count > $1.count }
        .map { ($0, Template($0), Template(PortugueseCopy.table[$0] ?? $0)) }

    static func localized(_ text: String) -> String { localized(text, depth: 0) }
    private static func localized(_ text: String, depth: Int) -> String {
        guard !text.isEmpty else { return text }
        if PortugueseCopy.table[text] != nil { return CopyText.tr(text) }
        for (key, translated) in PortugueseCopy.table where translated == text { return CopyText.tr(key) }
        for candidate in templates {
            for template in [candidate.english, candidate.portuguese] {
                guard let values = template.match(text) else { continue }
                var result = CopyText.tr(candidate.key)
                for (name, value) in values {
                    let displayValue = depth < 2 ? localized(value, depth: depth + 1) : value
                    result = result.replacingOccurrences(of: "{\(name)}", with: displayValue)
                }
                return result
            }
        }
        return text
    }

    static func localizedTitle(_ title: String, origin: TaskHistoryTitleOrigin?) -> String {
        switch origin {
        case .application: return localized(title)
        case .user: return title
        case nil:
            // Legacy rows did not record whether a title was a schedule name or generated copy.
            // Remap only shapes user-editable schedule rows do not normally produce; arbitrary
            // names such as "Monthly calibration" must remain exactly as the user saved them.
            let generatedExact = [LegacyGeneratedTitle.stopChargingWhenAppClosed, LegacyGeneratedTitle.longevityProfile, LegacyGeneratedTitle.lockScreen, LegacyGeneratedTitle.quickSetup].map(\.rawValue)
            let shortcutEnglish = "Shortcut · ", shortcutPortuguese = "Atalho · "
            if generatedExact.contains(title) || generatedExact.compactMap({ PortugueseCopy.table[$0] }).contains(title)
                || title.hasPrefix(shortcutEnglish) || title.hasPrefix(shortcutPortuguese) {
                return localized(title)
            }
            return title
        }
    }
}

extension TaskHistory {
    var displayTitle: String { StoredCopyLocalization.localizedTitle(title, origin: titleOrigin) }
    var displayResult: String { StoredCopyLocalization.localized(result) }
}

/// Central copy for application chrome and high-traffic surfaces. Feature-specific explanatory
/// copy lives with the readout/model type that computes it; view files should not invent their
/// own variants of these shared labels.
enum AppText {
    enum Common {
        static var done: String { CopyText.tr("Done") }
        static var page: String { CopyText.tr("Page") }
        static var style: String { CopyText.tr("Style") }
        static var full: String { CopyText.tr("Full") }
        static var compact: String { CopyText.tr("Compact") }
        static var quitChargeGarden: String { CopyText.tr("Quit ChargeGarden") }
    }

    enum Navigation {
        static var dashboardTitle: String { CopyText.tr("Dashboard") }
        static var dashboardSubtitle: String { CopyText.tr("Your battery at a glance.") }
        static var insightsTitle: String { CopyText.tr("Insights") }
        static var insightsSubtitle: String { CopyText.tr("How you charge, and how the battery is ageing.") }
        static var chargingTitle: String { CopyText.tr("Charging") }
        static var chargingSubtitle: String { CopyText.tr("Charge limit, longevity, heat protection and calibration.") }
        static var chargeControlTab: String { CopyText.tr("Charge Control") }
        static var magSafeTab: String { CopyText.tr("MagSafe LED") }
        static var energyTitle: String { CopyText.tr("Power & Sleep") }
        static var energySubtitle: String { CopyText.tr("Power modes, energy use and what happens while the Mac sleeps.") }
        static var energyTab: String { CopyText.tr("Energy") }
        static var sleepTab: String { CopyText.tr("Sleep") }
        static var automationTitle: String { CopyText.tr("Automation") }
        static var automationSubtitle: String { CopyText.tr("Scheduled actions, Shortcuts and automation links.") }
        static var schedulesTab: String { CopyText.tr("Schedules") }
        static var shortcutsTab: String { CopyText.tr("Shortcuts & Links") }
        static var settingsTitle: String { CopyText.tr("Settings") }
        static var settingsSubtitle: String { CopyText.tr("How ChargeGarden looks and behaves.") }
        static var generalTab: String { CopyText.tr("General") }
        static var appearanceTab: String { CopyText.tr("Appearance") }
        static var menuBarTab: String { CopyText.tr("Menu Bar") }
        static var popoverTab: String { CopyText.tr("Popover") }
        static var helpTitle: String { CopyText.tr("Help") }
        static var helpSubtitle: String { CopyText.tr("Find any feature, export diagnostics and get support.") }
        static var featureFinderTab: String { CopyText.tr("Feature Finder") }
        static var diagnosticsTab: String { CopyText.tr("Diagnostics") }
    }

    enum Popover {
        static var widgets: [(id: String, title: String)] { [
            ("status", CopyText.tr("Status")), ("flow", CopyText.tr("Power Flow")), ("specs", CopyText.tr("Specifications")), ("activity", CopyText.tr("High Usage Apps")),
            ("powerMode", CopyText.tr("Power Mode")), ("sleep", CopyText.tr("Sleep Control")), ("health", CopyText.tr("Battery Health")), ("healthGauge", CopyText.tr("Health Gauge")), ("adapter", CopyText.tr("Power Adapter"))
        ] }
        static var graphs: [(id: String, title: String)] { [
            ("levelGraph", CopyText.tr("Battery Level")), ("temperatureGraph", CopyText.tr("Battery Temperature")), ("powerGraph", CopyText.tr("Power Consumption")),
            ("healthGraph", CopyText.tr("Maximum Capacity")), ("cyclesGraph", CopyText.tr("Cycle Count"))
        ] }
        static var edit: String { CopyText.tr("Edit popover") }
        static var openDashboard: String { CopyText.tr("Open Dashboard and Settings") }
        static var holdToEdit: String { CopyText.tr("Press and hold to edit the popover") }
        static var addWidgets: String { CopyText.tr("Add Widgets") }
        static var widgetsSection: String { CopyText.tr("Widgets") }
        static var graphsSection: String { CopyText.tr("Graphs") }
        static var startFromStyle: String { CopyText.tr("Start from a style") }
    }
}

/// One localised catalogue, rebuilt only when the resolved copy language changes. Thread-safe:
/// catalogues are read from views and, for widgets, from model code.
final class CopyCatalogCache<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: (language: CopyLanguage, value: Value)?
    func value(_ build: () -> Value) -> Value {
        let language = CopyText.language
        lock.lock()
        if let stored, stored.language == language { lock.unlock(); return stored.value }
        lock.unlock()
        let built = build()
        lock.lock(); stored = (language, built); lock.unlock()
        return built
    }
}
