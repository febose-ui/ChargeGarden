import SwiftUI

// Width-adaptive containers that never rebuild their content.
//
// `ViewThatFits` owns one copy of the content per candidate and instantiates a candidate each
// time it is asked about a different width. A surrounding stack probes its children at zero,
// infinite and final widths on every layout pass, so the candidates were torn down and recreated
// for every battery reading: measured at 67% of a live dashboard update. These layouts keep one
// set of views and only move them.

/// The `Layout` default answers alignment queries by placing every child and merging their guides.
/// Enclosing stacks ask on each pass (22% of a live dashboard update) although no caller aligns to
/// a guide inside these containers, so they answer that they have none.
protocol UnalignedLayout: Layout {}
extension UnalignedLayout {
    func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGFloat? { nil }
    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGFloat? { nil }
}

/// Fills whatever space it is offered without measuring its content. A stack asks a flexible child
/// how small and how large it can get, and a `ScrollView` answers by laying out its whole page at
/// each of those widths; for a page that always fills its container that work is thrown away.
struct FillingLayout: UnalignedLayout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews { subview.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size)) }
    }
}

/// Children in one row when their natural widths fit, otherwise stacked and leading-aligned.
struct AdaptiveRow: UnalignedLayout {
    var spacing: CGFloat
    var stackedSpacing: CGFloat
    var alignment: VerticalAlignment = .center
    /// Pushes the last child to the trailing edge, as a `Spacer` before it would.
    var pinsLastToTrailing = false

