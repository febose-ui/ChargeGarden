import Foundation
import SwiftUI
import AppKit

// Headless verification harness: links the app sources but never creates an
// NSApplication, window, status item or view host, and only writes to temp files.
// Run through scripts/check-headless.sh.
// MARK: - Layout polish (pass 3): masonry, split bar, progress, contrast

/// Reference greedy placement, written independently of `MasonryLayout.frames`.
func referenceMasonry(_ heights: [CGFloat], columns: Int, columnWidth: CGFloat, gap: CGFloat) -> [CGRect] {
    var bottoms = [CGFloat?](repeating: nil, count: columns)
    func start(_ column: Int) -> CGFloat { bottoms[column].map { $0 + gap } ?? 0 }
    return heights.map { raw in
        let h = raw.isFinite ? max(0, raw) : 0
        let column = bottoms.indices.min { (start($0), $0) < (start($1), $1) }!
        let y = start(column)
        bottoms[column] = y + h
        return CGRect(x: CGFloat(column) * (columnWidth + gap), y: y, width: columnWidth, height: h)
    }
}

func masonryProperties() {
    let gap: CGFloat = 16
    // Column count: two comfortable columns need 2 × 300 + 16 = 616 pt.
    expect(MasonryLayout.columnCount(width: 615, maximum: 2, minColumnWidth: 300, spacing: gap) == 1, "masonry: 615 pt is one column")
    expect(MasonryLayout.columnCount(width: 616, maximum: 2, minColumnWidth: 300, spacing: gap) == 2, "masonry: 616 pt is two columns")
    expect(MasonryLayout.columnCount(width: 5000, maximum: 2, minColumnWidth: 300, spacing: gap) == 2, "masonry: never more than the maximum")
    for bad in [CGFloat(0), -40, .nan, .infinity] {
        expect(MasonryLayout.columnCount(width: bad, maximum: 2, minColumnWidth: 300, spacing: gap) == 1, "masonry: width \(bad) falls back to one column")
        expect(MasonryLayout.columnWidth(width: bad, columns: 2, spacing: gap) >= 0, "masonry: column width never negative for \(bad)")
    }
    // 0, 1 and 2 widgets.
    let none = MasonryLayout.frames(heights: [], width: 720, columns: 2, spacing: gap)
    expect(none.frames.isEmpty && none.height == 0, "masonry: no widgets is empty and zero height")
    let one = MasonryLayout.frames(heights: [120], width: 720, columns: 2, spacing: gap)
    expect(one.frames == [CGRect(x: 0, y: 0, width: 352, height: 120)] && one.height == 120, "masonry: one widget sits top-left (\(one.frames))")
    let two = MasonryLayout.frames(heights: [300, 80], width: 720, columns: 2, spacing: gap)
    expect(two.frames.map(\.minX) == [0, 368] && two.frames.map(\.minY) == [0, 0] && two.height == 300, "masonry: two widgets share the top row")
    // Equal heights alternate left, right, left, right.
    let equal = MasonryLayout.frames(heights: Array(repeating: 100, count: 6), width: 720, columns: 2, spacing: gap)
    expect(equal.frames.map(\.minX) == [0, 368, 0, 368, 0, 368], "masonry: equal heights alternate columns")
    expect(equal.height == 3 * 100 + 2 * gap, "masonry: equal heights stack with one gap between rows")
    // Very different heights: the short card is followed by the next card in the same column,
    // which is the hole a row-aligned grid would leave.
    let mixed = MasonryLayout.frames(heights: [600, 100, 100, 100], width: 720, columns: 2, spacing: gap)
    expect(mixed.frames.map(\.minX) == [0, 368, 368, 368] && mixed.frames[3].minY == 2 * (100 + gap), "masonry: short cards fill the shorter column (\(mixed.frames))")
    // One column below the threshold stacks in order.
    let narrow = MasonryLayout.frames(heights: [50, 70, 30], width: 400, columns: 1, spacing: gap)
    expect(narrow.frames.map(\.minY) == [0, 66, 152] && narrow.frames.allSatisfy { $0.minX == 0 && $0.width == 400 }, "masonry: one column stacks in order")

    var rng = SplitMix64(state: 0xA5_0A_51)
    for trial in 0..<3000 {
        let count = rng.int(0..<40)
        let columns = rng.int(1..<4)
        let width = CGFloat(rng.int(0..<1600))
        let heights: [CGFloat] = (0..<count).map { _ in
            switch rng.int(0..<12) {
            case 0: return .nan
            case 1: return -CGFloat(rng.int(1..<500))
            case 2: return .infinity
            case 3: return 0
            case 4: return 100
            default: return CGFloat(rng.double() * 900)
            }
        }
        let result = MasonryLayout.frames(heights: heights, width: width, columns: columns, spacing: gap)
        let columnWidth = MasonryLayout.columnWidth(width: width, columns: columns, spacing: gap)
        // Order is preserved one-to-one, so subview (VoiceOver) order is the saved widget order.
        expect(result.frames.count == count, "masonry \(trial): one frame per widget")
        expect(result.frames == referenceMasonry(heights, columns: columns, columnWidth: columnWidth, gap: gap), "masonry \(trial): matches the reference placement")
        // Reading order: card tops never move up as the order advances.
        expect(zip(result.frames, result.frames.dropFirst()).allSatisfy { $0.minY <= $1.minY }, "masonry \(trial): tops follow the saved order")
        expect(result.frames.allSatisfy { $0.minX.isFinite && $0.minY.isFinite && $0.height.isFinite && $0.height >= 0 && $0.minX >= 0 }, "masonry \(trial): frames are finite")
        expect(width < gap * CGFloat(columns - 1) || result.frames.allSatisfy { $0.maxX <= width + 0.001 }, "masonry \(trial): frames stay inside the width")
        // No two cards in a column overlap, and each pair is a gap apart.
        for x in Set(result.frames.map(\.minX)) {
            let column = result.frames.filter { $0.minX == x }
            expect(zip(column, column.dropFirst()).allSatisfy { abs($1.minY - ($0.maxY + gap)) < 0.001 }, "masonry \(trial): cards in a column are one gap apart")
        }
        expect(abs(result.height - (result.frames.map(\.maxY).max() ?? 0)) < 0.001, "masonry \(trial): height is the tallest column")
    }
}

