import SwiftUI
import AppKit
import Combine

// Split from StatusBarController.swift (relay3 item 5): click handling, context menu and menu actions.
extension StatusBarController {
    @objc func clicked(_ sender: NSStatusBarButton) {
        let event = NSApplication.shared.currentEvent
        if event?.type == .leftMouseDown || event?.type == .leftMouseUp || event?.type == .rightMouseDown || event?.type == .rightMouseUp { return }
        if PopoverClickPolicy.shouldIgnoreClick(eventType: event?.type, modifiers: event?.modifierFlags ?? []) { return }
        let source = valueItems.values.first { $0.button === sender } ?? item
        handleClick(on: source, button: sender, eventType: event?.type, modifiers: event?.modifierFlags ?? [])
    }

    func handleClick(on source: NSStatusItem, button: NSStatusBarButton, eventType: NSEvent.EventType?, modifiers: NSEvent.ModifierFlags) {
        if PopoverClickPolicy.isSecondaryClick(eventType: eventType, modifiers: modifiers) {
            switch model.state.preferences.rightClickAction {
            case "none": return
            case "context": closePopover(reason: "context menu"); showContext(on: source); return
            case "toggleCharging": toggleCharging(); return
            case "toggleLowPower": toggleLowPower(); return
            case "dashboard": showMain(); return
            default: break // "popover": like left click
            }
        }
        togglePopover(from: button)
    }

    /// Builds the right-click menu. Internal so the self-test can inspect and invoke the same
    /// item the user sees, instead of a duplicate copy of its state.
    func makeContextMenu() -> NSMenu {
        let menu = NSMenu()
        // Explicit enable states must stand: with auto-enabling the menu would re-enable an item
        // whose target merely responds to the selector, undoing the reason-based disabling.
        menu.autoenablesItems = false
        if let item = MenuBarReadoutText.retryItem(model: model) {
            let retry = NSMenuItem(title: item.title, action: #selector(retryBatteryReading), keyEquivalent: "")
            retry.target = self
            retry.isEnabled = item.enabled
            retry.toolTip = item.toolTip
            menu.addItem(retry)
            menu.addItem(.separator())
        }
        let charging = model.care?.paused == true ? AppText.StatusBarController.startCharging : AppText.StatusBarController.stopCharging
        // The popover disables these when the helper, adapter, calibration or firmware cannot run
        // them; the menu bar must not silently attempt the same impossible action (relay7 R7-9).
        let topUpBlocker = model.menuTopUpBlocker
        let chargeBlocker = model.menuChargingBlocker
        let topUpReason = ChargeActionAvailability.message(topUpBlocker, for: .topUp)
        let chargeReason = ChargeActionAvailability.message(chargeBlocker, for: .stop)
        let lowPowerReason = model.lowPowerSupported ? nil : AppText.ActionCopy.lowPowerUnavailable
        for (title, selector) in [(AppText.StatusBarController.topUp, #selector(topUp)), (charging, #selector(toggleChargingAction)), (AppText.StatusBarController.turnLowPowerMode(active: lowPowerActive), #selector(toggleLowPowerAction)), (AppText.StatusBarController.dashboard, #selector(showMain)), (AppText.Common.settings, #selector(showSettings)), (AppText.StatusBarController.quit, #selector(quit))] {
            let action = NSMenuItem(title: title, action: selector, keyEquivalent: ""); action.target = self
            if selector == #selector(showMain) || selector == #selector(quit) { menu.addItem(.separator()) }
            switch selector {
            case #selector(topUp):
                action.isEnabled = topUpBlocker == .none
                action.toolTip = topUpReason
            case #selector(toggleChargingAction):
                action.isEnabled = chargeBlocker == .none
                action.toolTip = chargeReason
            case #selector(toggleLowPowerAction):
                action.isEnabled = lowPowerReason == nil
                action.toolTip = lowPowerReason
            default: break
            }
            menu.addItem(action)
        }
        return menu
    }

    func showContext(on item: NSStatusItem) {
        item.menu = makeContextMenu(); item.button?.performClick(nil); item.menu = nil
    }

    /// A menu item can still deliver its action after the menu closed, so the same pending-read
    /// guard protects it. The item itself is disabled while a read is pending.
    @objc func retryBatteryReading() {
        _ = model.requestBatteryRetry()
    }

    func toggleCharging() { Task { await model.run(.init(action: model.care?.paused == true ? .resume : .stopCharging)) } }

    func toggleLowPower() { Task { await model.run(.init(action: lowPowerActive ? .lowPowerOff : .lowPowerOn)) } }

    @objc func toggleChargingAction() { toggleCharging() }

    @objc func toggleLowPowerAction() { toggleLowPower() }

    @objc func topUp() { Task { await model.run(.init(action: .topUp)) } }

    @objc func showSettings() {
        closePopover(reason: "open settings")
        model.settingsSearchTarget = nil
        model.selectedTab = "general"
        DashboardWindowController.shared.show(model: model)
    }

    @objc func showMain() {
        model.settingsSearchTarget = nil
        closePopover(reason: "open dashboard"); model.selectedTab = "dashboard"
        DashboardWindowController.shared.show(model: model)
    }

    @objc func quit() { NSApplication.shared.terminate(nil) }
}


// Both the app and status menus must respect the same hardware and operation state.
extension BatteryModel {
    var menuTopUpBlocker: ChargeActionAvailability.Blocker {
        ChargeActionAvailability.topUpBlocker(
            ready: ready, gardenReady: gardenReady, busy: busy,
            calibrating: calibrationActive, calibrationStopped: calibrationStopped,
            physicalAdapter: battery.physicalAdapter,
            chargingControl: capabilities.chargingControl,
            batteryMissing: batteryHardwareMissing)
    }
    var menuChargingBlocker: ChargeActionAvailability.Blocker {
        care?.paused == true
            ? ChargeActionAvailability.resumeBlocker(
                ready: ready, gardenReady: gardenReady, busy: busy,
                calibrating: calibrationActive, calibrationStopped: calibrationStopped,
                batteryMissing: batteryHardwareMissing)
            : ChargeActionAvailability.stopBlocker(
                ready: ready, gardenReady: gardenReady, busy: busy,
                calibrating: calibrationActive, calibrationStopped: calibrationStopped,
                directControl: directControl, batteryMissing: batteryHardwareMissing)
    }
}
