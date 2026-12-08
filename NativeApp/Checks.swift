#if SELF_TEST
import Foundation
import AppKit
import SwiftUI

@main struct NativeChecks {
    @MainActor static func main() async throws {
        let ctx = NativeCheckContext()
        defer { if let temp = ctx.temp { try? FileManager.default.removeItem(at: temp) } }
        try await ctx.runAutomationAndSchedulingChecks()
        try await ctx.runReadoutFreshnessChecks()
        try await ctx.runSystemTimeEstimateChecks()
        try await ctx.runSurfaceChecks()
        try await ctx.runChargeLimitCardChecks()
        try await ctx.runHealthCardChecks()
        try await ctx.runTelemetryHistoryChecks()
        try await ctx.runChartWindowChecks()
        try await ctx.runChartGapChecks()
        try await ctx.runChartNoteChecks()
        try await ctx.runChartInspectionChecks()
        try await ctx.runPowerSourceChecks()
        try await ctx.runPolicyAndGuidanceChecks()
        try await ctx.runRuntimeEstimateChecks()
        try await ctx.runPersistenceAndHardwareChecks()
    }
}
#endif
