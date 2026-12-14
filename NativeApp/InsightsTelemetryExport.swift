import Foundation
import OSLog
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Timed telemetry export

/// The graph's own windows, reused so a CSV covers the interval the user was looking at.
enum TelemetryExportRange: Int, CaseIterable, Identifiable {
    case fifteenMinutes = 15
    case oneHour = 60
    case sixHours = 360
    case day = 1440

    var id: Int { rawValue }
    var minutes: Int { rawValue }
    var title: String {
        switch self {
        case .fifteenMinutes: return CopyText.tr("15 minutes")
        case .oneHour: return CopyText.tr("1 hour")
        case .sixHours: return CopyText.tr("6 hours")
        case .day: return CopyText.tr("24 hours")
        }
    }
    var shortTitle: String {
        switch self {
        case .fifteenMinutes: return "15m"
        case .oneHour: return "1h"
        case .sixHours: return "6h"
        case .day: return "24h"
        }
    }
    var fileToken: String { shortTitle }
}

struct TelemetryExportSelection {
    var range: TelemetryExportRange
    var start: Date
    var end: Date
    var points: [TelemetryPoint]
    var isEmpty: Bool { points.isEmpty }
}

enum TelemetryExportOutcome: Equatable {
    case cancelled
    case empty(TelemetryExportRange)
    case saved(String)
    case failed(ExportFailure)
}

/// Why a file export failed, classified from the Cocoa error so the user gets a friendly
/// explanation and a recovery step instead of a raw system error string. Shared by the
/// telemetry/daily CSV exports, the diagnostics report and the settings backup.
enum ExportFailure: Equatable {
    /// macOS denied write access to the chosen folder.
    case permission
    /// The destination disk is full.
    case noSpace
    /// The destination folder vanished (ejected disk, removed network share).
    case missingDestination
    /// Anything else; the underlying detail is kept for diagnosis.
    case other(String)

    static func classify(_ error: Error) -> ExportFailure {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain {
            switch ns.code {
            case NSFileWriteNoPermissionError, NSFileReadNoPermissionError: return .permission
            case NSFileWriteOutOfSpaceError: return .noSpace
            case NSFileNoSuchFileError, NSFileReadNoSuchFileError: return .missingDestination
            default: break
            }
        }
        return .other(error.localizedDescription)
    }
}

enum TelemetryExportCopy {
    static var pickerLabel: String { CopyText.tr("Telemetry export range") }
    static var pickerHint: String { CopyText.tr("Chooses how far back the raw telemetry export goes.") }
    static var exportHint: String { CopyText.tr("Exports every raw sample in the selected range as CSV. Opens a Save panel.") }
    static var dailyHint: String { CopyText.tr("Exports one measured row per day as CSV. Opens a Save panel.") }

    static func preview(count: Int, range: TelemetryExportRange) -> String {
        let template = count == 1
            ? CopyText.tr("{count} raw sample in the last {range} — no chart thinning.")
            : CopyText.tr("{count} raw samples in the last {range} — no chart thinning.")
        return CopyText.format(template, values: [
            "count": DisplayFormat.decimal(Double(count), digits: 0, grouped: true),
            "range": range.title
        ])
    }
    static func empty(range: TelemetryExportRange) -> String {
        CopyText.format("No recorded samples in the last {range}. Nothing will be exported.", values: ["range": range.title])
    }
    /// Friendly failure copy for every export/save path: what happened plus the recovery step,
    /// never a raw Cocoa error on its own. Unexpected errors keep their detail in parentheses
    /// because support may need it, but the recovery guidance always comes first in meaning.
    static func failureMessage(_ failure: ExportFailure) -> String {
        switch failure {
        case .permission:
            return CopyText.tr("macOS won't let ChargeGarden write to that folder. Choose a folder you own, such as Documents or Downloads, and export again.")
        case .noSpace:
            return CopyText.tr("The disk is full, so nothing was saved. Free up some space and export again.")
        case .missingDestination:
            return CopyText.tr("That folder is no longer available — the disk may have been ejected. Reconnect it or choose another folder, and export again.")
        case .other(let detail):
            return CopyText.format("The file could not be saved ({error}). Try a different folder, or export again.", values: ["error": detail])
        }
    }

    static func dailyCount(_ entries: [DailyStat]) -> String {
        if entries.isEmpty { return CopyText.tr("No daily rows recorded yet.") }
        let template = entries.count == 1 ? CopyText.tr("{count} daily row recorded.") : CopyText.tr("{count} daily rows recorded.")
        return CopyText.format(template, values: ["count": DisplayFormat.decimal(Double(entries.count), digits: 0, grouped: true)])
    }
}

extension InsightsMath {
    /// A cancelled Save panel clears any earlier success instead of leaving a file name that was
    /// never written on screen.
    static func telemetryExportMessage(_ outcome: TelemetryExportOutcome) -> String {
        switch outcome {
        case .cancelled: return ""
        case .empty(let range):
            return CopyText.format("No recorded samples in the last {range}. Nothing was exported.", values: ["range": range.title])
        case .saved(let name):
            return CopyText.format("Saved {name}", values: ["name": name])
        case .failed(let failure):
            return TelemetryExportCopy.failureMessage(failure)
        }
    }
}