    struct Cache { var natural: [CGSize] }
    func makeCache(subviews: Subviews) -> Cache { Cache(natural: subviews.map { $0.sizeThatFits(.unspecified) }) }
    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = makeCache(subviews: subviews) }

    /// A nil width asks for the natural size, which is always the row.
    static func fitsInRow(widths: [CGFloat], spacing: CGFloat, available: CGFloat?) -> Bool {
        guard let available else { return true }
        return rowWidth(widths: widths, spacing: spacing) <= available
    }
    static func rowWidth(widths: [CGFloat], spacing: CGFloat) -> CGFloat {
        widths.reduce(0, +) + spacing * CGFloat(max(0, widths.count - 1))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let widths = cache.natural.map(\.width)
        if Self.fitsInRow(widths: widths, spacing: spacing, available: proposal.width) {
            let row = Self.rowWidth(widths: widths, spacing: spacing)
            return CGSize(width: pinsLastToTrailing ? proposal.width ?? row : row, height: cache.natural.map(\.height).max() ?? 0)
        }
        let sizes = subviews.map { $0.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) }
        return CGSize(width: sizes.map(\.width).max() ?? 0,
                      height: sizes.map(\.height).reduce(0, +) + stackedSpacing * CGFloat(max(0, sizes.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        // The proposal, not the bounds, decided the arrangement: a stack narrower than its
        // proposal must not be re-read as a row (or the reverse) while placing.
        let available = proposal.width.map { max($0, bounds.width) }
        if Self.fitsInRow(widths: cache.natural.map(\.width), spacing: spacing, available: available) {
            var x = bounds.minX
            for (index, subview) in subviews.enumerated() {
                let size = cache.natural[index]
                if pinsLastToTrailing, index > 0, index == subviews.count - 1 { x = bounds.maxX - size.width }
                let y = alignment == .top ? bounds.minY : bounds.minY + (bounds.height - size.height) / 2
                subview.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            return
        }
        var y = bounds.minY
        let width = proposal.width ?? bounds.width
        for subview in subviews {
            let childProposal = ProposedViewSize(width: width, height: nil)
            subview.place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading, proposal: childProposal)
            y += subview.sizeThatFits(childProposal).height + stackedSpacing
        }
    }
}

/// Equal-width columns: the first entry of `columnOptions` whose columns can all hold the widest
/// natural child, else the last entry. Children keep their identity when the count changes.
struct AdaptiveColumns: UnalignedLayout {
    var columnOptions: [Int]
    var minColumnWidth: CGFloat = 0
    var spacing: CGFloat = DS.Space.s
    /// nil uses the column spacing between rows too.
    var rowSpacing: CGFloat? = nil
    var topAligned = false

    struct Cache { var natural: [CGFloat] }
    func makeCache(subviews: Subviews) -> Cache { Cache(natural: subviews.map { $0.sizeThatFits(.unspecified).width }) }
    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = makeCache(subviews: subviews) }

    static func columns(natural: [CGFloat], options: [Int], minColumnWidth: CGFloat, spacing: CGFloat, available: CGFloat?) -> Int {
        let fallback = max(1, options.last ?? 1)
        guard let available else { return max(1, options.first ?? 1) }
        for option in options.dropLast() where option > 0 {
            let row = natural.prefix(option).map { max($0, minColumnWidth) }.reduce(0, +) + spacing * CGFloat(option - 1)
            if row <= available { return option }
        }
        return fallback
    }

    private func rows(width: CGFloat, columns: Int, subviews: Subviews) -> (columnWidth: CGFloat, heights: [CGFloat], sizes: [CGSize]) {
        let columnWidth = max(0, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        let sizes = subviews.map { $0.sizeThatFits(ProposedViewSize(width: columnWidth, height: nil)) }
        let heights = stride(from: 0, to: sizes.count, by: columns).map { start in
            sizes[start..<min(start + columns, sizes.count)].map(\.height).max() ?? 0
        }
        return (columnWidth, heights, sizes)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let count = Self.columns(natural: cache.natural, options: columnOptions, minColumnWidth: minColumnWidth, spacing: spacing, available: proposal.width)
        let natural = cache.natural.map { max($0, minColumnWidth) }.prefix(count).reduce(0, +) + spacing * CGFloat(count - 1)
        let proposed = proposal.width ?? natural
        let layout = rows(width: proposed.isFinite ? proposed : natural, columns: count, subviews: subviews)
        return CGSize(width: proposed, height: layout.heights.reduce(0, +) + (rowSpacing ?? spacing) * CGFloat(max(0, layout.heights.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let count = Self.columns(natural: cache.natural, options: columnOptions, minColumnWidth: minColumnWidth, spacing: spacing, available: bounds.width)
        let layout = rows(width: bounds.width, columns: count, subviews: subviews)
        var y = bounds.minY
        for (row, height) in layout.heights.enumerated() {
            for column in 0..<count {
                let index = row * count + column
                guard index < subviews.count else { break }
                subviews[index].place(at: CGPoint(x: bounds.minX + CGFloat(column) * (layout.columnWidth + spacing), y: topAligned ? y : y + (height - layout.sizes[index].height) / 2),
                                      anchor: .topLeading, proposal: ProposedViewSize(width: layout.columnWidth, height: layout.sizes[index].height))
            }
            y += height + (rowSpacing ?? spacing)
        }
    }
}

/// The settings card's summary, divider and controls, in order: one row when both halves fit,
/// otherwise the summary above the controls with no divider.
struct SummaryControlsLayout: UnalignedLayout {
    static let minimumSummaryWidth: CGFloat = 185
    static let minimumControlsWidth: CGFloat = 330
    var columnSpacing: CGFloat = 18
    var rowSpacing = DS.Space.m

    struct Cache { var rowWidth: CGFloat }
    func makeCache(subviews: Subviews) -> Cache {
        guard subviews.count == 3 else { return Cache(rowWidth: 0) }
        let natural = subviews.map { $0.sizeThatFits(.unspecified).width }
        return Cache(rowWidth: 205 + natural[1] + max(Self.minimumControlsWidth, natural[2]) + columnSpacing * 2)
    }
    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = makeCache(subviews: subviews) }

    private func frames(width: CGFloat, subviews: Subviews, cache: Cache) -> (frames: [CGRect], height: CGFloat) {
        func size(_ index: Int, _ width: CGFloat) -> CGSize { subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)) }
        guard cache.rowWidth <= width else {
            let summary = size(0, width), controls = size(2, width)
            return ([CGRect(x: 0, y: 0, width: width, height: summary.height), .zero,
                     CGRect(x: 0, y: summary.height + rowSpacing, width: width, height: controls.height)],
                    summary.height + rowSpacing + controls.height)
        }
        let divider = subviews[1].sizeThatFits(.unspecified)
        let shared = width - divider.width - columnSpacing * 2
        let summary = size(0, shared / 2)
        let summaryWidth = max(Self.minimumSummaryWidth, summary.width)
        let controlsWidth = max(Self.minimumControlsWidth, shared - summaryWidth)
        let controls = size(2, controlsWidth)
        let height = max(summary.height, divider.height, controls.height)
        return ([CGRect(x: 0, y: (height - summary.height) / 2, width: summaryWidth, height: summary.height),
                 CGRect(x: summaryWidth + columnSpacing, y: (height - divider.height) / 2, width: divider.width, height: divider.height),
                 CGRect(x: summaryWidth + divider.width + columnSpacing * 2, y: (height - controls.height) / 2, width: controlsWidth, height: controls.height)],
                height)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        guard subviews.count == 3 else { return .zero }
        let reported = proposal.width ?? cache.rowWidth
        return CGSize(width: reported, height: frames(width: reported.isFinite ? reported : cache.rowWidth, subviews: subviews, cache: cache).height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        guard subviews.count == 3 else { return }
        for (index, frame) in frames(width: bounds.width, subviews: subviews, cache: cache).frames.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading,
                                  proposal: ProposedViewSize(frame.size))
        }
    }
}

