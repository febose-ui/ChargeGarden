import Foundation

// Headless microbenchmark for the pure hot paths. Run through scripts/bench-headless.sh.
// It links the app sources like the check harness does, but only measures: no checks.

struct BenchRNG: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func int(_ range: Range<Int>) -> Int { range.lowerBound + Int(next() % UInt64(range.count)) }
    mutating func double() -> Double { Double(next() >> 11) / Double(1 << 53) }
}

@inline(never)
func benchConsume<T>(_ value: T) {}

var benchMeasurements: [(name: String, milliseconds: Double)] = []

func benchThreadNanoseconds() -> UInt64 {
    var value = timespec()
    clock_gettime(CLOCK_THREAD_CPUTIME_ID, &value)
    return UInt64(value.tv_sec) * 1_000_000_000 + UInt64(value.tv_nsec)
}

func benchUptimeNanoseconds() -> UInt64 {
    var value = timespec()
    clock_gettime(CLOCK_MONOTONIC_RAW, &value)
    return UInt64(value.tv_sec) * 1_000_000_000 + UInt64(value.tv_nsec)
}

@discardableResult
func measure(_ name: String, iterations: Int, _ body: () -> Void) -> Double {
    body() // warm up
    let start = benchThreadNanoseconds()
    for _ in 0..<iterations { body() }
    let elapsed = Double(benchThreadNanoseconds() - start)
    let milliseconds = elapsed / Double(iterations) / 1_000_000
    print(String(format: "%-62@ %12.7f ms", name as NSString, milliseconds))
    fflush(stdout)
    benchMeasurements.append((name, milliseconds))
    return milliseconds
}

@discardableResult
func measureAsync(_ name: String, iterations: Int, _ body: () async -> Void) async -> Double {
    await body() // warm up
    // Async continuations may resume on a different cooperative thread. Subtracting two
    // thread-specific CPU clocks can therefore underflow and trap; use monotonic uptime here.
    let start = benchUptimeNanoseconds()
    for _ in 0..<iterations { await body() }
    let elapsed = Double(benchUptimeNanoseconds() - start)
    let milliseconds = elapsed / Double(iterations) / 1_000_000
    print(String(format: "%-62@ %12.7f ms", name as NSString, milliseconds))
    fflush(stdout)
    benchMeasurements.append((name, milliseconds))
    return milliseconds
}

/// Counts real read-only battery provider calls made by the readout benchmark. The provider itself
/// stays the production IOKit/IOPS path; the counter only makes duplicate reads visible.
final class BenchBatteryReadCounter: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var count = 0
    func read() -> BatterySnapshot {
        lock.lock(); count += 1; lock.unlock()
        return BatterySnapshot.read()
    }
}

