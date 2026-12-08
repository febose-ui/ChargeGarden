#if SELF_TEST
import Foundation
import AppKit
import SwiftUI

extension NativeCheckContext {
    func runChartNoteChecks() async throws {
        // Health/Cycles chart notes: the native card must say why a line is broken using only
        // the raw selected window. The note distinguishes a recording gap (no samples at all)
        // from a contiguous stretch where snapshots omitted the field, aggregates counts on one
        // quiet line, and stays out of the full and no-data states. All fixtures are in memory.
        let noteClock = FakeClock(readoutStart)
        let noteEnd = noteClock.now
        let noteStart = noteEnd.addingTimeInterval(-3600)
        let noteReader = FixtureBatteryReader([BatterySnapshot()])
        let noteFake = FakeBackend()
        let noteModel = BatteryModel(backend: noteFake, store: StateStore(url: temp.appendingPathComponent("telemetry-note-model.json")), startPolling: false,
                                     batteryReader: { await noteReader.next() }, now: { noteClock.now })
        noteModel.state.preferences.graphMinutes = 60
        func notePoint(_ minute: Int, health: Double?, cycles: Int?) -> TelemetryPoint {
            let time = minute == 60 ? noteEnd : noteStart.addingTimeInterval(Double(minute) * 60)
            return TelemetryPoint(time: time, percent: 60, temperature: nil, batteryWatts: 0, systemWatts: nil,
                                  health: health, cycles: cycles, healthAvailable: health != nil, cyclesAvailable: cycles != nil, plugged: nil)
        }
        func notePoint(_ time: Date, health: Double?, cycles: Int?) -> TelemetryPoint {
            TelemetryPoint(time: time, percent: 60, temperature: nil, batteryWatts: 0, systemWatts: nil,
                           health: health, cycles: cycles, healthAvailable: health != nil, cyclesAvailable: cycles != nil, plugged: nil)
        }
        func noteHistory(_ name: String, _ points: [TelemetryPoint]) -> TelemetryHistory {
            let history = TelemetryHistory(file: temp.appendingPathComponent("telemetry-note-\(name).json"))
            history.points = points
            return history
        }
        let gapOnlyNoteHistory = noteHistory("gap-only", (0...10).map { notePoint($0, health: 90, cycles: 0) }
                                             + (50...60).map { notePoint($0, health: 91, cycles: 1) })
        let missingOnlyNoteHistory = noteHistory("missing-only", (0...9).map { notePoint($0, health: 90, cycles: 0) }
                                                 + (10...29).map { notePoint($0, health: nil, cycles: nil) }
                                                 + (30...60).map { notePoint($0, health: 91, cycles: 1) })
        let mixedNoteHistory = noteHistory("mixed", (0...4).map { notePoint($0, health: 90, cycles: 0) }
                                           + (10...14).map { notePoint($0, health: 91, cycles: 1) }
                                           + (15...19).map { notePoint($0, health: nil, cycles: nil) }
                                           + (20...60).map { notePoint($0, health: 92, cycles: 2) })
        let allUnknownNoteHistory = noteHistory("all-unknown", (0...10).map { notePoint($0, health: nil, cycles: nil) }
                                                + (50...60).map { notePoint($0, health: nil, cycles: nil) })
        let emptyNoteHistory = noteHistory("empty", [])
        let denseNoteStart = noteEnd.addingTimeInterval(-86400)
        let denseNoGapNoteHistory = noteHistory("dense-no-gap", (0...1440).map { index in
            notePoint(denseNoteStart.addingTimeInterval(Double(index) * 60), health: 90, cycles: 0)
        })
        let boundaryNoteHistory = noteHistory("boundary", [
            notePoint(noteStart.addingTimeInterval(-600), health: 90, cycles: 0),
            notePoint(noteStart.addingTimeInterval(-540), health: nil, cycles: nil),
            notePoint(noteStart.addingTimeInterval(-300), health: 91, cycles: 1)
        ] + (0...60).map { notePoint($0, health: 92, cycles: 2) } + [
            notePoint(noteEnd.addingTimeInterval(120), health: nil, cycles: nil),
            notePoint(noteEnd.addingTimeInterval(180), health: nil, cycles: nil),
            notePoint(noteEnd.addingTimeInterval(240), health: 93, cycles: 3)
        ])
        let windowShiftNoteHistory = noteHistory("window-shift", (0...4).map { notePoint($0, health: nil, cycles: nil) }
                                                 + (10...24).map { notePoint($0, health: 90, cycles: 0) }
                                                 + (25...29).map { notePoint($0, health: nil, cycles: nil) }
                                                 + (30...60).map { notePoint($0, health: 91, cycles: 1) })
        for kind in ["healthGraph", "cyclesGraph"] {
            let field = kind == "healthGraph" ? "Health" : "Cycles"
            let expectedFirst: Double = kind == "healthGraph" ? 90 : 0
            let expectedSecond: Double = kind == "healthGraph" ? 91 : 1
            let gapGraph = TelemetryGraph(model: noteModel, history: gapOnlyNoteHistory, kind: kind, endTime: noteEnd)
            let gapNote = gapGraph.chartNote
            let gapSegments = TelemetryGraph.plotSegments(kind: kind, points: gapGraph.points) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            check(gapNote?.text == "Chart gaps: 1 gap with no recorded samples.",
                  "The gap-only \(kind) note names the one recording gap and no missing field")
            check(gapNote?.accessibilityText == "The chart has 1 gap with no recorded samples.",
                  "The gap-only \(kind) note has the accessible sentence")
            check(gapGraph.selectedWindow.gapStarts.count == 1 && gapGraph.points.count == 22 && gapSegments.count == 2,
                  "The gap-only \(kind) fixture has one raw recording gap and two measured runs")
            check(gapSegments[0].allSatisfy { $0.value == expectedFirst } && gapSegments[1].allSatisfy { $0.value == expectedSecond },
                  "The gap-only \(kind) chart keeps only measured values, including a real zero")
            check(gapGraph.headline.value == (kind == "healthGraph" ? 91 : 1) && !gapGraph.headline.lastKnown,
                  "The gap-only \(kind) headline stays the newest measured value")
            check(gapNote?.text.contains(field) == false,
                  "The gap-only \(kind) note does not blame a missing field")
            let missingGraph = TelemetryGraph(model: noteModel, history: missingOnlyNoteHistory, kind: kind, endTime: noteEnd)
            let missingNote = missingGraph.chartNote
            let missingSegments = TelemetryGraph.plotSegments(kind: kind, points: missingGraph.points) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            check(missingNote?.text == "Chart gaps: 1 stretch where snapshots didn't report \(field).",
                  "The missing-field-only \(kind) note names the one omitted-field stretch")
            check(missingNote?.accessibilityText == "The chart has 1 stretch where snapshots didn't report \(field).",
                  "The missing-field-only \(kind) note has the accessible sentence")
            check(missingGraph.selectedWindow.gapStarts.isEmpty && missingGraph.points.count == 61 && missingSegments.count == 2,
                  "The missing-field-only \(kind) fixture has no raw recording gap and two measured runs")
            check(missingSegments[0].allSatisfy { $0.value == expectedFirst } && missingSegments[1].allSatisfy { $0.value == expectedSecond },
                  "The missing-field-only \(kind) chart splits at absence and keeps measured values")
            check(missingNote?.text.contains("with no recorded samples") == false,
                  "The missing-field-only \(kind) note does not blame a recording gap")
            let mixedGraph = TelemetryGraph(model: noteModel, history: mixedNoteHistory, kind: kind, endTime: noteEnd)
            let mixedNote = mixedGraph.chartNote
            let mixedSegments = TelemetryGraph.plotSegments(kind: kind, points: mixedGraph.points) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            check(mixedNote?.text == "Chart gaps: 1 gap with no recorded samples; 1 stretch where snapshots didn't report \(field).",
                  "The mixed \(kind) note names both causes on one line")
            check(mixedNote?.accessibilityText == "The chart has 1 gap with no recorded samples and 1 stretch where snapshots didn't report \(field).",
                  "The mixed \(kind) note joins both causes in the accessible sentence")
            check(mixedGraph.selectedWindow.gapStarts.count == 1 && mixedGraph.points.count == 56 && mixedSegments.count == 3,
                  "The mixed \(kind) fixture keeps both causes and three measured runs")
            check(mixedSegments[0].allSatisfy { $0.value == expectedFirst } && mixedSegments[1].allSatisfy { $0.value == expectedSecond }
                  && mixedSegments[2].allSatisfy { $0.value == (kind == "healthGraph" ? 92 : 2) },
                  "The mixed \(kind) chart keeps every measured run and no interpolated value")
            let unknownGraph = TelemetryGraph(model: noteModel, history: allUnknownNoteHistory, kind: kind, endTime: noteEnd)
            let unknownHeadline = unknownGraph.headline
            let unknownSegments = TelemetryGraph.plotSegments(kind: kind, points: unknownGraph.points) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            check(unknownGraph.chartNote == nil && unknownGraph.selectedWindow.gapStarts.count == 1 && unknownGraph.points.count == 22,
                  "The all-unknown \(kind) window has a recording gap but shows no line-break note")
            check(unknownGraph.headlineEmptyText(unknownHeadline) == (kind == "healthGraph" ? "No measured health in this window" : "No measured cycles in this window")
                  && unknownSegments.isEmpty,
                  "The all-unknown \(kind) window keeps the exact no-data wording and plots no invented segment")
            let emptyGraph = TelemetryGraph(model: noteModel, history: emptyNoteHistory, kind: kind, endTime: noteEnd)
            let emptyHeadline = emptyGraph.headline
            check(emptyGraph.selectedWindow.points.isEmpty && emptyGraph.points.isEmpty && emptyGraph.chartNote == nil,
                  "A fully empty \(kind) history shows no chart note")
            check(emptyGraph.headlineEmptyText(emptyHeadline) == (kind == "healthGraph" ? "No measured health in this window" : "No measured cycles in this window"),
                  "A fully empty \(kind) history keeps the exact no-data wording")
        }
        let levelNoteGraph = TelemetryGraph(model: noteModel, history: gapOnlyNoteHistory, kind: "levelGraph", endTime: noteEnd)
        let powerNoteGraph = TelemetryGraph(model: noteModel, history: gapOnlyNoteHistory, kind: "powerGraph", endTime: noteEnd)
        check(levelNoteGraph.chartNote?.text == "Chart gaps: 1 gap with no recorded samples." && powerNoteGraph.chartNote == nil,
              "Level shows the recording-gap note; power charts never show a chart note")
        noteModel.state.preferences.graphMinutes = 1440
        for kind in ["healthGraph", "cyclesGraph"] {
            let denseGraph = TelemetryGraph(model: noteModel, history: denseNoGapNoteHistory, kind: kind, endTime: noteEnd)
            let denseSegments = TelemetryGraph.plotSegments(kind: kind, points: denseGraph.points) { kind == "healthGraph" ? $0.health : $0.cycles.map(Double.init) }
            check(denseGraph.selectedWindow.gapStarts.isEmpty && denseGraph.chartNote == nil,
                  "A dense 24 h \(kind) window with no gaps shows no chart note")
            check(denseGraph.points.count <= TelemetryGraph.chartPointBudget && denseSegments.count == 1 && denseSegments[0].count == denseGraph.points.count,
                  "The dense no-gap \(kind) chart stays one smooth segment within budget")
            check(denseSegments[0].allSatisfy { $0.value == (kind == "healthGraph" ? 90 : 0) },
                  "The dense no-gap \(kind) chart keeps every measured value, including a real zero cycle count")
            check(denseGraph.headline.value == (kind == "healthGraph" ? 90 : 0) && !denseGraph.headline.lastKnown,
                  "The dense no-gap \(kind) headline stays measured")
        }
        noteModel.state.preferences.graphMinutes = 60
        for kind in ["healthGraph", "cyclesGraph"] {
            let boundaryGraph = TelemetryGraph(model: noteModel, history: boundaryNoteHistory, kind: kind, endTime: noteEnd)
            check(TelemetryGraph.gapStartIndices(in: boundaryNoteHistory.points[...]).contains(2),
                  "The boundary \(kind) fixture has a raw gap before the selected window")
            check(boundaryGraph.selectedWindow.gapStarts.isEmpty && boundaryGraph.selectedWindow.points.count == 61 && boundaryGraph.chartNote == nil,
                  "The boundary \(kind) note ignores a gap and missing field outside the selected window")
            let field = kind == "healthGraph" ? "Health" : "Cycles"
            let wideGraph = TelemetryGraph(model: noteModel, history: windowShiftNoteHistory, kind: kind, endTime: noteEnd)
            check(wideGraph.chartNote?.text == "Chart gaps: 1 gap with no recorded samples; 2 stretches where snapshots didn't report \(field).",
                  "The 60-minute \(kind) note counts both causes inside the selected window")
            noteModel.state.preferences.graphMinutes = 15
            let narrowGraph = TelemetryGraph(model: noteModel, history: windowShiftNoteHistory, kind: kind, endTime: noteEnd)
            check(narrowGraph.selectedWindow.points.count == 16 && narrowGraph.chartNote == nil,
                  "The 15-minute \(kind) note follows the selected window and drops breaks outside it")
            noteModel.state.preferences.graphMinutes = 60
            let alternatingNoteGraph = TelemetryGraph(model: alternatingModel, history: alternatingHistory, kind: kind, endTime: alternatingNow)
            let alternatingNote = alternatingNoteGraph.chartNote
            check(alternatingNote?.text == "Chart gaps: 720 stretches where snapshots didn't report \(field).",
                  "The alternating 24 h \(kind) note aggregates 720 raw missing-field stretches into one line")
            check((alternatingNote?.text.contains("\n") ?? true) == false && (alternatingNote?.text.count ?? 999) < 120,
                  "The alternating 24 h \(kind) note stays one bounded line instead of one row per gap")
        }
        noteModel.state.preferences.graphMinutes = 60
        let noteRenderScenarios: [(String, TelemetryHistory)] = [
            ("gap-only", gapOnlyNoteHistory), ("missing-field-only", missingOnlyNoteHistory), ("mixed", mixedNoteHistory),
            ("all-unknown", allUnknownNoteHistory), ("empty", emptyNoteHistory)
        ]
        var noteRenders = 0
        for (name, history) in noteRenderScenarios {
            for kind in ["healthGraph", "cyclesGraph"] {
                let graph = TelemetryGraph(model: noteModel, history: history, kind: kind, endTime: noteEnd)
                for width in [408, 328] {
                    let layout = chartLayout(graph, width: CGFloat(width))
                    noteRenders += 1
                    check(layout.image != nil && layout.hosted != nil && layout.size.width <= CGFloat(width) && layout.size.height > 100,
                          "The real \(kind) card with the \(name) note state renders at \(width) pt")
                }
            }
        }
        check(noteRenders == 20, "Every chart-note state renders both metrics at both widths")
        let noteCalls = await noteReader.callCount()
        check(noteCalls == 0 && noteFake.calls.isEmpty,
              "Chart-note computation and rendering add no battery-provider, helper or CLI calls")
        check(!FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-note-gap-only.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-note-missing-only.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-note-mixed.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-note-all-unknown.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-note-empty.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-note-dense-no-gap.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-note-boundary.json").path)
              && !FileManager.default.fileExists(atPath: temp.appendingPathComponent("telemetry-note-window-shift.json").path),
              "The chart-note fixtures never write history to disk")
        let noteGapText = TelemetryGraph(model: noteModel, history: gapOnlyNoteHistory, kind: "healthGraph", endTime: noteEnd).chartNote?.text ?? "none"
        let noteMissingText = TelemetryGraph(model: noteModel, history: missingOnlyNoteHistory, kind: "healthGraph", endTime: noteEnd).chartNote?.text ?? "none"
        let noteMixedText = TelemetryGraph(model: noteModel, history: mixedNoteHistory, kind: "healthGraph", endTime: noteEnd).chartNote?.text ?? "none"
        let noteAlternatingText = TelemetryGraph(model: alternatingModel, history: alternatingHistory, kind: "healthGraph", endTime: alternatingNow).chartNote?.text ?? "none"
        print("Telemetry chart notes: gap=\"\(noteGapText)\" missing=\"\(noteMissingText)\" mixed=\"\(noteMixedText)\" alternating=\"\(noteAlternatingText)\" renders=\(noteRenders) providerCalls=\(noteCalls) helperCalls=\(noteFake.calls.count)")
    }
}
#endif