/// The hero's charge-limit controls and presets, in order: limit controls, presets label,
/// presets. Side by side when both halves fit; otherwise stacked, where the presets follow
/// directly under the slider and need no label of their own.
struct HeroControlsLayout: UnalignedLayout {
    static let minimumLimitWidth: CGFloat = 300
    static let minimumPresetWidth: CGFloat = 320
    var columnSpacing = DS.Space.xl
    var rowSpacing: CGFloat = 10

    struct Cache { var limitWidth: CGFloat; var presetWidth: CGFloat }
    func makeCache(subviews: Subviews) -> Cache {
        guard subviews.count == 3 else { return Cache(limitWidth: 0, presetWidth: 0) }
        let natural = subviews.map { $0.sizeThatFits(.unspecified).width }
        return Cache(limitWidth: max(Self.minimumLimitWidth, natural[0]), presetWidth: max(Self.minimumPresetWidth, natural[1], natural[2]))
    }
    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = makeCache(subviews: subviews) }

    /// Column widths for the side-by-side arrangement, or nil when the controls must stack.
    static func columns(width: CGFloat, limitWidth: CGFloat, presetWidth: CGFloat, spacing: CGFloat) -> (limit: CGFloat, presets: CGFloat)? {
        guard width.isFinite, limitWidth + spacing + presetWidth <= width else { return nil }
        let presets = max(minimumPresetWidth, (width - spacing) / 2)
        return (width - spacing - presets, presets)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        guard subviews.count == 3 else { return .zero }
        let natural = cache.limitWidth + columnSpacing + cache.presetWidth
        let width = proposal.width.map { $0.isFinite ? $0 : natural } ?? natural
        func height(_ index: Int, _ width: CGFloat) -> CGFloat { subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        let reported = proposal.width ?? natural
        if let columns = Self.columns(width: width, limitWidth: cache.limitWidth, presetWidth: cache.presetWidth, spacing: columnSpacing) {
            return CGSize(width: reported, height: max(height(0, columns.limit), height(1, columns.presets) + rowSpacing + height(2, columns.presets)))
        }
        return CGSize(width: reported, height: height(0, width) + rowSpacing + height(2, width))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        guard subviews.count == 3 else { return }
        func place(_ index: Int, x: CGFloat, y: CGFloat, width: CGFloat) -> CGFloat {
            let proposal = ProposedViewSize(width: width, height: nil)
            subviews[index].place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: proposal)
            return subviews[index].sizeThatFits(proposal).height
        }
        if let columns = Self.columns(width: bounds.width, limitWidth: cache.limitWidth, presetWidth: cache.presetWidth, spacing: columnSpacing) {
            _ = place(0, x: bounds.minX, y: bounds.minY, width: columns.limit)
            let x = bounds.minX + columns.limit + columnSpacing
            let label = place(1, x: x, y: bounds.minY, width: columns.presets)
            _ = place(2, x: x, y: bounds.minY + label + rowSpacing, width: columns.presets)
        } else {
            let limit = place(0, x: bounds.minX, y: bounds.minY, width: bounds.width)
            subviews[1].place(at: bounds.origin, anchor: .topLeading, proposal: .zero)
            _ = place(2, x: bounds.minX, y: bounds.minY + limit + rowSpacing, width: bounds.width)
        }
    }
}

/// Shows the first child whose natural width fits and collapses the others to nothing. Unlike
/// `ViewThatFits` every child stays alive, so switching or probing costs a measurement, not a
/// rebuild. Give each child `.collapsible()`; the last child is the fallback.
struct FirstFitting: UnalignedLayout {
    struct Cache { var natural: [CGSize?] }
    func makeCache(subviews: Subviews) -> Cache { Cache(natural: Array(repeating: nil, count: subviews.count)) }
    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = makeCache(subviews: subviews) }

    /// Measures lazily: narrower candidates are never sized while a wider one fits.
    private func choice(_ available: CGFloat?, _ subviews: Subviews, _ cache: inout Cache) -> Int? {
        for index in subviews.indices {
            let size = cache.natural[index] ?? subviews[index].sizeThatFits(.unspecified)
            cache.natural[index] = size
            if index == subviews.count - 1 || size.width <= available ?? .infinity { return index }
        }
        return nil
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        guard let index = choice(proposal.width, subviews, &cache) else { return .zero }
        return subviews[index].sizeThatFits(proposal)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        guard let chosen = choice(proposal.width.map { max($0, bounds.width) }, subviews, &cache) else { return }
        for index in subviews.indices {
            subviews[index].place(at: bounds.origin, anchor: .topLeading, proposal: index == chosen ? ProposedViewSize(bounds.size) : .zero)
        }
    }
}

/// Passes every proposal through except zero, which it accepts exactly.
private struct CollapsibleLayout: UnalignedLayout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal == .zero ? .zero : subviews.first?.sizeThatFits(proposal) ?? .zero
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: proposal)
    }
}

extension View {
    /// Lets a layout shrink this view to nothing (clipped) while its natural size stays intact.
    func collapsible() -> some View {
        CollapsibleLayout { self }.clipped()
    }
}