func splitBarProperties() {
    let full = ExposureSplitBar.segments(plugged: 2, battery: 0, high: 0.1, width: 600)
    expect(full.plugged == 600 && full.battery == 0 && full.gap == 0 && abs(full.high - 30) < 0.001, "split bar: plugged only fills the bar, no gap (\(full))")
    let onlyBattery = ExposureSplitBar.segments(plugged: 0, battery: 3, high: 2, width: 600)
    expect(onlyBattery.plugged == 0 && onlyBattery.high == 0 && onlyBattery.battery == 600 && onlyBattery.gap == 0, "split bar: battery only, and above-limit time needs plugged time (\(onlyBattery))")
    let empty = ExposureSplitBar.segments(plugged: 0, battery: 0, high: 0, width: 600)
    expect(empty == .init(plugged: 0, high: 0, gap: 0, battery: 0), "split bar: zero total draws nothing")
    let over = ExposureSplitBar.segments(plugged: 1, battery: 1, high: 5, width: 202)
    expect(over.plugged == 100 && over.high == 100 && over.battery == 100 && over.gap == 2, "split bar: above-limit time is capped at plugged time (\(over))")
    expect(ExposureSplitBar.hours(.nan) == "—" && ExposureSplitBar.hours(-1) == "—" && ExposureSplitBar.hours(2.04, locale: Locale(identifier: "en_US")) == "2.0 h", "split bar: hours text")
    expect(ExposureSplitBar.percent(.nan) == "—" && ExposureSplitBar.percent(140) == "100%" && ExposureSplitBar.percent(-3) == "0%" && ExposureSplitBar.percent(74.4) == "74%", "split bar: percent text is 0–100")
    expect(ExposureSplitBar.spoken(.infinity) == "not recorded" && ExposureSplitBar.spoken(1.25, locale: Locale(identifier: "en_US")) == "1.2 hours" || ExposureSplitBar.spoken(1.25, locale: Locale(identifier: "en_US")) == "1.3 hours", "split bar: spoken hours")

    var rng = SplitMix64(state: 0x5_B1_7B)
    func value() -> Double {
        switch rng.int(0..<10) {
        case 0: return .nan
        case 1: return .infinity
        case 2: return -rng.double() * 10
        case 3: return 0
        case 4: return rng.double() * 1e12
        case 5: return 1e-12
        default: return rng.double() * 24
        }
    }
    for trial in 0..<20000 {
        let (p, b, h) = (value(), value(), value())
        let width: CGFloat = [CGFloat.nan, 0, 1, 3, 37.5, 600, 1000.25][rng.int(0..<7)]
        let s = ExposureSplitBar.segments(plugged: p, battery: b, high: h, width: width)
        let parts = [s.plugged, s.high, s.gap, s.battery]
        expect(parts.allSatisfy { $0.isFinite && $0 >= 0 }, "split bar \(trial): parts finite and non-negative \(s)")
        expect(s.high <= s.plugged + 1e-9, "split bar \(trial): above-limit within plugged \(s)")
        let bar = width.isFinite ? width : 0
        expect(s.plugged + s.gap + s.battery <= bar + 1e-6, "split bar \(trial): parts never exceed the bar \(s) width \(width)")
        let cleanTotal = (p.isFinite && p > 0 ? p : 0) + (b.isFinite && b > 0 ? b : 0)
        if cleanTotal > 0 && cleanTotal.isFinite && bar > 0 {
            expect(abs(s.plugged + s.gap + s.battery - bar) < 1e-6, "split bar \(trial): parts fill the bar \(s) width \(width)")
        }
        expect(s.gap == 0 || (s.plugged > 0 && s.battery > 0), "split bar \(trial): a gap only between two drawn sides \(s)")
    }
}

