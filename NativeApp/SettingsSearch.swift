import SwiftUI

/// Pure settings-search ranking. Entries keep the English copy key beside the active translation
/// so Portuguese and English queries both find the same control even after the language changes.
struct SettingsSearchEntry: Identifiable, Equatable {
    let id: String
    let titleKey: String
    let detailKey: String
    let page: String
    var anchorID: String? = nil
    var title: String { CopyText.tr(titleKey) }
    var detail: String { CopyText.tr(detailKey) }
    var target: SettingsSearchTarget { SettingsSearchTarget(id: anchorID ?? id, page: page) }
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
        .init(id: "notifications", titleKey: "Notifications", detailKey: "Alerts for blocked actions, charging above the limit and macOS calibration cable steps.", page: "general"),
        .init(id: "longevity", titleKey: "Apply Longevity Profile", detailKey: "50% charge limit", page: "charge"),
        .init(id: "below80", titleKey: "Allow Charge Limits Below 80%", detailKey: "Allows lower limits that further reduce charge exposure, at the cost of portable runtime.", page: "charge"),
        .init(id: "after-calibration", titleKey: "When macOS finishes charging to full", detailKey: "macOS automatic calibration owns charging until its override ends. Charge changes are locked while that system override is active.", page: "charge"),
        .init(id: "magsafe-indicate", titleKey: "Indicate Charge Limit", detailKey: "Green once your charge limit is reached; orange while charging or discharging toward it. Off: macOS controls the LED.", page: "magsafe"),
        .init(id: "magsafe-blink", titleKey: "Blink Orange during Discharge", detailKey: "Blinks orange while a controlled discharge is moving the battery toward its target.", page: "magsafe"),
        .init(id: "magsafe-led", titleKey: "LED Setting", detailKey: "Green once your charge limit is reached; orange while charging or discharging toward it. Off: macOS controls the LED.", page: "magsafe"),
        .init(id: "energy-threshold", titleKey: "Show Apps Above", detailKey: "Low lists apps with light energy use too; Medium is close to what macOS reports; High only shows the most demanding apps, such as video editors, 3D tools and games.", page: "energy"),
        .init(id: "energy-background", titleKey: "Include Background Processes", detailKey: "Also lists background processes and system services (for example mediaanalysisd). They usually can't be quit safely, so they have no Quit button.", page: "energy"),
        .init(id: "power-widget", titleKey: "Power Mode widget", detailKey: "Full always shows power-mode controls; Compact hides the widget until Low or High Power Mode is active.", page: "energy"),
        .init(id: "disable-sleep-limit", titleKey: "Disable Sleep until Charge Limit", detailKey: "While plugged in and charging toward your limit, the Mac stays awake (even with the lid closed). At the limit, or when you unplug, normal sleep comes back.", page: "sleep"),
        .init(id: "manual-sleep", titleKey: "Re-enable Sleep when Unplugged", detailKey: "With this on, Sleep Control ends as soon as you unplug and can't be started on battery.", page: "sleep"),
        .init(id: "display-sleep", titleKey: "Allow Display Sleep and Screen Saver", detailKey: "These apply whenever ChargeGarden keeps your Mac awake: Disable Sleep until Charge Limit, Sleep Control, Calibration Mode or Discharge with the lid closed.", page: "sleep"),
        .init(id: "mute-display", titleKey: "Mute when Display is off and Sleep is Disabled", detailKey: "These apply whenever ChargeGarden keeps your Mac awake: Disable Sleep until Charge Limit, Sleep Control, Calibration Mode or Discharge with the lid closed.", page: "sleep"),
        .init(id: "lock-lid", titleKey: "Lock Screen when Lid Closed while Sleep Disabled", detailKey: "Locks when you close the lid while plugged in, ChargeGarden is keeping the Mac awake and no external display is connected.", page: "sleep"),
        .init(id: "stop-on-quit", titleKey: "Stop Charging when App Closed", detailKey: "On: quitting ChargeGarden stops charging at the current level until you open it again. Off: the helper keeps holding your charge limit while the app is closed, so the Mac never charges past it.", page: "sleep"),
        .init(id: "discharge-lid", titleKey: "Discharge with Lid Closed", detailKey: "Keeps the Mac awake during Discharge so it continues with the lid closed. In clamshell mode (external display) ChargeGarden does this automatically.", page: "sleep"),
        .init(id: "menubar-percentage", titleKey: "Show Percentage", detailKey: "Live Status shows what the Mac is doing: leaf + bolt = charging, leaf + pause = holding at the limit, leaf + arrow = plugged in but running on battery, outline leaf = unplugged. Heat Protection, Top Up and Calibration add their own badge.", page: "menubar"),
        .init(id: "menubar-tint", titleKey: "Low Power Mode Tint", detailKey: "Tints the menu bar icon yellow while Low Power Mode is active.", page: "menubar"),
        .init(id: "separate-menu-items", titleKey: "Separate Menu Bar Items", detailKey: "Each value is its own menu bar item, left of the icon: ⌘-drag it anywhere and it stays there after a relaunch. Changing the list here lines them up in list order again. The percentage stays with the icon.", page: "menubar"),
        .init(id: "menu-spacing", titleKey: "Menu Bar Item Spacing", detailKey: "All values share the icon's menu bar item, which redraws the least.", page: "menubar"),
        .init(id: "menu-update-interval", titleKey: "Menu Bar Update Interval", detailKey: "Live Status shows what the Mac is doing: leaf + bolt = charging, leaf + pause = holding at the limit, leaf + arrow = plugged in but running on battery, outline leaf = unplugged. Heat Protection, Top Up and Calibration add their own badge.", page: "menubar"),
        .init(id: "menu-right-click", titleKey: "Menu Bar Right-Click", detailKey: "Configure ordered metrics, icon styles, spacing and quick actions.", page: "menubar"),
        .init(id: "popover-percentage", titleKey: "Show Percentage", detailKey: "Shows the large charge percentage in the popover header.", page: "popover"),
        .init(id: "popover-startup", titleKey: "Show on Startup", detailKey: "Opens the popover once after ChargeGarden launches.", page: "popover"),
        .init(id: "popover-animation", titleKey: "Popup Animation", detailKey: "Animates the popover as it opens and closes.", page: "popover"),
        .init(id: "graph-history", titleKey: "Graph History", detailKey: "Sets how much history the popover and dashboard graphs show.", page: "popover"),
        .init(id: "reduce-transparency", titleKey: "Reduce Transparency", detailKey: "Uses more solid window and sidebar backgrounds.", page: "appearance"),
        .init(id: "restore-layout", titleKey: "Restore Window Layout on Relaunch", detailKey: "Reopens the dashboard at its previous size and position.", page: "appearance"),
        .init(id: "theme", titleKey: "Appearance Mode", detailKey: "Change the theme, accent, Dock icon, or dashboard spacing.", page: "appearance"),
        .init(id: "accent", titleKey: "Accent Color", detailKey: "Change the theme, accent, Dock icon, or dashboard spacing.", page: "appearance"),
        .init(id: "dashboard-layout", titleKey: "Open Dashboard Layout Editor", detailKey: "Add, remove and reorder widgets with Edit layout on the Dashboard.", page: "appearance"),
        .init(id: "user-switching", titleKey: "Apply My Limit on User Switching", detailKey: "Keeps your charge limit when another user account becomes active.", page: "general"),
        .init(id: "background-updates", titleKey: "Background Dashboard Updates", detailKey: "Keeps dashboard values current while the window is not visible.", page: "general"),
        .init(id: "fahrenheit", titleKey: "Show Temperatures in Fahrenheit", detailKey: "Uses Fahrenheit everywhere temperatures are shown; exports stay exact.", page: "general"),
        .init(id: "backup", titleKey: "Back Up Settings…", detailKey: "Saves or restores preferences, schedules and task history as one JSON file. Helper-owned battery settings are not included.", page: "general"),
        .init(id: "restore-settings", titleKey: "Restore Settings…", detailKey: "Saves or restores preferences, schedules and task history as one JSON file. Helper-owned battery settings are not included.", page: "general"),
        .init(id: "helper-install", titleKey: "Install / Update Helper…", detailKey: "The small privileged helper applies charge-control settings; ChargeGarden itself cannot write charging state.", page: "general"),
        .init(id: "helper-remove", titleKey: "Remove charging helper…", detailKey: "The small privileged helper applies charge-control settings; ChargeGarden itself cannot write charging state.", page: "general"),
        .init(id: "onboarding", titleKey: "Onboarding and Quick Setup Survey…", detailKey: "Revisit the first-run guide or return ChargeGarden's own settings to their defaults.", page: "general"),
        .init(id: "reset-settings", titleKey: "Reset Settings…", detailKey: "Revisit the first-run guide or return ChargeGarden's own settings to their defaults.", page: "general")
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
