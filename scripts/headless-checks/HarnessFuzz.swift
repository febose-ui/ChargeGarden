import Foundation
import SwiftUI
import AppKit

// Headless verification harness: links the app sources but never creates an
// NSApplication, window, status item or view host, and only writes to temp files.
// Run through scripts/check-headless.sh.
@MainActor func samplerFuzz() {
    var rng = SplitMix64(state: 0x5EED)
    let kinds = ["healthGraph", "cyclesGraph", "levelGraph", "powerGraph", "temperatureGraph"]
    let base = Date(timeIntervalSinceReferenceDate: 700_000_000)
    for trial in 0..<1500 {
        let count = rng.int(0..<3000)
        var time = base
        var points: [TelemetryPoint] = []
        points.reserveCapacity(count)
        for _ in 0..<count {
            time = time.addingTimeInterval(Double(rng.int(1..<400)))
            points.append(TelemetryPoint(
                time: time,
                percent: Double(rng.int(0..<101)),
                temperature: rng.int(0..<10) == 0 ? nil : 20 + rng.double() * 20,
                batteryWatts: -20 + rng.double() * 60,
                systemWatts: nil,
                health: rng.int(0..<3) == 0 ? nil : rng.double() * 100,
                cycles: rng.int(0..<3) == 0 ? nil : rng.int(0..<1500),
                plugged: rng.int(0..<2) == 0))
        }
        let window = points[...]
        let gapStarts = TelemetryGraph.gapStartIndices(in: window)
        let inputTimes = Set(window.map(\.time))
        expect(gapStarts.allSatisfy { window.indices.contains($0) }, "gap indices inside window (trial \(trial))")
        expect(zip(gapStarts, gapStarts.dropFirst()).allSatisfy { $0 < $1 }, "gap indices increasing (trial \(trial))")
        for kind in kinds {
            let value: (TelemetryPoint) -> Double? = { point in
                switch kind {
                case "healthGraph": return point.health
                case "cyclesGraph": return point.cycles.map(Double.init)
                case "temperatureGraph": return point.temperature
                case "powerGraph": return point.consumptionWatts
                default: return point.percent
                }
            }
            let out = TelemetryGraph.boundedBreakPoints(window: window, value: value)
            expect(out.count <= TelemetryGraph.chartPointBudget, "\(kind) bounded count \(out.count) (trial \(trial))")
            expect(zip(out, out.dropFirst()).allSatisfy { $0.time < $1.time }, "\(kind) output strictly ordered (trial \(trial))")
            expect(out.allSatisfy { inputTimes.contains($0.time) }, "\(kind) output only real samples (trial \(trial))")
            if let newest = window.last { expect(out.last?.time == newest.time, "\(kind) keeps the newest sample (trial \(trial))") }
            if let newestMeasured = window.last(where: { value($0) != nil }) {
                expect(out.contains { $0.time == newestMeasured.time }, "\(kind) keeps the newest measured sample (trial \(trial))")
            }
            for segment in TelemetryGraph.plotSegments(kind: kind, points: out, value: value) {
                expect(!segment.isEmpty && segment.allSatisfy { $0.value.isFinite }, "\(kind) segments are finite and non-empty (trial \(trial))")
                expect(zip(segment, segment.dropFirst()).allSatisfy { $0.time < $1.time }, "\(kind) segment ordered (trial \(trial))")
            }
            _ = TelemetryGraph.headlineState(kind: kind, points: out, value: value)
            _ = TelemetryGraph.chartNote(kind: kind, window: TelemetryGraphWindow(points: window, gapStarts: gapStarts), value: value)
        }
    }
}


