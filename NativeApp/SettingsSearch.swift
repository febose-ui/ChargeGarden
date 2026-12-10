import SwiftUI

/// Pure settings-search ranking. Entries keep the English copy key beside the active translation
/// so Portuguese and English queries both find the same control even after the language changes.
struct SettingsSearchEntry: Identifiable, Equatable {
    let id: String
    let titleKey: String
    let detailKey: String
    let page: String
    var title: String { CopyText.tr(titleKey) }
    var detail: String { CopyText.tr(detailKey) }
    var target: SettingsSearchTarget { SettingsSearchTarget(id: id, page: page) }
}

/// A pending exact-control jump. `anchor` is stable English-independent source identity, so the
/// same target works after a live language change and never depends on translated view text.
struct SettingsSearchTarget: Equatable {
    let id: String
    let page: String
    var anchor: String { "settings-search-\(id)" }
}

extension View {
    /// Marks the control a settings-search result should scroll to. Keep one logical control per
    /// id on a page; ScrollViewReader resolves this stable id without using visual copy.
    func settingsSearchAnchor(_ id: String) -> some View {
        self.id("settings-search-\(id)")
    }
}

enum SettingsSearchCatalog {
    static var entries: [SettingsSearchEntry] { [
        .init(id: "charge-limit", titleKey: "Charge Limit", detailKey: "Set a target, charge to full for a trip, or pause and resume charging.", page: "charge"),
        .init(id: "top-up", titleKey: "Top Up", detailKey: "Set a target, charge to full for a trip, or pause and resume charging.", page: "charge"),
        .init(id: "sailing", titleKey: "Sailing Mode", detailKey: "Allow a configurable range below the charge limit before charging again.", page: "charge"),
        .init(id: "heat", titleKey: "Heat Protection", detailKey: "Pause charging at your chosen temperature.", page: "charge"),
        .init(id: "discharge", titleKey: "Discharge and Automatic Discharge", detailKey: "Use battery power down to your target; stop a manual discharge from Charge Control.", page: "charge"),
        .init(id: "calibration", titleKey: "Calibration Mode", detailKey: "Full-charge and discharge sequence with pause, resume and cancel controls.", page: "charge"),
        .init(id: "power-mode", titleKey: "Low Power Mode", detailKey: "Choose power modes separately for battery and adapter.", page: "energy"),
        .init(id: "sleep", titleKey: "Sleep and Clamshell Controls", detailKey: "Control charging during sleep, lid-closed discharge and manual sleep prevention.", page: "sleep"),
        .init(id: "schedules", titleKey: "Schedules", detailKey: "Recurring charge, discharge, calibration and power-mode actions with history.", page: "schedule"),
        .init(id: "shortcuts", titleKey: "Shortcuts", detailKey: "Individual battery actions and URL automation for Shortcuts or other apps.", page: "shortcuts"),
        .init(id: "menubar", titleKey: "Menu Bar", detailKey: "Configure ordered metrics, icon styles, spacing and quick actions.", page: "menubar"),
        .init(id: "popover", titleKey: "Popover Widgets and Graphs", detailKey: "Enable hidden battery, health, adapter, flow, history and calibration widgets.", page: "popover"),
        .init(id: "appearance", titleKey: "Appearance and Dashboard Layout", detailKey: "Change the theme, accent, Dock icon, or dashboard spacing.", page: "appearance"),
        .init(id: "language", titleKey: "Language", detailKey: "How ChargeGarden looks and behaves.", page: "appearance"),
        .init(id: "general", titleKey: "Login, Backups and Helper Setup", detailKey: "Set launch at login, back up settings, and install or update the charging helper.", page: "general"),
        .init(id: "notifications", titleKey: "Notifications", detailKey: "Alerts for blocked actions, charging above the limit and macOS calibration cable steps.", page: "general")
    ] }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func score(_ entry: SettingsSearchEntry, query: String) -> Int {
        let needle = normalized(query)
        guard !needle.isEmpty else { return 0 }
        var best = 0
        for title in [entry.title, entry.titleKey] {
            let candidate = normalized(title)
            if candidate == needle { best = max(best, 100) }
            else if candidate.hasPrefix(needle) { best = max(best, 82) }
            else if candidate.split(separator: " ").contains(where: { $0.hasPrefix(needle) }) { best = max(best, 64) }
            else if candidate.contains(needle) { best = max(best, 44) }
        }
        for detail in [entry.detail, entry.detailKey] where normalized(detail).contains(needle) {
            best = max(best, 24)
        }
        return best
    }

    static func search(_ query: String, limit: Int = 8) -> [SettingsSearchEntry] {
        var scored: [(entry: SettingsSearchEntry, score: Int, index: Int)] = []
        for (index, entry) in entries.enumerated() {
            let value = score(entry, query: query)
            if value > 0 { scored.append((entry, value, index)) }
        }
        scored.sort { lhs, rhs in
            if lhs.score == rhs.score { return lhs.index < rhs.index }
            return lhs.score > rhs.score
        }
        return scored.prefix(limit).map(\.entry)
    }
}

/// Keyboard-reachable settings search in the sidebar. Return opens the best result; every row is
/// also an ordinary focusable button. The jump target is the exact annotated control on its page.
struct SettingsSearchField: View {
    @ObservedObject var model: BatteryModel
    @State private var query = ""
    private var results: [SettingsSearchEntry] { SettingsSearchCatalog.search(query, limit: 5) }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            TextField(AppText.ReferenceLayout.searchSettings, text: $query)
                .textFieldStyle(.roundedBorder)
                .dsFont(size: DS.Font.pageSubtitleSize)
                .accessibilityLabel(AppText.ReferenceLayout.searchSettings)
                .onSubmit { open(results.first) }
            if !query.isEmpty {
                if results.isEmpty {
                    Text(AppText.ReferenceLayout.noMatchingSettings).dsFont(style: .caption).foregroundStyle(.secondary)
                        .padding(.horizontal, DS.Space.xs)
                } else {
                    ForEach(results) { result in
                        Button { open(result) } label: {
                            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                                Text(result.title).dsFont(style: .caption, weight: .semibold).frame(maxWidth: .infinity, alignment: .leading)
                                Text(result.detail).dsFont(style: .caption2).foregroundStyle(.secondary).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.horizontal, DS.Space.s)
                            .padding(.vertical, DS.Space.xs)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(AppText.ReferenceLayout.showsTheSettingOnItsPage)
                    }
                }
            }
        }
        .padding(.horizontal, DS.Layout.sidebarContentHorizontal)
        .padding(.bottom, DS.Space.s)
    }

    private func open(_ result: SettingsSearchEntry?) {
        guard let result else { return }
        model.settingsSearchTarget = result.target
        model.selectedTab = result.page
        query = ""
    }
}
