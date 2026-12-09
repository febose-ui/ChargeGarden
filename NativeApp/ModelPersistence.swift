import SwiftUI
import AppKit
import ServiceManagement

// Split from Model.swift (relay3 item 3): settings persistence and preference application.
extension BatteryModel {
    func persist() {
        do { try store.save(state) } catch { message = AppText.ActionCopy.settingsNotSaved(error.localizedDescription) }
    }

    func customize(_ change: (inout Preferences) -> Void) {
        change(&state.preferences)
        Self.keepAppReachable(&state.preferences)
        persist()
        applyPreferences()
    }

    static func keepAppReachable(_ preferences: inout Preferences) {
        // When the menu bar entry is hidden, keep a way to reach the app through the Dock.
        if preferences.iconStyle == "none" && !preferences.menuItems.contains("percentage") {
            preferences.showDockIcon = true; preferences.showOnStartup = true
        }
    }

    func replaceSettings(_ replacement: SavedState, backupExtension: String) throws {
        let files = FileManager.default
        if files.fileExists(atPath: store.url.path) {
            let standardBackup = store.url.appendingPathExtension(backupExtension)
            let backup = files.fileExists(atPath: standardBackup.path)
                ? store.url.appendingPathExtension(backupExtension + "-" + UUID().uuidString)
                : standardBackup
            try files.copyItem(at: store.url, to: backup)
        }
        var updated = replacement
        Self.keepAppReachable(&updated.preferences)
        try store.save(updated, explicitlyReplacing: true)
        state = updated
        applyPreferences()
    }

    func applyPreferences() {
        CopyText.setPreference(state.preferences.copyLanguage)
        updateDisplayAssertion()
        restartTimer()
        sleepExtras.configure(model: self)
        let policy: NSApplication.ActivationPolicy = state.preferences.showDockIcon ? .regular : .accessory
        if NSApplication.shared.activationPolicy() != policy { NSApplication.shared.setActivationPolicy(policy) }
    }
}