@main struct Bench {
    @MainActor static func main() async {
        var rng = BenchRNG(state: 0xBEEF)
        let base = Date(timeIntervalSinceReferenceDate: 700_000_000)
        func point(_ time: Date, health: Double?, cycles: Int?, percent: Double) -> TelemetryPoint {
            TelemetryPoint(time: time, percent: percent, temperature: 20 + rng.double() * 20,
                           batteryWatts: -20 + rng.double() * 60, systemWatts: nil,
                           health: health, cycles: cycles, plugged: rng.int(0..<2) == 0)
        }

        // Production-like day: one point a minute, health reported 90% of the time, occasional gaps.
        var realistic: [TelemetryPoint] = []
        var time = base
        for _ in 0..<1440 {
            time = time.addingTimeInterval(rng.int(1..<8) == 0 ? 600 : 60)
            realistic.append(point(time, health: rng.int(0..<10) == 0 ? nil : 90, cycles: rng.int(0..<10) == 0 ? nil : 669, percent: rng.double() * 100))
        }

        // Worst case: dense history alternating measured/absent, which forces the bounded sampler.
        var alternating: [TelemetryPoint] = []
        time = base
        for index in 0..<8640 {
            time = time.addingTimeInterval(10)
            alternating.append(point(time, health: index % 2 == 0 ? 90 : nil, cycles: index % 2 == 0 ? 669 : nil, percent: rng.double() * 100))
        }

        // Gap-heavy history: a recording gap every ~120 samples.
        var gappy: [TelemetryPoint] = []
        time = base
        for index in 0..<8640 {
            time = time.addingTimeInterval(index % 120 == 0 ? 900 : 10)
            gappy.append(point(time, health: rng.int(0..<6) == 0 ? nil : 90, cycles: rng.int(0..<6) == 0 ? nil : 669, percent: rng.double() * 100))
        }

        // Copy lookup cost (relay5 R5-9): every visible string goes through CopyText, thousands
        // per dashboard update, so the per-call price of resolving the language matters.
        for language in ["system", "portuguese"] {
            CopyText.setPreference(language)
            measure("CopyText.tr, \(language)", iterations: 100_000) { _ = CopyText.tr("Battery Level") }
            measure("CopyText.format one value, \(language)", iterations: 50_000) { _ = CopyText.format("Limit {limit}", values: ["limit": "80%"]) }
            measure("DisplayFormat.percent, \(language)", iterations: 50_000) { _ = DisplayFormat.percent(80) }
            measure("NavSection.section(for:), \(language)", iterations: 20_000) { _ = NavSection.section(for: "menubar") }
            measure("WidgetDefinition lookup (TelemetryGraph.definition), \(language)", iterations: 5_000) { _ = WidgetDefinition.all.first { $0.id == "healthGraph" } }
        }
        CopyText.setPreference("system")
        let realisticWindow = realistic[...]
        let alternatingWindow = alternating[...]
        let gappyWindow = gappy[...]
        let health: (TelemetryPoint) -> Double? = { $0.health }

        measure("gapStartIndices, 1440 realistic", iterations: 200) {
            _ = TelemetryGraph.gapStartIndices(in: realisticWindow)
        }
        measure("gapStartIndices, 8640 gap-heavy", iterations: 50) {
            _ = TelemetryGraph.gapStartIndices(in: gappyWindow)
        }
        measure("boundedBreakPoints, 1440 realistic", iterations: 200) {
            _ = TelemetryGraph.boundedBreakPoints(window: realisticWindow, value: health)
        }
        measure("boundedBreakPoints, 8640 alternating", iterations: 20) {
            _ = TelemetryGraph.boundedBreakPoints(window: alternatingWindow, value: health)
        }
        let gapOffsets = TelemetryGraph.gapStartIndices(in: gappyWindow).map { $0 - gappyWindow.startIndex }
        measure("boundedBreakPoints, 8640 gap-heavy + offsets", iterations: 20) {
            _ = TelemetryGraph.boundedBreakPoints(window: gappyWindow, value: health, gapOffsets: gapOffsets)
        }

        let sampled = TelemetryGraph.boundedBreakPoints(window: alternatingWindow, value: health)
        measure("plotSegments, 240 sampled", iterations: 500) {
            _ = TelemetryGraph.plotSegments(kind: "healthGraph", points: sampled, value: health)
        }
        measure("headlineState, 240 sampled", iterations: 2000) {
            _ = TelemetryGraph.headlineState(kind: "healthGraph", points: sampled, value: health)
        }
        let gapStarts = TelemetryGraph.gapStartIndices(in: gappyWindow)
        measure("chartNote, 8640 gap-heavy window", iterations: 100) {
            _ = TelemetryGraph.chartNote(kind: "healthGraph", window: TelemetryGraphWindow(points: gappyWindow, gapStarts: gapStarts), value: health)
        }

        // History persistence: a full raw day.
        var rawDay: [TelemetryPoint] = []
        time = base
        for _ in 0..<8640 {
            time = time.addingTimeInterval(10)
            rawDay.append(point(time, health: 90, cycles: 669, percent: rng.double() * 100))
        }
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        let dayData = try! encoder.encode(rawDay)
        print("one raw day encodes to \(dayData.count / 1024) KiB")
        // Worst realistic writer cadence: one sample every second for a day. Production compaction
        // keeps the last hour dense and the previous 23 hours at one minute, so both memory and the
        // persisted JSON stay bounded even if the poll interval is misconfigured down to 1 s.
        var denseSecondDay: [TelemetryPoint] = []
        time = base
        for index in 0..<86_400 {
            time = time.addingTimeInterval(1)
            denseSecondDay.append(point(time, health: index % 60 == 0 ? 90 : nil, cycles: index % 60 == 0 ? 669 : nil, percent: rng.double() * 100))
        }
        let denseData = try! encoder.encode(denseSecondDay)
        let compactedSecondHistory = TelemetryHistory(file: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("bench-one-second-telemetry.json"))
        compactedSecondHistory.points = denseSecondDay
        compactedSecondHistory.compact(before: base.addingTimeInterval(86_400 - 3600), spacing: 60)
        let compactedSecondData = try! encoder.encode(compactedSecondHistory.points)
        print("one-second day: raw \(denseSecondDay.count) points/\(denseData.count / 1024) KiB JSON; compacted \(compactedSecondHistory.points.count) points/\(compactedSecondData.count / 1024) KiB JSON; array stride \(MemoryLayout<TelemetryPoint>.stride * compactedSecondHistory.points.count / 1024) KiB")
        if compactedSecondHistory.points.count > 5_100 || compactedSecondData.count > 800 * 1024 || MemoryLayout<TelemetryPoint>.stride * compactedSecondHistory.points.count > 500 * 1024 {
            print("BENCH FAIL: one-second telemetry compaction exceeds the memory/disk bound")
            exit(1)
        }
        measure("TelemetryHistory.compact, 86400 one-second day", iterations: 10) {
            compactedSecondHistory.points = denseSecondDay
            compactedSecondHistory.compact(before: base.addingTimeInterval(86_400 - 3600), spacing: 60)
        }
        measure("JSON decode, 8640 points", iterations: 10) {
            _ = try! decoder.decode([TelemetryPoint].self, from: dayData)
        }
        measure("JSON encode, 8640 points", iterations: 10) {
            _ = try! encoder.encode(rawDay)
        }

        // Insights math over the same day.
        let summaryHistory = TelemetryHistory(file: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("bench-summary.json"))
        summaryHistory.points = rawDay
        let summaryNow = base.addingTimeInterval(86_400)
        measure("Charging summary, 8640 uncached", iterations: 50) {
            benchConsume(InsightsMath.exposure(rawDay, limit: 80, now: summaryNow))
            benchConsume(InsightsMath.sessions(rawDay, limit: 6, now: summaryNow))
        }
        measure("Charging summary, 8640 cache hit", iterations: 100_000) {
            benchConsume(summaryHistory.chargingSummary(limit: 80, now: summaryNow))
        }
        measure("InsightsMath.sessions, 8640", iterations: 50) {
            _ = InsightsMath.sessions(rawDay)
        }
        measure("InsightsMath.exposure, 8640", iterations: 50) {
            _ = InsightsMath.exposure(rawDay, limit: 80, now: base.addingTimeInterval(86_400))
        }
        measure("InsightsMath.measuredChargeRate, 8640", iterations: 50) {
            _ = InsightsMath.measuredChargeRate(rawDay, capacity: 3700, voltage: 12, window: 3 * 3600, now: base.addingTimeInterval(86_400))
        }

        // The full chart render path: selected window + thinning, including the honest-gap set.
        let history = TelemetryHistory(file: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("bench-telemetry.json"))
        let stateURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("bench-state.json")
        let statsURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("bench-daily.json")
        let model = BatteryModel(store: StateStore(url: stateURL), startPolling: false, dailyStats: DailyStatsStore(url: statsURL))
        model.state.preferences.graphMinutes = 1440
        let graph = TelemetryGraph(model: model, history: history, kind: "healthGraph", endTime: base.addingTimeInterval(86_400))
        let menuValues: [(key: String, value: String)] = [("percentage", "72%"), ("power", "+12.5\u{00A0}W"), ("temperature", "29.7\u{00A0}°C")]
        measure("MenuBarLayout textKey, three live values", iterations: 200_000) {
            _ = MenuBarLayout.textKey(colorKey: "dark|plain", menuSpacing: 5, hiddenIcons: ["power"], values: menuValues)
        }
        measure("MenuBarLayout attributedTitle, three live values", iterations: 50_000) {
            _ = MenuBarLayout.attributedTitle(values: menuValues, menuSpacing: 5, hiddenIcons: ["power"], color: .labelColor, tintKey: "bench")
        }
        var menuReading = BatterySnapshot()
        menuReading.available = true; menuReading.percent = 72; menuReading.plugged = true; menuReading.sourceKnown = true
        menuReading.charging = false; menuReading.chargingKnown = true; menuReading.watts = 12.5; menuReading.temperature = 29.7
        menuReading.design = 5_103; menuReading.rawMaximumCapacity = 4_797; menuReading.cycles = 1_204; menuReading.cycleCountAvailable = true
        model.battery = menuReading
        measure("MenuBarReadoutText, one refresh (title + tooltip)", iterations: 20_000) {
            _ = MenuBarReadoutText(model: model, battery: menuReading, now: base)
        }
        measure("StatusIcon cached image", iterations: 50_000) {
            _ = StatusIcon.image(base: "leaf.fill", badge: nil, description: "Charging")
        }
        measure("MenuMetric.catalog lookup", iterations: 20_000) {
            _ = MenuMetric.catalog.first { $0.id == "health" }
        }

        history.points = alternating
        measure("points(in:), 8640 alternating (window)", iterations: 20) {
            _ = graph.points(in: TelemetryGraphWindow(points: alternatingWindow, gapStarts: []))
        }
        history.points = gappy
        measure("points(in:), 8640 gap-heavy (window)", iterations: 20) {
            _ = graph.points(in: TelemetryGraphWindow(points: gappyWindow, gapStarts: gapStarts))
        }
        history.points = rawDay

        // History compaction (once a minute in the app).
        measure("TelemetryHistory.compact, 8640", iterations: 20) {
            history.points = rawDay
            history.compact(before: base.addingTimeInterval(86_400 - 3600), spacing: 60)
        }
        measure("TelemetryHistory.firstIndex(atOrAfter)", iterations: 100_000) {
            _ = history.firstIndex(atOrAfter: base.addingTimeInterval(43_200))
        }

        // Same-binary comparator for the old all-history scan and the binary-searched window. The
        // 4,981-point shape is the production worst case after one-second compaction; 8,640 is a
        // hostile long-history array. Legacy work is fully consumed so it cannot be optimized away.
        func legacyRateScan(_ points: [TelemetryPoint], windowMinutes: Int, now: Date) -> Int {
            let start = now.addingTimeInterval(-Double(windowMinutes) * 60)
            let samples = points.filter { $0.time >= start && $0.time <= now }
            let consumption = samples.compactMap(\.consumptionWatts)
            let charge = samples.compactMap { point -> Double? in
                guard let watts = point.measuredBatteryWatts, watts.isFinite, watts > MeasuredConsumption.minimumWatts else { return nil }
                return watts
            }
            let powerBearingSamples = samples.filter { point in
                point.consumptionWatts != nil || (point.measuredBatteryWatts ?? 0) > MeasuredConsumption.minimumWatts
            }.count
            return consumption.count + charge.count + powerBearingSamples
        }
        let estimateNow = base.addingTimeInterval(86_400)
        measure("legacy estimate rates scan, 4981 realistic worst", iterations: 200) {
            benchConsume(legacyRateScan(compactedSecondHistory.points, windowMinutes: 15, now: estimateNow))
        }
        measure("BatteryTimeCalculation.rates, 4981 realistic worst", iterations: 200) {
            benchConsume(BatteryTimeCalculation.rates(points: compactedSecondHistory.points, windowMinutes: 15, now: estimateNow))
        }
        measure("legacy estimate rates scan, 8640 hostile history", iterations: 200) {
            benchConsume(legacyRateScan(rawDay, windowMinutes: 15, now: estimateNow))
        }
        measure("BatteryTimeCalculation.rates, 8640 hostile history", iterations: 200) {
            benchConsume(BatteryTimeCalculation.rates(points: rawDay, windowMinutes: 15, now: estimateNow))
        }
        history.points = compactedSecondHistory.points
        _ = history.timeEstimateRates(windowMinutes: 15, now: estimateNow)
        measure("TelemetryHistory.timeEstimateRates, cache hit", iterations: 100_000) {
            benchConsume(history.timeEstimateRates(windowMinutes: 15, now: estimateNow))
        }

        // Visible-only auxiliary samplers: their per-entry cost is small but not free, so the
        // model throttles their entry rate instead of calling them on every UI timer tick.
        let socBenchSampler = SoCPowerSampler()
        measure("SoCPowerSampler sample entry", iterations: 100) {
            _ = socBenchSampler.sample()
        }
        measure("AlDente process-table scan", iterations: 100) {
            _ = BatteryModel.aldenteRunning()
        }

        // Automatic triggers can arrive from the model timer, the menu-metric timer, a visibility
        // transition and an IOKit notification within the same second. This uses the production
        // read-only provider and counts how often it is really entered across a burst.
        let readCounter = BenchBatteryReadCounter()
        let readoutBenchModel = BatteryModel(store: StateStore(url: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("bench-readout-state.json")),
                                             startPolling: false, batteryReader: { readCounter.read() })
        await measureAsync("Battery readout burst, 40 automatic triggers", iterations: 40) {
            _ = await readoutBenchModel.refreshBatteryReadout(background: true)
        }
        print("battery provider entries during burst: \(readCounter.count)")
        if readCounter.count != 1 {
            print("BENCH FAIL: automatic readout burst entered provider \(readCounter.count) times, expected 1 coalesced read")
            exit(1)
        }

        // A week of one-minute samples (10,080 rows) is the stress profile requested for every
        // chart kind. Production retains 24 h, but corrupt or imported history must still plot
        // bounded output rather than handing five-digit point counts to SwiftUI Charts.
        var week: [TelemetryPoint] = []
        time = base
        for index in 0..<10_080 {
            time = time.addingTimeInterval(60)
            week.append(point(time, health: index % 11 == 0 ? nil : 90, cycles: index % 13 == 0 ? nil : 669, percent: rng.double() * 100))
        }
        let weekHistory = TelemetryHistory(file: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("bench-week-telemetry.json"))
        weekHistory.points = week
        model.state.preferences.graphMinutes = 10_080
        let weekEnd = time
        for kind in ["levelGraph", "powerGraph", "temperatureGraph", "healthGraph", "cyclesGraph"] {
            let weekGraph = TelemetryGraph(model: model, history: weekHistory, kind: kind, endTime: weekEnd)
            let weekWindow = weekGraph.selectedWindow
            let plottedCount = weekGraph.points(in: weekWindow).count
            print("\(kind) week plotted points: \(plottedCount)")
            if plottedCount > TelemetryGraph.chartPointBudget + 1 {
                print("BENCH FAIL: \(kind) plotted \(plottedCount) points, above bounded budget \(TelemetryGraph.chartPointBudget + 1)")
                exit(1)
            }
            measure("points(in:), week one-minute \(kind)", iterations: 20) {
                _ = weekGraph.points(in: weekWindow)
            }
        }
        model.state.preferences.graphMinutes = 1440

        // Two years of hourly long-term history (17,568 rows). Production normally keeps a much
        // shorter telemetry window, but derivation must remain linear and bounded even when a
        // corrupt/imported/multi-year fixture is handed to a chart. Hourly rows are the honest
        // long-term shape: enough resolution to contain peaks without pretending minute data is retained.
        var twoYears: [TelemetryPoint] = []
        time = base
        for index in 0..<(2 * 366 * 24) {
            time = time.addingTimeInterval(3600)
            let seasonal = sin(Double(index) / 600) * 18
            let spike = index == 8_881 ? 45.0 : 0
            twoYears.append(point(time, health: index % 9 == 0 ? nil : 90 - Double(index) / 20_000,
                                  cycles: index % 11 == 0 ? nil : 669 + index / 700,
                                  percent: 55 + seasonal + spike + rng.double() * 4))
        }
        let twoYearHistory = TelemetryHistory(file: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("bench-two-year-telemetry.json"))
        twoYearHistory.points = twoYears
        model.state.preferences.graphMinutes = 2 * 366 * 24 * 60
        let twoYearEnd = time
        for kind in ["levelGraph", "powerGraph", "healthGraph"] {
            let yearGraph = TelemetryGraph(model: model, history: twoYearHistory, kind: kind, endTime: twoYearEnd)
            let yearWindow = yearGraph.selectedWindow
            let plottedCount = yearGraph.points(in: yearWindow).count
            print("\(kind) two-year plotted points: \(plottedCount)")
            if plottedCount > TelemetryGraph.chartPointBudget + 1 {
                print("BENCH FAIL: two-year \(kind) plotted \(plottedCount) points, above bounded budget \(TelemetryGraph.chartPointBudget + 1)")
                exit(1)
            }
            measure("points(in:), two-year hourly \(kind)", iterations: 20) {
                _ = yearGraph.points(in: yearWindow)
            }
        }
        model.state.preferences.graphMinutes = 1440

        // Full chart derivation (window scan + thinning + note) as performed per body evaluation,
        // versus a cache hit once the series is memoized.
        TelemetryGraph.clearDerivedCache()
        let domain = graph.selectedDomain
        let key = TelemetryGraph.DerivedKey(historyID: ObjectIdentifier(history), revision: history.contentRevision,
                                            kind: graph.kind, lower: domain.lowerBound.timeIntervalSinceReferenceDate,
                                            upper: domain.upperBound.timeIntervalSinceReferenceDate,
                                            copyLanguage: model.state.preferences.copyLanguage,
                                            temperatureFahrenheit: model.state.preferences.temperatureFahrenheit)
        let dummy = TelemetryGraph.DerivedSeries(window: TelemetryGraphWindow(points: [], gapStarts: []), points: [], note: nil)
        measure("TelemetryGraph derived series, 8640 uncached", iterations: 20) {
            TelemetryGraph.clearDerivedCache()
            _ = TelemetryGraph.cachedDerived(key: key) {
                let w = graph.selectedWindow
                return TelemetryGraph.DerivedSeries(window: w, points: graph.points(in: w), note: TelemetryGraph.chartNote(kind: graph.kind, window: w, value: graph.value))
            }
        }
        measure("TelemetryGraph derived series, 8640 cache hit", iterations: 20_000) {
            _ = TelemetryGraph.cachedDerived(key: key) { dummy }
        }

        let descriptorBase = Date(timeIntervalSinceReferenceDate: 700_000_000)
        let descriptorSamples = (0..<730).map { index in
            ChartSample(time: descriptorBase.addingTimeInterval(Double(index) * 86_400), value: 4_650 - Double(index) / 5 + sin(Double(index) / 23) * 8)
        }
        measure("chart accessibility descriptor data, 730 daily", iterations: 200) {
            benchConsume(ChartAccessibilityDescriptorBuilder.data(title: "Maximum capacity", unit: "mAh", segments: [descriptorSamples],
                                                                  domain: nil, yDomain: nil, valueText: { DisplayFormat.milliampHours(Int($0.rounded())) }))
        }
        measure("chart accessibility AX conversion, 240 thinned", iterations: 100) {
            let data = ChartAccessibilityDescriptorBuilder.data(title: "Maximum capacity", unit: "mAh", segments: [descriptorSamples],
                                                                domain: nil, yDomain: nil, valueText: { DisplayFormat.milliampHours(Int($0.rounded())) })
            benchConsume(TelemetryChartAccessibilityDescriptor(data: data, valueText: { DisplayFormat.milliampHours(Int($0.rounded())) }).makeChartDescriptor())
        }

        // Visible-idle helper IPC: how often each endpoint is hit across six background refresh
        // ticks while the UI is on screen. The stub answers with minimal valid payloads so the
        // refresh completes its full helper path.
        let countingBackend = BenchCountingBackend()
        let ipcModel = BatteryModel(backend: countingBackend,
                                    store: StateStore(url: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("bench-ipc-state.json")),
                                    startPolling: false,
                                    batteryReader: {
            var reading = BatterySnapshot()
            reading.available = true; reading.percent = 72; reading.plugged = true
            return reading
        })
        ipcModel.readoutVisibleForChecks = true
        for _ in 0..<6 {
            await ipcModel.refresh(background: true)
        }
        let telemetryHits = countingBackend.hits["/telemetry?power=0"] ?? 0
        let configHits = countingBackend.hits["/config"] ?? 0
        print("visible idle ticks: 6; /telemetry?power=0 hits: \(telemetryHits); /config hits: \(configHits)")
        if configHits > 1 {
            print("BENCH FAIL: visible idle config polling is not coalesced (\(configHits) hits across 6 ticks)")
            exit(1)
        }
        let benchBudgets: [String: Double] = [
            "Charging summary, 8640 uncached": 2.0,
            "Charging summary, 8640 cache hit": 0.005,
            "CopyText.tr, system": 0.0051,
            "CopyText.format one value, system": 0.0060,
            "DisplayFormat.percent, system": 0.0059,
            "NavSection.section(for:), system": 0.0052,
            "WidgetDefinition lookup (TelemetryGraph.definition), system": 0.0052,
            "CopyText.tr, portuguese": 0.0051,
            "CopyText.format one value, portuguese": 0.0061,
            "DisplayFormat.percent, portuguese": 0.0059,
            "NavSection.section(for:), portuguese": 0.0052,
            "WidgetDefinition lookup (TelemetryGraph.definition), portuguese": 0.0052,
            "gapStartIndices, 1440 realistic": 0.0456,
            "gapStartIndices, 8640 gap-heavy": 0.2556,
            "boundedBreakPoints, 1440 realistic": 0.0566,
            "boundedBreakPoints, 8640 alternating": 0.2690,
            "boundedBreakPoints, 8640 gap-heavy + offsets": 0.7244,
            "plotSegments, 240 sampled": 0.0346,
            "headlineState, 240 sampled": 0.0051,
            "chartNote, 8640 gap-heavy window": 0.3568,
            "TelemetryHistory.compact, 86400 one-second day": 8.9312,
            "JSON decode, 8640 points": 78.8448,
            "JSON encode, 8640 points": 73.3796,
            "InsightsMath.sessions, 8640": 2.0078,
            "InsightsMath.exposure, 8640": 2.4652,
            "InsightsMath.measuredChargeRate, 8640": 0.7676,
            "MenuBarLayout textKey, three live values": 0.0059,
            "MenuBarLayout attributedTitle, three live values": 0.0458,
            "MenuBarReadoutText, one refresh (title + tooltip)": 0.1292,
            "StatusIcon cached image": 0.0051,
            "MenuMetric.catalog lookup": 0.0060,
            "points(in:), 8640 alternating (window)": 1.3430,
            "points(in:), 8640 gap-heavy (window)": 1.9886,
            "TelemetryHistory.compact, 8640": 0.9688,
            "TelemetryHistory.firstIndex(atOrAfter)": 0.0051,
            "legacy estimate rates scan, 4981 realistic worst": 0.2730,
            "BatteryTimeCalculation.rates, 4981 realistic worst": 0.2028,
            "legacy estimate rates scan, 8640 hostile history": 0.2190,
            "BatteryTimeCalculation.rates, 8640 hostile history": 0.0204,
            "TelemetryHistory.timeEstimateRates, cache hit": 0.0050,
            "SoCPowerSampler sample entry": 3.4822,
            "AlDente process-table scan": 3.0454,
            "Battery readout burst, 40 automatic triggers": 0.1275,
            "points(in:), week one-minute levelGraph": 0.8104,
            "points(in:), week one-minute powerGraph": 0.8518,
            "points(in:), week one-minute temperatureGraph": 0.8820,
            "points(in:), week one-minute healthGraph": 1.6460,
            "points(in:), week one-minute cyclesGraph": 1.9088,
            "points(in:), two-year hourly levelGraph": 1.3124,
            "points(in:), two-year hourly powerGraph": 1.4902,
            "points(in:), two-year hourly healthGraph": 4.6300,
            "TelemetryGraph derived series, 8640 uncached": 6.8612,
            "TelemetryGraph derived series, 8640 cache hit": 0.0051,
            "chart accessibility descriptor data, 730 daily": 0.2541,
            "chart accessibility AX conversion, 240 thinned": 1.7430,
        ]
        var budgetFailures = 0
        var missingBudgets: [String] = []
        for measurement in benchMeasurements {
            guard let budget = benchBudgets[measurement.name] else {
                missingBudgets.append(measurement.name)
                continue
            }
            if measurement.milliseconds > budget {
                print(String(format: "BENCH FAIL: %@ took %.4f ms, above budget %.4f ms", measurement.name as NSString, measurement.milliseconds, budget))
                budgetFailures += 1
            }
        }
        if !missingBudgets.isEmpty {
            print("BENCH FAIL: missing budgets for \(missingBudgets)")
            budgetFailures += missingBudgets.count
        }
        if budgetFailures > 0 { exit(1) }
        print("benchmark budgets: \(benchMeasurements.count) measurements within \(benchBudgets.count) budgets")
    }
}

/// Minimal helper stub counting endpoint hits for the visible-idle IPC measurement.
private final class BenchCountingBackend: ChargingBackend, @unchecked Sendable {
    var hits: [String: Int] = [:]
    func request(_ endpoint: String, payload: [String: Any]?) async throws -> Data {
        hits[endpoint, default: 0] += 1
        switch endpoint {
        case "/compatibility":
            return try JSONSerialization.data(withJSONObject: ["chargingControl": true, "chargeControlMode": "firmware", "sleepHooks": true, "magSafeLED": true, "adapterControl": true, "calibration": true])
        case "/telemetry?power=0":
            return try JSONSerialization.data(withJSONObject: ["calibration": [:]])
        case "/version":
            return try JSONSerialization.data(withJSONObject: "0.0.0-chargegarden.99.0")
        default:
            return try JSONSerialization.data(withJSONObject: [:])
        }
    }
    func rawRequest(_ endpoint: String, method: String, body: Data?) async throws -> Data { Data(#"{"ok":true}"#.utf8) }
}
