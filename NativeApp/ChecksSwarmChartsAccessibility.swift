#if SELF_TEST
import Foundation
import Accessibility

// Relay9 charts: pure accessible-chart descriptor contracts. These checks inspect the plain
// builder output and one real AX conversion without creating a window or driving VoiceOver.
@MainActor func swarmChartAccessibilityDescriptorChecks() {
    let base = Date(timeIntervalSinceReferenceDate: 760_000_000)
    func sample(_ minute: Int, _ value: Double) -> ChartSample {
        ChartSample(time: base.addingTimeInterval(Double(minute) * 60), value: value)
    }
    let steady = [(0..<12).map { sample($0, 50 + Double($0) * 0.5) }]
    let gapHeavy = [[sample(0, 50), sample(1, 51)], [sample(9, 54), sample(10, 55)], [sample(20, 53), sample(21, 52)]]
    let single = [[sample(4, 42)]]
    let empty: [[ChartSample]] = []
    let allEqual = [(0..<8).map { sample($0, 64) }]
    var spikeValues = (0..<730).map { _ in 50.0 }
    spikeValues[317] = 98
    spikeValues[533] = 2
    let spike = [spikeValues.enumerated().map { sample($0.offset, $0.element) }]

    CopyText.setPreference("english")
    let steadyData = ChartAccessibilityDescriptorBuilder.telemetryData(kind: "levelGraph", title: "Battery Level", segments: steady,
                                                                       domain: nil, yDomain: 0...100, temperatureFahrenheit: false)
    expect(steadyData.series.count == 1 && steadyData.series[0].points.count == 12,
           "a11y descriptor steady series keeps its measured points")
    expect(steadyData.xAxisTitle == "Time" && steadyData.yAxisTitle == "Battery Level (%)",
           "a11y descriptor level axis titles include the unit")
    expect(steadyData.summary.contains("Values range from 50\u{00A0}% to 56\u{00A0}%") && steadyData.summary.contains("Trend: rising"),
           "a11y descriptor summary names exact minimum, maximum and trend")
    expect(steadyData.summary.contains("Latest: 56\u{00A0}% at "), "a11y descriptor summary names the exact latest value and time")

    let gapData = ChartAccessibilityDescriptorBuilder.telemetryData(kind: "powerGraph", title: "Power Consumption", segments: gapHeavy,
                                                                    domain: nil, yDomain: 0...60, temperatureFahrenheit: false)
    expect(gapData.series.count == 3 && gapData.series.allSatisfy { $0.points.allSatisfy { $0.value != 0 || $0.time == base } },
           "a11y descriptor represents holes as separate series, never inserted zeros")
    expect(gapData.series.map(\.points.count) == [2, 2, 2], "a11y descriptor gap segments keep exact measured endpoints")
    expect(gapData.yAxisTitle == "Power Consumption (W)", "a11y descriptor power axis includes watts")

    let singleData = ChartAccessibilityDescriptorBuilder.telemetryData(kind: "healthGraph", title: "Maximum Capacity", segments: single,
                                                                       domain: nil, yDomain: nil, temperatureFahrenheit: false)
    expect(!singleData.isEmpty && singleData.series.count == 1 && singleData.series[0].isContinuous == false,
           "a11y descriptor single-point chart is an explicit point series")
    expect(singleData.summary.contains("1 measured sample") && singleData.summary.contains("Latest: 42\u{00A0}% at"),
           "a11y descriptor single-point summary says what was measured")

    let emptyData = ChartAccessibilityDescriptorBuilder.telemetryData(kind: "cyclesGraph", title: "Battery Cycles", segments: empty,
                                                                      domain: nil, yDomain: nil, temperatureFahrenheit: false)
    expect(emptyData.isEmpty && emptyData.series.isEmpty && emptyData.summary.contains("no measured samples"),
           "a11y descriptor empty chart does not crash and says there are no measured samples")

    let equalData = ChartAccessibilityDescriptorBuilder.telemetryData(kind: "levelGraph", title: "Battery Level", segments: allEqual,
                                                                      domain: nil, yDomain: nil, temperatureFahrenheit: false)
    expect(equalData.summary.contains("Trend: roughly steady") && equalData.yRange.lowerBound < equalData.yRange.upperBound,
           "a11y descriptor all-equal chart reports steady and keeps a finite axis")

    let spikeData = ChartAccessibilityDescriptorBuilder.telemetryData(kind: "levelGraph", title: "Battery Level", segments: spike,
                                                                      domain: nil, yDomain: 0...100, temperatureFahrenheit: false)
    let spikeTimes = Set(spikeData.series.flatMap(\.points).map(\.time))
    expect(spikeData.series.flatMap(\.points).count <= ChartAccessibilityDescriptorBuilder.pointBudget + 2,
           "a11y descriptor long series is bounded after thinning")
    expect(spikeTimes.contains(sample(317, 98).time) && spikeTimes.contains(sample(533, 2).time) &&
           spikeTimes.contains(sample(0, 50).time) && spikeTimes.contains(sample(729, 50).time),
           "a11y descriptor thinning preserves exact endpoints and spike extremes")

    let celsius = ChartAccessibilityDescriptorBuilder.telemetryData(kind: "temperatureGraph", title: "Battery Temperature", segments: steady,
                                                                    domain: nil, yDomain: nil, temperatureFahrenheit: false)
    let fahrenheit = ChartAccessibilityDescriptorBuilder.telemetryData(kind: "temperatureGraph", title: "Battery Temperature", segments: steady,
                                                                       domain: nil, yDomain: nil, temperatureFahrenheit: true)
    expect(celsius.yAxisTitle == "Battery Temperature (°C)" && fahrenheit.yAxisTitle == "Battery Temperature (°F)" &&
           celsius.summary.contains("°C") && fahrenheit.summary.contains("°F"),
           "a11y descriptor temperature axis and summary follow the unit preference")
    expect(ChartAccessibilityDescriptorBuilder.telemetryData(kind: "cyclesGraph", title: "Battery Cycles", segments: steady,
                                                             domain: nil, yDomain: nil, temperatureFahrenheit: false).summary.contains("Cycles"),
           "a11y descriptor cycle values carry their unit word")

    // EN/PT parity: the same measurement shape produces structurally identical output, while every
    // user-facing axis and summary string is regenerated in the active copy language.
    CopyText.setPreference("english")
    let english = ChartAccessibilityDescriptorBuilder.telemetryData(kind: "levelGraph", title: CopyText.tr("Battery Level"), segments: gapHeavy,
                                                                    domain: nil, yDomain: 0...100, temperatureFahrenheit: false)
    CopyText.setPreference("portuguese")
    let portuguese = ChartAccessibilityDescriptorBuilder.telemetryData(kind: "levelGraph", title: CopyText.tr("Battery Level"), segments: gapHeavy,
                                                                       domain: nil, yDomain: 0...100, temperatureFahrenheit: false)
    expect(english.series.map(\.points) == portuguese.series.map(\.points) && english.xRange == portuguese.xRange && english.yRange == portuguese.yRange,
           "a11y descriptor language switch leaves measurement structure unchanged")
    expect(english.xAxisTitle == "Time" && portuguese.xAxisTitle == "Tempo" && english.summary.contains("Latest:") && portuguese.summary.contains("Mais recente:"),
           "a11y descriptor axis and latest summary are localized in English and Portuguese")
    CopyText.setPreference("system")

    // The conversion layer produces real AX objects with numeric time positions, exact series
    // segmentation and unit-aware axis closures. No window or VoiceOver session is created.
    CopyText.setPreference("english")
    let converted = TelemetryChartAccessibilityDescriptor(data: gapData, valueText: { DisplayFormat.watts($0) }).makeChartDescriptor()
    expect(converted.title == gapData.title && converted.summary == gapData.summary,
           "AX descriptor conversion keeps the localized title and summary")
    expect(converted.xAxis.title == "Time" && converted.yAxis?.title == "Power Consumption (W)",
           "AX descriptor conversion keeps axis titles and units")
    expect(converted.series.count == 3 && converted.series.allSatisfy { $0.dataPoints.count == 2 },
           "AX descriptor conversion keeps separate gap series")
    CopyText.setPreference("system")
}
/// Machine-readable evidence dump for the lane handoff; compiled only in the debug harness and
/// invoked only when CHART_DESCRIPTOR_DUMP=1. It performs no checks and creates no windows.
@MainActor func swarmChartAccessibilityDescriptorDump() {
    let base = Date(timeIntervalSinceReferenceDate: 760_000_000)
    func sample(_ minute: Int, _ value: Double) -> ChartSample { ChartSample(time: base.addingTimeInterval(Double(minute) * 60), value: value) }
    var spikeValues = (0..<730).map { _ in 50.0 }; spikeValues[317] = 98; spikeValues[533] = 2
    let fixtures: [(String, [[ChartSample]])] = [
        ("steady", [(0..<12).map { sample($0, 50 + Double($0) * 0.5) }]),
        ("gap-heavy", [[sample(0, 50), sample(1, 51)], [sample(9, 54), sample(10, 55)], [sample(20, 53), sample(21, 52)]]),
        ("single-point", [[sample(4, 42)]]),
        ("empty", []),
        ("all-equal", [(0..<8).map { sample($0, 64) }]),
        ("extreme-spike", [spikeValues.enumerated().map { sample($0.offset, $0.element) }]),
    ]
    CopyText.setPreference("english")
    for (name, segments) in fixtures {
        let data = ChartAccessibilityDescriptorBuilder.telemetryData(kind: "levelGraph", title: "Battery Level", segments: segments,
                                                                     domain: nil, yDomain: 0...100, temperatureFahrenheit: false)
        let counts = data.series.map(\.points.count)
        print("DESCRIPTOR \(name): title=\(data.title); x=\(data.xAxisTitle); y=\(data.yAxisTitle); series=\(counts); empty=\(data.isEmpty); summary=\(data.summary)")
    }
    CopyText.setPreference("system")
}

#endif
