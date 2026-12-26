import SwiftUI
import AppKit

final class ReadOnlyHelper: ChargingBackend {
    private(set) var writes: [String] = []
    let mode: String
    init(mode overrideMode: String? = nil) { mode = overrideMode ?? ProcessInfo.processInfo.environment["CG_FAKE_HELPER"] ?? "current" }
    let bundled = String((try? String(contentsOfFile: "NativeApp/Resources/chargegarden-helper-version.txt", encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    var release: String { bundled }

    /// Headless renderer-local copy of the display-environment probe. Duplicating the tiny CoreGraphics
    /// query keeps the production actor isolation unchanged while letting the fake helper represent the
    /// same steady-state environment the app would report.
    private static func rendererExternalDisplayConnected() -> Bool {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return false }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { return false }
        return displays.prefix(Int(count)).contains { CGDisplayIsBuiltin($0) == 0 }
    }
    struct Refused: Error {}
    struct Unreachable: Error {}
    func request(_ endpoint: String, payload: [String: Any]?) async throws -> Data {
        if payload != nil { writes.append(endpoint); throw Refused() }
        if mode == "missing" { throw Unreachable() }
        switch endpoint {
        case "/config": return Data(#"{"limit":80,"lowerLimitDelta":5,"preventIdleSleep":true,"preventSystemSleep":false,"disableChargingPreSleep":true,"controlMagSafeLED":"enabled"}"#.utf8)
        case "/version": return try JSONEncoder().encode(mode == "outdated" ? "v0.3.0" : bundled)
        case "/compatibility":
            return mode == "unsupported"
                ? Data(#"{"chargingControl":false,"chargeControlMode":"unsupported","sleepHooks":false,"magSafeLED":false,"adapterControl":false,"calibration":false}"#.utf8)
                : Data(#"{"chargingControl":true,"chargeControlMode":"legacy","sleepHooks":true,"magSafeLED":true,"adapterControl":true,"calibration":true}"#.utf8)
        case "/garden":
            let lastError = mode == "daemonerror" ? "temperature_read_failed" : ""
            // The real daemon serializes these environment fields. Seeding them from the fixture's
            // current headless environment models the steady state after the app's one startup
            // report, instead of manufacturing a recurring mismatch that is not idle work.
            let care: [String: Any] = [
                "version": 5,
                "heatEnabled": true,
                "maxTemperature": 35,
                "automaticDischarge": false,
                "dischargeTarget": 0,
                "topUp": false,
                "restoreLimit": 80,
                "paused": false,
                "heatHeld": false,
                "ownsAdapter": false,
                "keepAwakeDuringDischarge": false,
                "blinkDuringDischarge": false,
                "magSafeOffDuringSleep": false,
                "externalDisplay": Self.rendererExternalDisplayConnected(),
                "logLevel": "info",
                "status": "Maintaining charge limit",
                "lastError": lastError,
            ]
            return try JSONSerialization.data(withJSONObject: care, options: .sortedKeys) // byte-stable like the Go helper
        case "/garden/power": return Data(#"{"battery":"automatic","adapter":"low","lowSupported":true,"highSupported":false}"#.utf8)
        case "/garden/energy": return Data(#"{"processes":[{"pid":4242,"name":"Render Studio","impact":132},{"pid":4243,"name":"Browser","impact":46},{"pid":4244,"name":"backupd","impact":24}]}"#.utf8)
        default:
            if endpoint.hasPrefix("/telemetry") { return Data(#"{"calibration":{"phase":"Idle"}}"#.utf8) }
            return Data("{}".utf8)
        }
    }
    func rawRequest(_ endpoint: String, method: String, body: Data?) async throws -> Data { writes.append(endpoint); throw Refused() }
}

func uiTypeSizeLabel(_ size: DynamicTypeSize) -> String {
    switch size {
    case .xSmall: return "xSmall"
    case .small: return "small"
    case .medium: return "medium"
    case .large: return "large"
    case .xLarge: return "xLarge"
    case .xxLarge: return "xxLarge"
    case .xxxLarge: return "xxxLarge"
    case .accessibility1: return "accessibility1"
    case .accessibility2: return "accessibility2"
    case .accessibility3: return "accessibility3"
    case .accessibility4: return "accessibility4"
    case .accessibility5: return "accessibility5"
    @unknown default: return "unknown"
    }
}

/// Twelve real popovers in one capture: every Dynamic Type size at the popover's fixed size.
/// Clipping visible here is therefore product clipping, not a renderer scaling artefact.
struct PopoverDynamicTypeSheet: View {
    @ObservedObject var model: BatteryModel
    private let sizes = DynamicTypeSize.allCases
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(0..<4, id: \.self) { row in
                HStack(alignment: .top, spacing: 12) {
                    ForEach(0..<3, id: \.self) { column in
                        let index = row * 3 + column
                        if index < sizes.count {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(uiTypeSizeLabel(sizes[index])).font(.caption2).foregroundStyle(.secondary)
                                PopoverRoot(model: model)
                                    .dynamicTypeSize(sizes[index])
                                    .id(sizes[index])
                                    .overlay(Rectangle().stroke(Color.secondary.opacity(0.25), lineWidth: 0.5))
                            }
                        }
                    }
                }
            }
        }
        .padding(12)
    }
}

/// Contact sheet of the lane's interactive surfaces. The renderer applies accessibility-mode
/// overrides outside this view; the views inside are unchanged production views.
struct UIAccessibilityModeSheet: View {
    @ObservedObject var model: BatteryModel
    var typeSize: DynamicTypeSize
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ChargeWidget(model: model)
                .frame(width: 560, alignment: .leading)
            EnergyWidget(model: model)
                .frame(width: 560, alignment: .leading)
            PowerFlowView(model: model, tracksVisibility: false, initialDetails: true)
                .frame(width: 560, alignment: .leading)
            OnboardingView(model: model, initialStep: 0)
        }
        .padding(20)
        .dynamicTypeSize(typeSize)
    }
}


/// One offscreen contact sheet for every chart surface: dashboard-width telemetry cards,
/// popover-width compact telemetry cards, and the Insights long-term capacity chart. The
/// section labels are renderer evidence labels, not product copy.
struct ChartAuditSheet: View {
    @ObservedObject var model: BatteryModel
    var typeSize: DynamicTypeSize
    var endTime: Date
    private let kinds = ["levelGraph", "powerGraph", "temperatureGraph", "healthGraph", "cyclesGraph"]
    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Dashboard graph widgets").font(.headline)
                ForEach(kinds, id: \.self) { kind in
                    TelemetryGraph(model: model, history: model.telemetry, kind: kind, endTime: endTime)
                        .frame(width: 408, alignment: .leading)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Popover graph widgets").font(.headline)
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(kinds, id: \.self) { kind in
                        TelemetryGraph(model: model, history: model.telemetry, kind: kind, endTime: endTime)
                            .frame(width: 320, alignment: .leading)
                    }
                }
                .environment(\.cardDensity, .compact)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Insights capacity chart").font(.headline)
                CareCard(title: AppText.Insights.batteryHealthTrend, symbol: "chart.line.uptrend.xyaxis") {
                    let segments = InsightsMath.dailyCapacitySegments(model.dailyStats.entries)
                    let samples = segments.flatMap { $0 }
                    TelemetryChart(segments: segments, title: AppText.Insights.maxCapacityMah, color: model.accentColor,
                                   yDomain: TelemetryChart.paddedValueDomain(samples.map(\.value), includesZero: false),
                                   summaryValueText: { DisplayFormat.milliampHours(Int($0.rounded())) },
                                   typeSize: typeSize).equatable()
                }
                .frame(width: 430, alignment: .leading)
            }
        }
        .padding(20)
        .dynamicTypeSize(typeSize)
    }
}

/// Deterministic stand-in for the IOReport sampler: offscreen renders must not read the host's
/// live silicon power counters, or the power-flow strip changes between identical runs.
final class FixtureSoCSampler: SoCPowerSampler, @unchecked Sendable {
    override func sample(now: Date = Date()) -> SoCPower? {
        SoCPower(cpu: 2.4, gpu: 0.7, neuralEngine: 0, memory: 0.9, display: 0.4, media: 0.1, other: 0.3)
    }
}

/// Sendable mutable fixture flag for deterministic renderer state transitions. Only the
/// offscreen fixture writes it before rendering; production code never sees this type.
final class RenderFixtureFlag: @unchecked Sendable {
    var value = false
}
