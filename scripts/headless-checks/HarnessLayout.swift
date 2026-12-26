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
    expect(ExposureSplitBar.hours(.nan) == "—" && ExposureSplitBar.hours(-1) == "—" && ExposureSplitBar.hours(2.04, locale: Locale(identifier: "en_US")) == "2.0\u{00A0}h", "split bar: hours text")
    expect(ExposureSplitBar.percent(.nan) == "—" && ExposureSplitBar.percent(140) == "100%" && ExposureSplitBar.percent(-3) == "0%" && ExposureSplitBar.percent(74.4) == "74%", "split bar: percent text is 0–100")
    expect(ExposureSplitBar.spoken(.infinity) == "not recorded" && ExposureSplitBar.spoken(1.25, locale: Locale(identifier: "en_US")) == "1 hour, 15 minutes" && ExposureSplitBar.spoken(1.25, locale: Locale(identifier: "pt_PT")) == "1 hora e 15 minutos", "split bar: spoken hours")
    CopyText.setPreference("portuguese")
    expect(ExposureSplitBar.hours(2.04) == "2,0\u{00A0}h", "split bar: the visible hours text follows the copy locale — \(ExposureSplitBar.hours(2.04))")
    expect(ExposureSplitBar.spoken(1.25) == "1 hora e 15 minutos", "split bar: the spoken time follows the copy language — \(ExposureSplitBar.spoken(1.25))")
    CopyText.setPreference("english")
    expect(ExposureSplitBar.hours(2.04) == "2.0\u{00A0}h", "split bar: English hours text unchanged")
    expect(ExposureSplitBar.spoken(1.25) == "1 hour, 15 minutes", "split bar: English spoken time unchanged")
    CopyText.setPreference("system")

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
    expect(InsightsPage.collecting(.collecting(done: 0, total: 21))! == (0, 21), "progress: capacity reason carries counts")
    expect(InsightsPage.collecting(.collecting(done: 13, total: 14))! == (13, 14), "progress: cycle reason carries counts")
    expect(InsightsPage.collecting(.capacityNotDeclined) == nil, "progress: other reasons stay sentences")
    // The reasons it parses are the real ones the trend maths produce.
    expect(InsightsPage.collecting(InsightsMath.capacityTrend([], now: Date()).reason ?? .notEnoughDistinctDays)! == (0, 21), "progress: capacity trend reason carries counts")
    expect(InsightsPage.collecting(InsightsMath.cycleTrend([], now: Date()).reason ?? .notEnoughDistinctDays)! == (0, 14), "progress: cycle trend reason carries counts")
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
    let target80 = ChargeTargetFieldLayout.width(text: "80", typeScale: 1)
    let target100 = ChargeTargetFieldLayout.width(text: "100", typeScale: 1)
    let target100Scaled = ChargeTargetFieldLayout.width(text: "100", typeScale: 2)
    expect(target80 >= 30 && target80 < 40, "target field: two digits receive measured glyph width plus editing slack")
    expect(target100 > target80, "target field: three-digit 100% is wider than two digits")
    expect(target100Scaled > target100 + 15, "target field: measured digits scale with Dynamic Type while editing slack stays constant")
    expect(ChargeTargetFieldLayout.width(text: "", typeScale: 1) == target80, "target field: empty editing state keeps two-digit room")
    let targetHeight = ChargeTargetFieldLayout.height(typeScale: 1)
    let targetSmallHeight = ChargeTargetFieldLayout.height(typeScale: 0.88)
    let targetAXHeight = ChargeTargetFieldLayout.height(typeScale: 1.65)
    expect(targetHeight >= 22 && targetHeight <= 24, "target field: explicit default editing height preserves compact row density")
    expect(targetSmallHeight < targetHeight && targetAXHeight > targetHeight + 8, "target field: explicit height follows measured font metrics across Dynamic Type")
    let widgetCharge = (try? String(contentsOf: URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("NativeApp/WidgetCharge.swift"), encoding: .utf8)) ?? ""
    expect(widgetCharge.contains("ChargeTargetTextField(") && widgetCharge.contains("typeScale: DS.Font.typeScale(dynamicTypeSize)"),
           "target field: the AppKit-backed field receives one exact measured font and cannot retain stale SwiftUI platform intrinsic metrics")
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