func collectingProgressProperties() {
    expect(InsightsPage.collecting("Collecting — 0 of 21 measured days.")! == (0, 21), "progress: parses capacity reason")
    expect(InsightsPage.collecting("Collecting — 13 of 14 measured days.")! == (13, 14), "progress: parses cycle reason")
    expect(InsightsPage.collecting("Capacity has not declined in the recorded window.") == nil, "progress: other reasons stay sentences")
    // The reasons it parses are the real ones the trend maths produce.
    expect(InsightsPage.collecting(InsightsMath.capacityTrend([], now: Date()).reason ?? "")! == (0, 21), "progress: capacity trend reason parses")
    expect(InsightsPage.collecting(InsightsMath.cycleTrend([], now: Date()).reason ?? "")! == (0, 14), "progress: cycle trend reason parses")
    var rng = SplitMix64(state: 0xC0_11EC7)
    for trial in 0..<5000 {
        let done = rng.int(-50..<80), total = rng.int(-5..<40)
        let c = CollectingProgress.counts(done: done, total: total)
        expect(c.total >= 0 && c.shown >= 0 && c.shown <= c.total, "progress \(trial): shown within 0...total (\(done)/\(total) → \(c))")
        expect(c.fraction.isFinite && c.fraction >= 0 && c.fraction <= 1, "progress \(trial): fraction within 0...1")
        expect(total <= 0 ? c.fraction == 0 : true, "progress \(trial): no total is empty")
    }
    expect(CollectingProgress.counts(done: 30, total: 21) == (21, 21, 1), "progress: over the total is full, never more")
}


/// Popover calm-pass invariants: row metrics share the token grid, accessibility sizes choose
/// stacked controls rather than squeezed rows, manual type scaling stays ordered, and redundant
/// battery-bar labels disappear before they can clip.
func popoverLayoutProperties() {
    expect(PopoverLayout.horizontalPadding == DS.Space.m, "popover: horizontal padding uses the shared medium space token")
    expect(PopoverLayout.sectionSpacing == DS.Space.s && PopoverLayout.rowSpacing == DS.Space.s, "popover: section and row gaps use the shared small space token")
    let spaces: [CGFloat] = [DS.Space.none, DS.Space.xxs, DS.Space.xs, DS.Space.s, DS.Space.m, DS.Space.l, DS.Space.xl, DS.Space.xxl]
    expect(zip(spaces, spaces.dropFirst()).allSatisfy { $0 < $1 }, "spacing tokens strictly increase (\(spaces))")
    expect(DS.Inset.rowVertical == DS.Space.xs + DS.Space.xxs, "row inset is composed from the spacing scale")
    expect(DS.Inset.controlHorizontal == DS.Space.m && DS.Inset.controlVertical == DS.Space.xs + DS.Space.xxs,
           "regular control insets stay on the spacing scale")
    expect(DS.Inset.chipHorizontal == DS.Space.s + DS.Space.xxs && DS.Inset.chipVertical == DS.Space.xs,
           "chip insets stay on the spacing scale")
    for value in [PopoverLayout.controlRowHeight, PopoverLayout.meterRowHeight, PopoverLayout.editRowHeight] {
        expect(value > 0 && value.isFinite && value.truncatingRemainder(dividingBy: 4) == 0, "popover: row heights stay on the 4 pt grid (\(value))")
    }
    expect(!PopoverLayout.stacksControls(for: .large) && !PopoverLayout.stacksControls(for: .xxxLarge), "popover: ordinary text sizes keep compact controls on one row")
    for size in [DynamicTypeSize.accessibility1, .accessibility2, .accessibility3, .accessibility4, .accessibility5] {
        expect(PopoverLayout.stacksControls(for: size), "popover: accessibility text size \(size) stacks compact controls")
    }
    let ordered: [DynamicTypeSize] = [.xSmall, .small, .medium, .large, .xLarge, .xxLarge, .xxxLarge, .accessibility1, .accessibility2, .accessibility3, .accessibility4, .accessibility5]
    let scales = ordered.map(DS.Font.typeScale)
    expect(scales.allSatisfy { $0.isFinite && $0 > 0 }, "popover: every type scale is finite and positive")
    expect(zip(scales, scales.dropFirst()).allSatisfy { $0 < $1 }, "popover: type scales strictly increase (\(scales))")
    expect(scales[3] == 1, "popover: large is the unscaled baseline")
    expect(BatteryBarLayout.inlineTextFits(typeScale: 1, compact: true), "battery bar: default compact text fits")
    expect(BatteryBarLayout.inlineTextFits(typeScale: 1, compact: false), "battery bar: default regular text fits")
    expect(BatteryBarLayout.inlineTextFits(typeScale: DS.Font.typeScale(.xxxLarge), compact: true), "battery bar: compact text remains through ordinary large text")
    expect(!BatteryBarLayout.inlineTextFits(typeScale: DS.Font.typeScale(.accessibility1), compact: true), "battery bar: redundant compact text steps out at accessibility sizes")
    expect(BatteryBarLayout.inlineTextFits(typeScale: DS.Font.typeScale(.accessibility2), compact: false), "battery bar: regular text still fits at accessibility2")
    expect(!BatteryBarLayout.inlineTextFits(typeScale: DS.Font.typeScale(.accessibility3), compact: false), "battery bar: regular text steps out before accessibility3 clips it")
}

