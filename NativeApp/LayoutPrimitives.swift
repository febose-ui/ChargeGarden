import SwiftUI
import AppKit

/// Label/value rows with hairline separators: the shared look of every spec table.
struct SpecRows: View {
    var rows: [(String, String)]
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        VStack(spacing: DS.Space.none) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, item in
                HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
                    Text(item.0).foregroundStyle(.secondary)
                    Spacer(minLength: DS.Space.s)
                    Text(item.1).monospacedDigit().fontWeight(.medium).multilineTextAlignment(.trailing)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                .dsFont(size: DS.Font.captionSize)
                .padding(.vertical, DS.Inset.rowVertical)
                .accessibilityElement(children: .combine)
                if index < rows.count - 1 {
                    Rectangle().fill(DS.hairline(dark: colorScheme == .dark, increaseContrast: DS.increaseContrast)).frame(height: 1)
                }
            }
        }
    }
}

/// Title, one line of context and an optional trailing control at the top of every page.
/// At narrow widths or large text the control moves below the title instead of compressing the
/// title into a letter-wide column (relay7 R7-39).
struct PageHeader<Accessory: View>: View {
    var title: String
    var subtitle: String?
    var symbol: String? = nil
    var color: Color? = nil
    @ViewBuilder var accessory: () -> Accessory
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: DS.Space.m) {
                label
                Spacer(minLength: DS.Space.m)
                // Measure the whole accessory cluster at its intrinsic size. Leaving a tuple of
                // controls unconstrained lets ViewThatFits race the first large-text measurement
                // and occasionally choose a frame before the controls materialise.
                HStack(spacing: DS.Space.m) { accessory() }
                    .dsFont(size: DS.Font.pageSubtitleSize)
                    .fixedSize()
            }
            VStack(alignment: .leading, spacing: DS.Space.s) {
                label
                HStack(spacing: DS.Space.m) { accessory() }
                    .dsFont(size: DS.Font.pageSubtitleSize)
                    .fixedSize()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
    private var label: some View {
        HStack(alignment: .center, spacing: DS.Space.m) {
            if let symbol { SymbolTile(symbol: symbol, size: 40, color: color) }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).dsFont(size: DS.Font.pageTitleSize, weight: .bold).accessibilityAddTraits(.isHeader)
                if let subtitle { Text(subtitle).dsFont(size: DS.Font.pageSubtitleSize).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }
}
extension PageHeader where Accessory == EmptyView {
    init(title: String, subtitle: String? = nil, symbol: String? = nil, color: Color? = nil) {
        self.init(title: title, subtitle: subtitle, symbol: symbol, color: color) { EmptyView() }
    }
}

/// One headline number with a label, used in the dashboard hero.
struct StatTile: View {
    @Environment(\.accessibilityReduceMotionEffective) private var reduce
    var label: String
    var value: String
    var detail: String?
    var symbol: String
    var color: Color = Hue.settings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.cardHue) private var cardHue
    var body: some View {
        let dark = colorScheme == .dark
        let background = Contrast.tinted(color, alpha: Contrast.tileAlpha, context: cardHue, dark: dark)
        let disc = Contrast.solid(Contrast.RGB(color), minimum: Contrast.graphic)
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(spacing: DS.Space.s) {
                Image(systemName: symbol)
                    .font(DS.Font.statBadgeSymbol)
                    .foregroundStyle(disc.ink.color)
                    .frame(width: 20, height: 20)
                    .background(LinearGradient(colors: [disc.fill.color, Hue.deep(disc.fill.color)], startPoint: .top, endPoint: .bottom), in: Circle())
                    .accessibilityHidden(true)
                Text(label)
                    .dsFont(size: DS.Font.statLabelSize, weight: .medium)
                    .foregroundStyle(Contrast.ink(color, on: background, dark: dark).color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(value)
                .dsFont(size: DS.Font.statValueSize, weight: .bold, design: .rounded)
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.numericTextUnlessReduced(reduce))
            if let detail {
                Text(detail)
                    .dsFont(style: .caption2)
                    .foregroundStyle(Contrast.muted(on: background, dark: dark).color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DS.Space.m)
        .padding(.vertical, DS.Inset.tileVertical)
        .background(LinearGradient(colors: [color.opacity(dark ? Contrast.tileAlpha.dark : Contrast.tileAlpha.light), color.opacity(dark ? 0.04 : 0.025)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous).strokeBorder(DS.hairline(dark: dark, increaseContrast: DS.increaseContrast), lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(Self.spokenValue(value: value, detail: detail))
    }
    /// "2.0 h" reads as "2.0 hours" / "2,0 horas"; a dash reads as "not available"; the detail follows.
    static func spokenValue(value: String, detail: String?) -> String {
        let whitespaceNormalized = value.replacingOccurrences(of: DisplayFormat.unitSpace, with: " ")
        let numericNormalized = whitespaceNormalized.replacingOccurrences(of: ",", with: ".")
        let singular = numericNormalized == "1 h" || numericNormalized == "1.0 h"
        let unit = singular ? AppText.LayoutPrimitives.hourUnit : AppText.LayoutPrimitives.hoursUnit
        let spoken = value == "—" || value.isEmpty ? AppText.LayoutPrimitives.notAvailable
            : whitespaceNormalized.replacingOccurrences(of: " h", with: " " + unit)
        return [spoken, detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// Cards of different heights packed into columns: each card goes under the shortest column,
/// so a short card never leaves a hole beside a tall one the way a row-aligned grid does.
/// Placement is greedy in the given order, so card tops never move up as the order advances:
/// the visual reading order stays the saved widget order, and VoiceOver (which follows the
/// subview order) reads the same sequence. Below two comfortable columns it falls back to one.
struct MasonryLayout: Layout {
    var columns = 2
    var spacing: CGFloat = DS.Space.l
    /// Narrower than this per column and the layout uses fewer columns.
    var minColumnWidth: CGFloat = 300

    /// The last arrangement and the width it was made for, so placing reuses the measurement
    /// made while sizing instead of measuring every card twice per layout pass. SwiftUI resets
    /// the cache whenever the subviews change.
    struct Cache {
        var width: CGFloat?
        var arrangement: (frames: [CGRect], height: CGFloat) = ([], 0)
    }
    func makeCache(subviews: Subviews) -> Cache { Cache() }
    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = Cache() }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let width = Self.width(proposal)
        return CGSize(width: width, height: arrangement(width: width, subviews: subviews, cache: &cache).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let arrangement = arrangement(width: bounds.width, subviews: subviews, cache: &cache)
        for (index, frame) in arrangement.frames.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading,
                                  proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }

    private static func width(_ proposal: ProposedViewSize) -> CGFloat {
        guard let width = proposal.width, width.isFinite else { return 720 }
        return max(0, width)
    }

    private func arrangement(width: CGFloat, subviews: Subviews, cache: inout Cache) -> (frames: [CGRect], height: CGFloat) {
        if cache.width == width, cache.arrangement.frames.count == subviews.count { return cache.arrangement }
        let result = arrange(width: width, subviews: subviews)
        cache = Cache(width: width, arrangement: result)
        return result
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (frames: [CGRect], height: CGFloat) {
        let count = Self.columnCount(width: width, maximum: columns, minColumnWidth: minColumnWidth, spacing: spacing)
        let columnWidth = Self.columnWidth(width: width, columns: count, spacing: spacing)
        let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: columnWidth, height: nil)).height }
        return Self.frames(heights: heights, width: width, columns: count, spacing: spacing)
    }

    /// How many columns fit at `minColumnWidth` each, between 1 and `maximum`.
    static func columnCount(width: CGFloat, maximum: Int, minColumnWidth: CGFloat, spacing: CGFloat) -> Int {
        let maximum = max(1, maximum)
        guard width.isFinite, width > 0, minColumnWidth > 0 else { return 1 }
        let fitting = Int(((width + spacing) / (minColumnWidth + spacing)).rounded(.down))
        return min(maximum, max(1, fitting))
    }

    static func columnWidth(width: CGFloat, columns: Int, spacing: CGFloat) -> CGFloat {
        let count = max(1, columns)
        guard width.isFinite else { return 0 }
        return max(0, (width - spacing * CGFloat(count - 1)) / CGFloat(count))
    }

    /// Frames for cards of the given heights, in order, and the total height. Each card goes
    /// where the next card can start highest up (an empty column starts at 0, a used one a gap
    /// below its last card); ties go to the leftmost column. That start only ever moves down,
    /// so tops follow the order even with zero-height cards. Negative or non-finite heights
    /// are treated as zero.
    static func frames(heights: [CGFloat], width: CGFloat, columns: Int, spacing: CGFloat) -> (frames: [CGRect], height: CGFloat) {
        let count = max(1, columns)
        let gap = spacing.isFinite ? max(0, spacing) : 0
        let columnWidth = columnWidth(width: width, columns: count, spacing: gap)
        var bottoms = Array(repeating: CGFloat(0), count: count)
        // Where the next card in each column would start.
        var starts = Array(repeating: CGFloat(0), count: count)
        var frames: [CGRect] = []
        frames.reserveCapacity(heights.count)
        for raw in heights {
            let height = raw.isFinite ? max(0, raw) : 0
            var column = 0
            for candidate in 1..<count where starts[candidate] < starts[column] { column = candidate }
            let y = starts[column]
            frames.append(CGRect(x: CGFloat(column) * (columnWidth + gap), y: y, width: columnWidth, height: height))
            bottoms[column] = y + height
            starts[column] = y + height + gap
        }
        return (frames, bottoms.max() ?? 0)
    }
}

/// A labelled progress bar toward a fixed count, for things that are still being collected.
/// The count is shown as text too, so the bar's colour and length are never the only signal.
struct CollectingProgress: View {
    var label: String
    var done: Int
    var total: Int
    var color: Color
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.cardHue) private var cardHue

    /// Clamped numbers for display: `shown` is within 0...total and `fraction` within 0...1.
    static func counts(done: Int, total: Int) -> (shown: Int, total: Int, fraction: Double) {
        let total = max(0, total)
        let shown = min(max(0, done), total)
        return (shown, total, total > 0 ? Double(shown) / Double(total) : 0)
    }

    var body: some View {
        let dark = colorScheme == .dark
        let counts = Self.counts(done: done, total: total)
        let background = Contrast.cardBackground(hue: cardHue, dark: dark)
        let fill = Contrast.readable(Contrast.RGB(color), on: background, minimum: Contrast.graphic, dark: dark)
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).dsFont(style: .caption, weight: .medium)
                Spacer(minLength: DS.Space.s)
                Text(AppText.LayoutPrimitives.daysShown(shown: counts.shown, total: counts.total)).dsFont(style: .caption).monospacedDigit()
                    .foregroundStyle(Contrast.muted(on: background, dark: dark).color)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(DS.insetFill(dark: dark))
                    Capsule()
                        .fill(fill.color)
                        .frame(width: counts.fraction > 0 ? min(proxy.size.width, max(6, proxy.size.width * counts.fraction)) : 0)
                }
            }
            .frame(height: 6)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(AppText.LayoutPrimitives.daysCollected(shown: counts.shown, total: counts.total))
    }
}

/// Chips laid out left to right at their own ideal width, wrapping to a new line when the next
/// one would not fit (relay5 R5-2). A fixed-column grid gives every chip the same width, so a long
/// translated name ("Tempo até à carga completa / restante") truncates while short ones waste
/// space; here a chip only ever gets less than its ideal width when it is wider than the whole
/// line, and then it wraps rather than truncating. Subview order is reading order for VoiceOver.
struct FlowLayout: Layout {
    var spacing: CGFloat = DS.Space.s
    var lineSpacing: CGFloat = DS.Space.s

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? .greatestFiniteMagnitude
        let result = Self.frames(sizes: sizes(subviews, maxWidth: width), maxWidth: width, spacing: spacing, lineSpacing: lineSpacing)
        let used = result.frames.map(\.maxX).max() ?? 0
        return CGSize(width: width == .greatestFiniteMagnitude ? used : width, height: result.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = Self.frames(sizes: sizes(subviews, maxWidth: bounds.width), maxWidth: bounds.width, spacing: spacing, lineSpacing: lineSpacing)
        for (index, frame) in result.frames.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading,
                                  proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }

    /// Ideal size, but never wider than the line: an over-long chip is asked for its height at
    /// the line width so its text wraps instead of being cut off.
    private func sizes(_ subviews: Subviews, maxWidth: CGFloat) -> [CGSize] {
        subviews.map { subview in
            let ideal = subview.sizeThatFits(.unspecified)
            guard ideal.width > maxWidth else { return ideal }
            return CGSize(width: maxWidth, height: subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil)).height)
        }
    }

    /// Pure placement, shared with the harness: greedy left-to-right lines, each item at its
    /// given size (clamped to the line width), lines as tall as their tallest item.
    static func frames(sizes: [CGSize], maxWidth: CGFloat, spacing: CGFloat, lineSpacing: CGFloat) -> (frames: [CGRect], height: CGFloat) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0
        for size in sizes {
            let width = min(size.width, maxWidth)
            if x > 0, x + width > maxWidth {
                y += lineHeight + lineSpacing
                x = 0; lineHeight = 0
            }
            frames.append(CGRect(x: x, y: y, width: width, height: size.height))
            x += width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return (frames, frames.isEmpty ? 0 : y + lineHeight)
    }
}