/// Extracts numeric stack spacing values from one source line. Constructor arguments in this
/// codebase are single-line at the point where `spacing:` appears; geometric offsets and frame
/// values are intentionally outside this audit.
func stackSpacingValues(in source: String) -> [String] {
    let pattern = #"\b(?:HStack|VStack|ZStack|LazyVStack|LazyHStack|Grid|GridRow)\([^\n)]*spacing:\s*([0-9]+(?:\.[0-9]+)?)"#
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
    let range = NSRange(source.startIndex..<source.endIndex, in: source)
    return regex.matches(in: source, range: range).compactMap {
        guard let valueRange = Range($0.range(at: 1), in: source) else { return nil }
        var value = String(source[valueRange])
        if value.hasSuffix(".0") { value.removeLast(2) }
        return value
    }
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
    var spacingOffenders: [String] = []
    var radiusOffenders: [String] = []
    var fontOffenders: [String] = []
    var semanticFontOffenders: [String] = []
    var nonTokenSpacingCount = 0
    let exactSpacingTokens: Set<String> = ["0", "2", "4", "8", "12", "16", "24", "32"]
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
            for spacing in stackSpacingValues(in: source) {
                if exactSpacingTokens.contains(spacing) {
                    spacingOffenders.append("\(name):\(index + 1)")
                } else {
                    nonTokenSpacingCount += 1
                }
            }
            if source.range(of: #"(?:RoundedRectangle\(cornerRadius|\.cornerRadius\(|continuousCornerRadius:)\s*[0-9]"#, options: .regularExpression) != nil {
                radiusOffenders.append("\(name):\(index + 1)")
            }
            if name != "ChargeGarden.swift", source.range(of: #"(?:system|dsFont)\(size:\s*\d"#, options: .regularExpression) != nil {
                fontOffenders.append("\(name):\(index + 1)")
            }
            // Semantic `.font(.style)` never scales with Dynamic Type on macOS (A8) — every
            // user-visible style goes through `dsFont(style:)`, which scales manually.
            if source.range(of: #"\.font\(\.(largeTitle|title2|title3|title|headline|body|callout|subheadline|footnote|caption2|caption)[).,]"#, options: .regularExpression) != nil {
                semanticFontOffenders.append("\(name):\(index + 1)")
            }
        }
    }
    expect(paddingOffenders.isEmpty, "design token audit: numeric padding remains at \(paddingOffenders.prefix(20).joined(separator: ", "))")
    expect(spacingOffenders.isEmpty, "design token audit: raw spacing values that exactly match tokens remain at \(spacingOffenders.prefix(20).joined(separator: ", "))")
    expect(radiusOffenders.isEmpty, "design token audit: numeric corner radii remain at \(radiusOffenders.prefix(20).joined(separator: ", "))")
    expect(fontOffenders.isEmpty, "design token audit: literal font sizes remain at \(fontOffenders.prefix(20).joined(separator: ", "))")
    expect(semanticFontOffenders.isEmpty, "design token audit: unscalable semantic fonts remain at \(semanticFontOffenders.prefix(20).joined(separator: ", "))")
    // Relay4 migration left 51 component-specific non-scale values (for example 1/3/5/6/7/10/13/14/18/20).
    // This is a ratchet, not an endorsement of new values: exact token matches are always errors above,
    // and the non-scale inventory must not grow without a deliberate design-token decision.
    // relay5 R5-6 removed two (charge-action HStack/VStack 6 → FlowLayout): 51 → 49.
    // Replacing `ViewThatFits` with single-tree layouts removed four duplicated stacks: 49 → 45.
    expect(nonTokenSpacingCount == 45, "design token audit: non-scale stack spacing inventory is \(nonTokenSpacingCount), expected the audited 45")
}