/// Extracts balanced `.padding(...)` argument lists from one source line. A plain regex cannot
/// tell a numeric padding value apart from a later `frame(width:)` or `offset(x:)` on the same line.
func paddingArguments(in source: String) -> [String] {
    var arguments: [String] = []
    var searchStart = source.startIndex
    while let token = source.range(of: ".padding(", range: searchStart..<source.endIndex) {
        var depth = 1
        var close = token.upperBound
        while close < source.endIndex && depth > 0 {
            if source[close] == "(" { depth += 1 }
            if source[close] == ")" { depth -= 1 }
            if depth == 0 { break }
            close = source.index(after: close)
        }
        guard depth == 0 else { break }
        arguments.append(String(source[token.upperBound..<close]))
        searchStart = source.index(after: close)
    }
    return arguments
}

/// Source-level guard for the design-token pass: view files should choose a semantic DS inset or
/// layout measurement instead of reintroducing nearby magic numbers. Literal font sizes belong in
/// the `DS.Font` token table in ChargeGarden.swift. Component geometry (frames, offsets, canvas
/// coordinates) is intentionally outside this audit; padding is not, because padding is a design
/// choice everywhere in these views.
func designTokenSourceAudit() {
    let appDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("NativeApp")
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: appDirectory.path)) ?? []).sorted()
    expect(!names.isEmpty, "design token audit: NativeApp sources are readable")
    var paddingOffenders: [String] = []
    var fontOffenders: [String] = []
    for name in names where name.hasSuffix(".swift") && !name.hasPrefix("Checks") && name != "ParityChecks.swift" {
        let url = appDirectory.appendingPathComponent(name)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            expect(false, "design token audit: cannot read \(name)")
            continue
        }
        for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let source = String(line)
            let padded = paddingArguments(in: source).contains { $0.range(of: #"\d"#, options: .regularExpression) != nil }
            if padded {
                paddingOffenders.append("\(name):\(index + 1)")
            }
            if name != "ChargeGarden.swift", source.range(of: #"system\(size:\s*\d"#, options: .regularExpression) != nil {
                fontOffenders.append("\(name):\(index + 1)")
            }
        }
    }
    expect(paddingOffenders.isEmpty, "design token audit: numeric padding remains at \(paddingOffenders.prefix(20).joined(separator: ", "))")
    expect(fontOffenders.isEmpty, "design token audit: literal font sizes remain at \(fontOffenders.prefix(20).joined(separator: ", "))")
}

@MainActor func accessibleText() {
    expect(StatTile.spokenValue(value: "2.0 h", detail: nil) == "2.0 hours", "tile: hours spoken in words")
    expect(StatTile.spokenValue(value: "—", detail: "676 cycles") == "not available, 676 cycles", "tile: a dash is spoken as not available")
    expect(FlowNode.spokenValue(value: "25.6 W", active: true) == "25.6 watts", "flow node: watts spoken in words")
    expect(FlowNode.spokenValue(value: "+0.0 W", active: false) == "+0.0 watts, idle", "flow node: idle is said, not only greyed")
    expect(FlowNode.spokenValue(value: "—", active: false) == "not measured, idle", "flow node: no reading is not measured")
}