@MainActor func chartInspectionFuzz() {
    var rng = SplitMix64(state: 0xC0FFEE)
    let base = Date(timeIntervalSinceReferenceDate: 730_000_000)
    for trial in 0..<400 {
        let count = rng.int(0..<300)
        var time = base
        var points: [TelemetryPoint] = []
        for _ in 0..<count {
            time = time.addingTimeInterval(Double(rng.int(1..<400)))
            points.append(TelemetryPoint(time: time, percent: Double(rng.int(0..<101)), temperature: nil, batteryWatts: 0, systemWatts: nil, health: nil, cycles: nil, plugged: nil))
        }
        let window = points[...]
        // Probe a time at, between and outside the samples.
        let probeOffset = rng.int(0..<max(1, count))
        let probe: Date
        if count > 0 {
            let anchor = points[probeOffset]
            probe = anchor.time.addingTimeInterval(Double(rng.int(-200..<200)))
        } else {
            probe = base
        }
        // lowerBound must be the first index whose time is at or after the probe.
        let low = ChartInspection.lowerBound(in: window, at: probe)
        let expectedLow = points.firstIndex { $0.time >= probe } ?? points.count
        expect(low == expectedLow, "lowerBound matches a linear scan (trial \(trial))")
        // sampleIndex is exact: non-nil iff the probe equals a stored time.
        let sample = ChartInspection.sampleIndex(in: window, at: probe)
        expect((sample != nil) == points.contains { $0.time == probe }, "sampleIndex is exact (trial \(trial))")
        if let index = sample { expect(window[index].time == probe, "sampleIndex names the exact sample (trial \(trial))") }
        // Stepping visits every raw sample and stops at the boundaries.
        if let first = points.first?.time, let stepped = ChartInspection.step(in: window, from: first, by: -1) {
            expect(stepped == first, "stepping back at the oldest sample is disabled (trial \(trial))")
        } else {
            expect(ChartInspection.step(in: window, from: points.first?.time, by: -1) == nil, "stepping back at the oldest sample is disabled (trial \(trial))")
        }
        if let last = points.last?.time {
            expect(ChartInspection.step(in: window, from: last, by: 1) == nil, "stepping forward at the newest sample is disabled (trial \(trial))")
            expect(ChartInspection.step(in: window, from: nil, by: 1) == last, "stepping without a selection lands on the newest sample (trial \(trial))")
            if let previous = ChartInspection.step(in: window, from: last, by: -1), points.count > 1 {
                expect(previous == points[points.count - 2].time, "stepping back reaches the previous raw sample (trial \(trial))")
            }
        }
        // target: a probe inside a long raw interval is a gap; otherwise it snaps to a real sample.
        let target = ChartInspection.target(in: window, at: probe)
        switch target {
        case .none: expect(points.isEmpty, "only an empty window has no target (trial \(trial))")
        case .sample(let t):
            expect(points.contains { $0.time == t }, "a sample target is a real sample (trial \(trial))")
            expect(abs(t.timeIntervalSince(probe)) <= TelemetryGraph.samplingGapInterval / 2, "a sample target is near the probe (trial \(trial))")
        case .beyondSamples(let edge, let after):
            expect(edge == (after ? points.last?.time : points.first?.time), "a beyond-samples target names the edge sample (trial \(trial))")
            expect(abs(edge.timeIntervalSince(probe)) > TelemetryGraph.samplingGapInterval / 2 && (after ? probe > edge : probe < edge),
                   "a beyond-samples target is only used with no sample nearby (trial \(trial))")
        case .gap(let start, let end):
            expect(start < probe && probe < end, "a gap target surrounds the probe (trial \(trial))")
            expect(end.timeIntervalSince(start) > TelemetryGraph.samplingGapInterval, "a gap target spans a real recording gap (trial \(trial))")
            let after = ChartInspection.lowerBound(in: window, at: probe)
            expect(after > window.startIndex && after < window.endIndex && window[after - 1].time == start && window[after].time == end, "a gap target names the bounding samples (trial \(trial))")
        }
    }
}




/// Fake helper for regressions: refuses every request and records it, so a test can prove it
/// never reached the charging helper (no charge, calibration or SMC action on this Mac).
