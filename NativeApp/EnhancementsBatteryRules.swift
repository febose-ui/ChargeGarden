import SwiftUI
import AppKit

// Pure battery-visual rules, split from EnhancementsBatteryBar.swift (relay7 R7-5): the
// mode mapping, animation pacing and bar geometry shared by the drawing views and the
// harness checks, separate from the Canvas code.

/// Pure visual mode mapping for battery animations, separated for unit checks.
enum BatteryVisualMode: Equatable {
    case charging, holding, discharging

    static func resolve(state: ChargePolicy.LiveState, topUp: Bool, calibrating: Bool) -> BatteryVisualMode {
        if topUp || state == .charging || calibrating { return .charging }
        if state == .holding { return .holding }
        return .discharging
    }

    var cycleSeconds: Double {
        switch self {
        case .charging: return 2.2
        case .holding: return 3.8
        case .discharging: return 3.0
        }
    }
}

/// Adaptive animation pacing that keeps active motion fluid while cutting unnecessary GPU/CPU
/// wakeups when holding/discharging or when macOS Low Power Mode is active.
enum BatteryAnimationPacing {
    static func interval(mode: BatteryVisualMode, lowPower: Bool, active: Bool) -> Double? {
        guard active else { return nil }
        if lowPower {
            return mode == .charging ? (1.0 / 12.0) : nil
        }
        switch mode {
        case .charging: return 1.0 / 24.0
        case .discharging: return 1.0 / 12.0
        case .holding: return 1.0 / 8.0
        }
    }

    static func flowInterval(lowPower: Bool, active: Bool, anyFlow: Bool) -> Double? {
        guard active && anyFlow else { return nil }
        return lowPower ? (1.0 / 12.0) : (1.0 / 24.0)
    }
}

enum BatteryBarLayout {
    // The battery silhouette has its own sub-grid: these tiny insets position text inside a
    // fixed-height pictogram, so they are component geometry rather than shared page spacing.
    static let inlineHorizontalInset: CGFloat = 5
    static let inlinePillFillThreshold = 0.12
    static let inlineFilledHorizontalInset: CGFloat = 6
    static let inlineEmptyHorizontalInset: CGFloat = 2
    static let inlineVerticalInset: CGFloat = 1.5
    static let badgeHorizontalInset: CGFloat = 5
    static let badgeCompactHorizontalInset: CGFloat = 4
    static let badgeVerticalInset: CGFloat = 1
    /// Inline battery text is redundant with the surrounding readouts. Once accessibility text
    /// would no longer fit inside the fixed-height bar, the bar stays graphical instead of clipping it.
    static func inlineTextFits(typeScale: CGFloat, compact: Bool) -> Bool {
        let base: CGFloat = compact ? 10 : 11
        let height: CGFloat = compact ? 24 : 18
        let fits = base * typeScale + 3 <= height
        // In the compact popover the labels are redundant with the header and target field, so
        // they leave at accessibility sizes even before their vertical fit becomes marginal.
        return fits && (!compact || typeScale <= 1.2)
    }
}