func contrastProperties() {
    typealias RGB = Contrast.RGB
    let accents: [Color] = [.cyan, .orange, .purple, Color(red: 0.54, green: 0.85, blue: 0.61)]
    let colors = Hue.all + accents
    let contexts: [Color?] = [nil] + Hue.all
    var worst: [String: Double] = [:]
    func check(_ what: String, _ a: RGB, _ b: RGB, _ minimum: Double) {
        let ratio = Contrast.ratio(a, b)
        worst[what] = min(worst[what] ?? .infinity, ratio)
        if ratio < minimum - 0.005 { expect(false, String(format: "contrast: %@ is %.2f:1, needs %.1f:1", what, ratio, minimum)) }
    }
    for dark in [false, true] {
        let mode = dark ? "dark" : "light"
        for (index, color) in colors.enumerated() {
            let tile = Contrast.tile(color)
            check("\(mode) symbol tile top", RGB(tile.ink), RGB(tile.top), Contrast.graphic)
            check("\(mode) symbol tile bottom", RGB(tile.ink), RGB(tile.bottom), Contrast.graphic)
            let solid = Contrast.solid(RGB(color), minimum: Contrast.text)
            check("\(mode) prominent pill / chip top", solid.ink, solid.fill, Contrast.text)
            check("\(mode) prominent pill / chip bottom", solid.ink, RGB(Hue.deep(solid.fill.color)), Contrast.text)
            for context in contexts {
                let pill = Contrast.tinted(color, alpha: Contrast.pillAlpha, context: context, dark: dark)
                check("\(mode) tinted pill text", Contrast.ink(color, on: pill, dark: dark), pill, Contrast.text)
                let tileBackground = Contrast.tinted(color, alpha: Contrast.tileAlpha, context: context, dark: dark)
                check("\(mode) stat tile label", Contrast.ink(color, on: tileBackground, dark: dark), tileBackground, Contrast.text)
                check("\(mode) stat tile detail", Contrast.muted(on: tileBackground, dark: dark), tileBackground, Contrast.text)
            }
            let card = Contrast.cardBackground(hue: index < Hue.all.count ? color : nil, dark: dark)
            check("\(mode) section label on card", Contrast.muted(on: card, dark: dark), card, Contrast.text)
            check("\(mode) bar or progress fill on card", Contrast.readable(RGB(color), on: card, minimum: Contrast.graphic, dark: dark), card, Contrast.graphic)
        }
        let window = Contrast.window(dark: dark)
        check("\(mode) section label on window", Contrast.muted(on: window, dark: dark), window, Contrast.text)
        // The flow strip is a power-to-adapter gradient over the window; check both ends.
        for strip in [Contrast.flowStrip(dark: dark), RGB(Hue.adapter).over(window, alpha: 0.08)] {
            for node in [Hue.adapter, Hue.charge, Hue.heat, Hue.time] {
                check("\(mode) flow node title", Contrast.ink(node, on: Contrast.flowStrip(dark: dark), dark: dark), strip, Contrast.text)
            }
            check("\(mode) flow node idle text", Contrast.muted(on: Contrast.flowStrip(dark: dark), dark: dark), strip, Contrast.text)
        }
    }
    // Any colour at all: the helpers always reach their target.
    var rng = SplitMix64(state: 0xC0_47_2A57)
    for trial in 0..<4000 {
        let color = RGB(r: rng.double(), g: rng.double(), b: rng.double())
        let background = RGB(r: rng.double(), g: rng.double(), b: rng.double())
        let dark = background.luminance < 0.18
        let solid = Contrast.solid(color, minimum: Contrast.text)
        expect(Contrast.ratio(solid.ink, solid.fill) >= Contrast.text - 0.005, "contrast fuzz \(trial): solid fill and ink")
        let readable = Contrast.readable(color, on: background, minimum: Contrast.text, dark: dark)
        let reachable = max(Contrast.ratio(.white, background), Contrast.ratio(.black, background)) >= Contrast.text
        expect(!reachable || Contrast.ratio(readable, background) >= Contrast.text - 0.005 || Contrast.ratio(dark ? .white : .black, background) < Contrast.text,
               "contrast fuzz \(trial): readable text reaches 4.5:1 when the background allows it")
    }
    let summary = worst.sorted { $0.key < $1.key }.map { String(format: "%@ %.2f", $0.key, $0.value) }.joined(separator: "; ")
    print("Contrast minimums: " + summary)
}


