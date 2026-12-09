import SwiftUI
import AppKit
import ServiceManagement

// Split from Model.swift (relay3 item 3): session switches, launch notices and helper environment reporting.
extension BatteryModel {
    /// Fast User Switching: this user is back on screen, so their own limit applies again.
    func sessionBecameActive() async {
        sessionActive = true
        await refresh()
        if ready && SessionPolicy.reapplyLimit(enabled: state.preferences.perUserLimits, sessionActive: sessionActive, calibrating: calibrationActive, ownLimit: state.preferences.target, helperLimit: config["limit"] as? Int, topUp: care?.topUp == true) {
            await run(.init(action: .setLimit, target: state.preferences.target))
        }
    }

    /// Clamshell discharge: the helper keeps the Mac awake during Discharge while an external
    /// display is connected, so it needs to know. Sent only when the answer changes.
    func reportExternalDisplayIfNeeded() async {
        guard (care?.version ?? 0) >= Self.currentHelperProtocol, sessionActive, !reportingExternalDisplay else { return }
        let external = SleepExtras.externalDisplayConnected()
        guard careValues["externalDisplay"] as? Bool != external else { return }
        reportingExternalDisplay = true
        defer { reportingExternalDisplay = false }
        do {
            _ = try await backend.request("/garden", payload: ["externalDisplay": external])
            if gardenReady { careValues["externalDisplay"] = external }
        } catch {
            update(\.message, AppText.ActionCopy.helperCouldNotReportExternalDisplay(error.localizedDescription))
        }
    }

    /// Helper log level: info by default, debug only while troubleshooting.
    var helperDebugLogging: Bool { careValues["logLevel"] as? String == "debug" }

    /// "Stop Charging when App Closed": undo the pause this app made when it last quit.
    func resumeAfterAppClosedIfNeeded() async {
        guard gardenReady, !appClosedResumeChecked else { return }
        appClosedResumeChecked = true
        guard state.preferences.pausedForQuit else { return }
        if AppClosedPolicy.shouldResumeOnLaunch(pausedForQuit: true, helperPaused: care?.paused == true) {
            do { _ = try await backend.request("/garden", payload: ["action": "cancel"]); log(AppText.ActionCopy.stopChargingWhenAppClosed, AppText.ActionCopy.chargingControlResumedAfterRelaunch, success: true) }
            catch { log(AppText.ActionCopy.stopChargingWhenAppClosed, AppText.ActionCopy.couldNotResumeCharging(error.localizedDescription), success: false); appClosedResumeChecked = false; return }
        }
        state.preferences.pausedForQuit = false; persist()
    }

    /// Launch-time over-limit check and once-per-episode macOS calibration reconnect prompt.
    func evaluateNotices() {
        if !launchCheckDone && gardenReady {
            launchCheckDone = true
            let limit = currentLimit
            if Date().timeIntervalSince(launchDate) < 180, Self.chargedOverLimit(percent: battery.percent, limit: limit, topUp: care?.topUp == true, calibrating: calibrationActive, systemOverride: careValues["systemOverride"] as? Bool == true) {
                let notice = overLimitNotice(percent: battery.percent, limit: limit)
                launchNotice = notice
                Notifier.post(notice.title, AppText.ActionCopy.batteryAboveLimitNotification(percent: battery.percent, limit: limit), id: notice.id)
            }
        }
        let reconnect = needsCableReconnect
        if reconnect && !reconnectNotified { Notifier.post(AppText.ActionCopy.reconnectYourChargingCable, AppText.ActionCopy.macOSCalibrationChargingPastLimit, id: "reconnect") }
        reconnectNotified = reconnect
    }
}
