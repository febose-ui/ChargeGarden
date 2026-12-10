import Foundation

// Charge-action availability, split from WidgetCharge.swift (relay7 R7-34): the pure blocker
// policy shared by the charge buttons, their tooltips/VoiceOver hints, the menu-bar context menu
// and the harness, separate from the widget's layout.

/// Why a charge action cannot run. Pure so the tooltip, VoiceOver hint and tests share the same
/// order: a missing helper or a calibration outranks a transient busy flag, and a capability
/// reason (firmware control, no adapter, target not below the level) outranks "wait".
enum ChargeActionAvailability {
    enum Blocker: Equatable {
        case none, helper, calibration, calibrationStopped, firmware, noAdapter, target, busy
    }
    static func topUpBlocker(ready: Bool, gardenReady: Bool, busy: Bool, calibrating: Bool, calibrationStopped: Bool, physicalAdapter: Bool) -> Blocker {
        if !ready || !gardenReady { return .helper }
        if calibrationStopped { return .calibrationStopped }
        if calibrating { return .calibration }
        if !physicalAdapter { return .noAdapter }
        if busy { return .busy }
        return .none
    }
    static func dischargeBlocker(ready: Bool, gardenReady: Bool, busy: Bool, calibrating: Bool, calibrationStopped: Bool,
                                 adapterControl: Bool, physicalAdapter: Bool, targetBelowLevel: Bool) -> Blocker {
        if !ready || !gardenReady { return .helper }
        if calibrationStopped { return .calibrationStopped }
        if calibrating { return .calibration }
        if !adapterControl { return .firmware }
        if !physicalAdapter { return .noAdapter }
        if !targetBelowLevel { return .target }
        if busy { return .busy }
        return .none
    }
    /// Resuming a paused charge only needs a reachable helper; it does not use direct pause
    /// control, so firmware-only helpers can still resume (relay7 R7-51).
    static func resumeBlocker(ready: Bool, gardenReady: Bool, busy: Bool, calibrating: Bool, calibrationStopped: Bool) -> Blocker {
        if !ready || !gardenReady { return .helper }
        if calibrationStopped { return .calibrationStopped }
        if calibrating { return .calibration }
        if busy { return .busy }
        return .none
    }
    static func stopBlocker(ready: Bool, gardenReady: Bool, busy: Bool, calibrating: Bool, calibrationStopped: Bool, directControl: Bool) -> Blocker {
        if !ready || !gardenReady { return .helper }
        if calibrationStopped { return .calibrationStopped }
        if calibrating { return .calibration }
        if !directControl { return .firmware }
        if busy { return .busy }
        return .none
    }
    enum Action { case topUp, discharge, stop }
    static func message(_ blocker: Blocker, for action: Action) -> String? {
        switch blocker {
        case .none: return nil
        case .helper: return AppText.ActionCopy.installOrUpdateHelperFirst
        case .calibration: return AppText.EnhancementsPresets.unavailableDuringCalibration
        case .calibrationStopped: return AppText.EnhancementsPresets.unavailableCalibrationStopped
        case .firmware: return action == .stop ? AppText.WidgetCharge.directControlUnavailable : AppText.ActionCopy.firmwareNoAdapterControl
        case .noAdapter: return action == .topUp ? AppText.ActionCopy.topUpNeedsAdapter : AppText.ActionCopy.dischargeNeedsAdapter
        case .target: return AppText.WidgetCharge.targetMustBeBelowLevel
        case .busy: return AppText.ActionCopy.anotherChargingOperation
        }
    }
}