/// The Level line must stop at a recording gap instead of drawing readings that were never taken.
@MainActor func levelGapRegression() {
    let base = Date(timeIntervalSinceReferenceDate: 790_000_000)
    func point(_ minute: Double, _ percent: Double) -> TelemetryPoint {
        TelemetryPoint(time: base.addingTimeInterval(minute * 60), percent: percent, temperature: 30, batteryWatts: 0, systemWatts: nil,
                       health: 90, cycles: 10, plugged: true)
    }
    let value: (TelemetryPoint) -> Double? = { $0.percent }
    // 0–9 min, a 40-minute hole, then 50–59 min.
    let raw = (0..<10).map { point(Double($0), 60 + Double($0)) } + (50..<60).map { point(Double($0), 40 + Double($0)) }
    let window = raw[...]
    let gaps = TelemetryGraph.gapStartIndices(in: window)
    expect(gaps == [10], "level gap: the hole is one recording gap (\(gaps))")
    var flagged = raw
    for index in gaps { flagged[index].breakBefore = true }
    let segments = TelemetryGraph.plotSegments(kind: "levelGraph", points: flagged, value: value)
    expect(segments.count == 2 && segments[0].last?.time == raw[9].time && segments[1].first?.time == raw[10].time,
           "level gap: the line ends at the last sample before the gap and restarts after it (\(segments.map(\.count)))")
    expect(TelemetryGraph.breaksAtRecordingGaps("levelGraph") && !TelemetryGraph.breaksOnMissing("levelGraph"), "level gap: Level splits at gaps only")
    expect(TelemetryGraph.plotSegments(kind: "temperatureGraph", points: flagged, value: value).count == 1, "level gap: other auto-scaled charts are unchanged")
    let note = TelemetryGraph.chartNote(kind: "levelGraph", window: TelemetryGraphWindow(points: window, gapStarts: gaps), value: value)
    expect(note?.text == "Chart gaps: 1 gap with no recorded samples.", "level gap: the existing gap note is shown (\(note?.text ?? "nil"))")
    expect(TelemetryGraph.chartNote(kind: "levelGraph", window: TelemetryGraphWindow(points: raw[0..<10], gapStarts: []), value: value) == nil,
           "level gap: no gap, no note")

    // Thinned windows: whatever the stride keeps, no drawn segment spans a raw gap.
    var rng = SplitMix64(state: 0x1E_7E_16A9)
    let budget = TelemetryGraph.chartPointBudget
    for trial in 0..<400 {
        let count = budget + rng.int(1..<(budget * 8))
        var time = base
        var points: [TelemetryPoint] = []
        points.reserveCapacity(count)
        let gapEvery = [3, 40, 400, 100_000][rng.int(0..<4)]
        for i in 0..<count {
            time = time.addingTimeInterval(rng.int(0..<gapEvery) == 0 ? Double(rng.int(181..<20_000)) : 60)
            points.append(point(0, Double(i % 101)))
            points[i].time = time
        }
        let start = rng.int(0..<5)
        let slice = points[start...]
        let gapStarts = TelemetryGraph.gapStartIndices(in: slice)
        let stride = (slice.count + budget - 1) / budget
        let first = (slice.startIndex + stride - 1) / stride * stride
        let thinned = gapStarts.isEmpty ? Array(slice) : TelemetryGraph.strideWithGaps(window: slice, first: first, stride: stride, gapStarts: gapStarts)
        expect(thinned.count <= budget + 2 || gapStarts.isEmpty, "level gap \(trial): thinned to the budget (\(thinned.count))")
        expect(thinned.last?.time == slice.last?.time, "level gap \(trial): the newest sample is kept")
        expect(zip(thinned, thinned.dropFirst()).allSatisfy { $0.time <= $1.time }, "level gap \(trial): time order kept")
        let gapTimes = gapStarts.map { slice[$0].time }
        for segment in TelemetryGraph.plotSegments(kind: "levelGraph", points: thinned, value: value) {
            for (a, b) in zip(segment, segment.dropFirst()) {
                if gapTimes.contains(where: { $0 > a.time && $0 <= b.time }) {
                    expect(false, "level gap \(trial): a drawn line spans a recording gap between \(a.time) and \(b.time)")
                    break
                }
            }
        }
    }
}


