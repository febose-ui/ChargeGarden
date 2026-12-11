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

/// Menu-like keyboard selection for the search results. The text field keeps focus while Up and
/// Down choose a result; Return opens the selection (or the first match) and Escape clears the
/// search. Keeping the movement pure makes the wrap/clamp behaviour testable without
/// synthesizing key events.
enum SettingsSearchKeyboard {
    static func movedIndex(current: Int?, direction: Int, count: Int) -> Int? {
        guard count > 0 else { return nil }
        if direction > 0 { return ((current ?? -1) + 1) % count }
        if direction < 0 { return current.map { $0 <= 0 ? count - 1 : $0 - 1 } ?? count - 1 }
        return current.map { min(max(0, $0), count - 1) }
    }
    static func clamped(_ current: Int?, count: Int) -> Int? {
        guard count > 0, let current else { return nil }
        return min(max(0, current), count - 1)
    }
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
    @State private var selectedResult: Int?
    private var results: [SettingsSearchEntry] { SettingsSearchCatalog.search(query, limit: 5) }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            TextField(AppText.ReferenceLayout.searchSettings, text: $query)
                .textFieldStyle(.roundedBorder)
                .dsFont(size: DS.Font.pageSubtitleSize)
                .accessibilityLabel(AppText.ReferenceLayout.searchSettings)
                .onKeyPress(keys: [.downArrow, .upArrow]) { key in
                    let direction = key.key == .downArrow ? 1 : -1
                    selectedResult = SettingsSearchKeyboard.movedIndex(current: selectedResult, direction: direction, count: results.count)
                    return selectedResult == nil ? .ignored : .handled
                }
                .onKeyPress(keys: [.escape]) { _ in
                    guard !query.isEmpty else { return .ignored }
                    query = ""
                    selectedResult = nil
                    return .handled
                }
                .onChange(of: query) { _, _ in selectedResult = nil }
                .onChange(of: results.count) { _, count in selectedResult = SettingsSearchKeyboard.clamped(selectedResult, count: count) }
                .onSubmit { open(SettingsSearchKeyboard.clamped(selectedResult, count: results.count).map { results[$0] } ?? results.first) }
            if !query.isEmpty {
                if results.isEmpty {
                    Text(AppText.ReferenceLayout.noMatchingSettings).dsFont(style: .caption).foregroundStyle(.secondary)
                        .padding(.horizontal, DS.Space.xs)
                } else {
                    ForEach(Array(results.enumerated()), id: \.element.id) { index, result in
                        let selected = selectedResult == index
                        Button { open(result) } label: {
                            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                                Text(result.title).dsFont(style: .caption, weight: .semibold).frame(maxWidth: .infinity, alignment: .leading)
                                Text(result.detail).dsFont(style: .caption2).foregroundStyle(.secondary).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.horizontal, DS.Space.s)
                            .padding(.vertical, DS.Space.xs)
                            .background(Color.primary.opacity(selected ? 0.11 : 0.05), in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).strokeBorder(model.accentColor.opacity(selected ? 0.55 : 0), lineWidth: 1))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(AppText.ReferenceLayout.showsTheSettingOnItsPage)
                        .accessibilityAddTraits(selected ? .isSelected : [])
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
        selectedResult = nil
    }
}