/// Decorative continuous animation is gated on `uiVisible`. The visibility transition itself
/// must publish once even when the window is being hidden; otherwise a TimelineView or symbol
/// effect can keep running with the last visible inputs because nothing invalidates that view.
@MainActor func visibilityInvalidationRegression() {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-harness-visibility-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    var reading = BatterySnapshot(); reading.available = true; reading.percent = 77
    let fixed = reading
    let model = BatteryModel(backend: RefusingHelper(), store: StateStore(url: temp.appendingPathComponent("state.json")), startPolling: false,
                             batteryReader: { fixed }, now: { Date(timeIntervalSinceReferenceDate: 790_000_000) },
                             dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")))
    let initial = model.visibilityRevision
    model.popoverShown = true
    expect(model.uiVisible && model.visibilityRevision == initial + 1,
           "visibility: appearing publishes once so animations may start (revision \(model.visibilityRevision), initial \(initial))")
    model.popoverShown = false
    expect(!model.uiVisible && model.visibilityRevision == initial + 2,
           "visibility: hiding publishes once so continuous animation pauses (revision \(model.visibilityRevision), initial \(initial))")
    model.popoverShown = false
    expect(model.visibilityRevision == initial + 2, "visibility: an unchanged state does not redraw hidden windows")
}

/// Helper missing: every surface must say the limit is not enforced and give one next step;
/// while the first connection is pending, and with a connected (even older) helper, it must not.
@MainActor func helperMissingRegression() {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cg-harness-helper-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    let helper = RefusingHelper()
    var reading = BatterySnapshot(); reading.available = true; reading.percent = 77
    reading.plugged = true; reading.sourceKnown = true; reading.charging = false; reading.chargingKnown = true
    let fixed = reading
    let model = BatteryModel(backend: helper, store: StateStore(url: temp.appendingPathComponent("state.json")), startPolling: false,
                             batteryReader: { fixed }, now: { Date(timeIntervalSinceReferenceDate: 790_000_000) },
                             dailyStats: DailyStatsStore(url: temp.appendingPathComponent("daily.json")))
    _ = model.recordBatterySnapshot(fixed, at: Date(timeIntervalSinceReferenceDate: 790_000_000))
    model.state.preferences.target = 80
    let now = Date(timeIntervalSinceReferenceDate: 790_000_000)
    func menu() -> MenuBarReadoutText { MenuBarReadoutText(model: model, battery: model.battery, now: now) }

    // Launch: nothing has answered or failed yet.
    expect(model.limitEnforcement == .connecting, "helper: before the first reply the state is connecting")
    expect(!menu().description.contains(LimitEnforcementCopy.menuDescription) && !menu().toolTip.contains(LimitEnforcementCopy.action),
           "helper: no 'not enforced' warning while still connecting")

    // A failed request: not installed, not running or not answering.
    model.helperUnreachable = true
    expect(model.limitEnforcement == .notEnforced, "helper: a failed request means the limit is not enforced")
    let missing = menu()
    expect(missing.description.contains("· limit not enforced, charging helper not connected ·"), "helper: VoiceOver says the limit is not enforced (\(missing.description))")
    expect(missing.toolTip.contains("Your 80% limit isn't being applied") && missing.toolTip.contains("Install Helper…"),
           "helper: the tooltip says so and names the one next step (\(missing.toolTip))")
    expect(LimitEnforcementCopy.title(limit: model.currentLimit) == "Your 80% limit isn't being applied", "helper: the banner title names the limit")
    expect(NSColor(model.stateHue).usingColorSpace(.sRGB) == NSColor(Hue.settings).usingColorSpace(.sRGB),
           "helper: the state colour is neutral, not the calm 'holding' teal")

    // Connected again (an older helper still applies the limit; only newer features need an update).
    model.ready = true; model.helperUnreachable = false; model.helperCurrent = false
    expect(model.limitEnforcement == .enforced, "helper: a connected older helper still enforces the limit")
    expect(!menu().description.contains(LimitEnforcementCopy.menuDescription) && !menu().toolTip.contains(LimitEnforcementCopy.action),
           "helper: no 'not enforced' warning once connected")
    expect(helper.calls.isEmpty, "helper: the checks never reach the helper (calls: \(helper.calls))")
}

/// The chart series memo must never serve stale data: appending a sample invalidates the entry,
/// compaction (which drops points) invalidates it, and the explicit clear hook forces re-derivation.
@MainActor func chartSeriesCacheRegression() {
    let base = Date(timeIntervalSinceReferenceDate: 700_000_000)
    let historyURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cache-regression-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: historyURL) }
    let history = TelemetryHistory(file: historyURL)
    let statsURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cache-regression-daily-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: statsURL) }
    let model = BatteryModel(store: StateStore(url: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cache-regression-state-\(UUID().uuidString).json")), startPolling: false, dailyStats: DailyStatsStore(url: statsURL))
    model.state.preferences.graphMinutes = 1440
    var points: [TelemetryPoint] = []
    for minute in 0..<600 {
        points.append(TelemetryPoint(time: base.addingTimeInterval(Double(minute) * 60), percent: 60 + Double(minute % 20), temperature: 30, batteryWatts: -8, systemWatts: nil, health: minute % 2 == 0 ? 90 : nil, cycles: minute % 2 == 0 ? 100 : nil, plugged: false))
    }
    history.points = points
    let graph = TelemetryGraph(model: model, history: history, kind: "healthGraph", endTime: base.addingTimeInterval(600 * 60))
    TelemetryGraph.clearDerivedCache()
    let domain = graph.selectedDomain
    func key() -> TelemetryGraph.DerivedKey {
        TelemetryGraph.DerivedKey(historyID: ObjectIdentifier(history), revision: history.contentRevision,
                                  kind: graph.kind, lower: domain.lowerBound.timeIntervalSinceReferenceDate,
                                  upper: domain.upperBound.timeIntervalSinceReferenceDate)
    }
    func derive(_ k: TelemetryGraph.DerivedKey) -> TelemetryGraph.DerivedSeries {
        TelemetryGraph.cachedDerived(key: k) {
            let w = graph.selectedWindow
            return TelemetryGraph.DerivedSeries(window: w, points: graph.points(in: w), note: TelemetryGraph.chartNote(kind: graph.kind, window: w, value: graph.value))
        }
    }
    // TelemetryPoint is not Equatable; compare the shape that matters for a cached series.
    func shape(_ s: TelemetryGraph.DerivedSeries) -> (Int, TimeInterval, Double) {
        (s.points.count, s.points.first?.time.timeIntervalSinceReferenceDate ?? -1, s.points.last?.percent ?? -1)
    }
    let first = derive(key())
    let second = derive(key())
    expect(shape(first) == shape(second), "cache hit returns the identical series")
    expect(TelemetryGraph.derivedCache.count == 1, "one memo entry per key")

    history.points.append(TelemetryPoint(time: base.addingTimeInterval(600 * 60), percent: 80, temperature: 30, batteryWatts: -8, systemWatts: nil, health: 90, cycles: 100, plugged: false))
    let grown = derive(key())
    expect(grown.points.count != first.points.count || grown.window.points.last?.time != first.window.points.last?.time,
           "appending a sample invalidates the memo")

    // Compaction drops points, so a post-compaction key can never hit a pre-compaction entry.
    let preRewriteKey = key()
    var rewritten = history.points
    rewritten[rewritten.count - 1].health = 91
    history.points = rewritten
    expect(key() != preRewriteKey, "a same-count same-timestamp history rewrite invalidates the memo")

    history.compact(before: base.addingTimeInterval(600 * 60 - 3600), spacing: 120)
    let compacted = derive(key())
    expect(compacted.window.points.count < grown.window.points.count, "compaction re-derives on the smaller array")
    expect(TelemetryGraph.derivedCache.count <= 16, "memo stays bounded (\(TelemetryGraph.derivedCache.count) entries)")

    let bucketed = TelemetryGraph.productionEndTime(Date(timeIntervalSinceReferenceDate: 129.9), updateInterval: 10)
    expect(bucketed == Date(timeIntervalSinceReferenceDate: 120), "production chart ends use update-interval buckets")
    expect(TelemetryGraph.productionEndTime(Date(timeIntervalSinceReferenceDate: 129.9), updateInterval: 2) == Date(timeIntervalSinceReferenceDate: 128),
           "a faster update interval keeps a finer chart-end bucket")

    TelemetryGraph.clearDerivedCache()
    expect(TelemetryGraph.derivedCache.isEmpty, "the clear hook empties the memo")
    let fresh = derive(key())
    expect(shape(fresh) == shape(compacted), "re-derivation after clearing reproduces the series")
}


func chartAccessibilitySummaryChecks() {
    let t0 = Date(timeIntervalSinceReferenceDate: 786_000_000)
    let empty = TelemetryChart.accessibilitySummary(segments: [], title: "Battery Level")
    expect(empty == "Battery Level: no measured samples.", "chart accessibility summary names an empty chart")
    let enUS = Locale(identifier: "en_US")
    let one = TelemetryChart.accessibilitySummary(segments: [[ChartSample(time: t0, value: 75), ChartSample(time: t0.addingTimeInterval(60), value: 80)]], title: "Battery Level", valueText: { DisplayFormat.decimal($0, digits: 1, locale: enUS) })
    expect(one.contains("2 measured samples"), "chart accessibility summary counts samples")
    expect(one.contains("75.0 to 80.0"), "chart accessibility summary gives the measured value range")
    expect(one.contains("one continuous run"), "chart accessibility summary describes continuous data")
    let german = TelemetryChart.accessibilitySummary(segments: [[ChartSample(time: t0, value: 75.5)]], title: "Battery Temperature", valueText: { DisplayFormat.temperature($0, fahrenheit: false, locale: Locale(identifier: "de_DE")) })
    expect(german.contains("75,5 °C"), "chart accessibility summary carries localized units")
    let split = TelemetryChart.accessibilitySummary(segments: [[ChartSample(time: t0, value: 75)], [ChartSample(time: t0.addingTimeInterval(600), value: 80)]], title: "Battery Level")
    expect(split.contains("2 separated runs"), "chart accessibility summary exposes a visible gap")
}


func contentStateSelection() {
    expect(EnergyWidget.contentState(gardenReady: false, helperCurrent: false, energyError: "", rowsEmpty: true) == .unavailable("Install the helper to measure energy usage."),
           "energy: missing helper is an unavailable state")
    expect(EnergyWidget.contentState(gardenReady: true, helperCurrent: false, energyError: "", rowsEmpty: true) == .unavailable("Update the helper to measure energy usage."),
           "energy: outdated helper is an unavailable state")
    expect(EnergyWidget.contentState(gardenReady: true, helperCurrent: true, energyError: "Energy sampler unavailable", rowsEmpty: true) == .unavailable("Energy sampler unavailable"),
           "energy: sampler errors keep their precise reason")
    expect(EnergyWidget.contentState(gardenReady: true, helperCurrent: true, energyError: "", rowsEmpty: true) == .empty,
           "energy: an empty measured result is an empty state")
    expect(EnergyWidget.contentState(gardenReady: true, helperCurrent: true, energyError: "", rowsEmpty: false) == .ready,
           "energy: measured rows select the ready state")
    expect(TelemetryGraph.contentState(windowCount: 0, segmentCount: 0, field: "Battery Level")?.message == "No readings in this time range",
           "charts: no telemetry in the window is an empty state")
    expect(TelemetryGraph.contentState(windowCount: 4, segmentCount: 0, field: "Battery Health")?.message == "No Battery Health measurements in this time range",
           "charts: samples without the metric are unavailable, not charted as zero")
    expect(TelemetryGraph.contentState(windowCount: 4, segmentCount: 1, field: "Battery Health") == nil,
           "charts: at least one plotted segment selects the ready state")
}
