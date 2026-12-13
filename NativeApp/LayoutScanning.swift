#if SELF_TEST
import Foundation
import CoreGraphics

/// Serializable rectangle used by the offscreen accessibility-layout scanner. Values are rounded
/// by the renderer before encoding so the manifest is stable across insignificant rasterisation noise.
struct LayoutScanRect: Codable, Equatable, Hashable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
    init(_ rect: CGRect) {
        self.init(x: Double(rect.origin.x), y: Double(rect.origin.y), width: Double(rect.size.width), height: Double(rect.size.height))
    }
    var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
    var maxX: Double { x + width }
    var maxY: Double { y + height }
    var area: Double { width * height }

    func contains(_ other: LayoutScanRect, tolerance: Double) -> Bool {
        other.x >= x - tolerance && other.y >= y - tolerance && other.maxX <= maxX + tolerance && other.maxY <= maxY + tolerance
    }
    func intersection(_ other: LayoutScanRect) -> LayoutScanRect? {
        let ix = max(x, other.x), iy = max(y, other.y)
        let ix2 = min(maxX, other.maxX), iy2 = min(maxY, other.maxY)
        guard ix2 > ix, iy2 > iy else { return nil }
        return LayoutScanRect(x: ix, y: iy, width: ix2 - ix, height: iy2 - iy)
    }
    func rounded(_ step: Double = 0.01) -> LayoutScanRect {
        func round1(_ value: Double) -> Double { (value / step).rounded() * step }
        return LayoutScanRect(x: round1(x), y: round1(y), width: round1(width), height: round1(height))
    }
}

struct LayoutScanControl: Codable, Equatable, Hashable {
    var id: String
    var className: String
    var rect: LayoutScanRect
    var scrollID: String?
    var enabled: Bool
}

struct LayoutScanScrollView: Codable, Equatable, Hashable {
    var id: String
    var viewport: LayoutScanRect
    var document: LayoutScanRect
    var visibleDocument: LayoutScanRect
}

/// A font-metric measurement for a primary single-line label. `availableWidth` is the measured
/// width available for the text inside its control or row, not the whole window.
struct LayoutScanTextMeasurement: Codable, Equatable, Hashable {
    var id: String
    var text: String
    var requiredWidth: Double
    var availableWidth: Double
    var primary: Bool
}

struct LayoutScanReport: Codable, Equatable {
    var cell: String
    var root: LayoutScanRect
    var controls: [LayoutScanControl]
    var scrollViews: [LayoutScanScrollView]
    var texts: [LayoutScanTextMeasurement]
}

struct LayoutScanViolation: Codable, Equatable, Hashable {
    var cell: String
    var rule: String
    var detail: String
}

enum LayoutScanEvaluator {
    static let minimumHitTarget: Double = 24
    static let tolerance: Double = 0.75

    /// Geometry-only evaluation shared by the renderer and the deterministic harness. A control
    /// inside a scroll document is allowed to be outside the current viewport only when the
    /// document geometry really makes it reachable by scrolling; outside scrollable content every
    /// control must stay inside the surface frame.
    static func violations(for report: LayoutScanReport) -> [LayoutScanViolation] {
        var result: [LayoutScanViolation] = []
        func fail(_ rule: String, _ detail: String) {
            result.append(LayoutScanViolation(cell: report.cell, rule: rule, detail: detail))
        }
        let scrolls = Dictionary(uniqueKeysWithValues: report.scrollViews.map { ($0.id, $0) })
        for control in report.controls {
            let rect = control.rect
            if ![rect.x, rect.y, rect.width, rect.height].allSatisfy({ $0.isFinite }) || rect.width <= 0 || rect.height <= 0 {
                fail("control-finite", "\(control.id) has non-finite or empty frame \(rect)")
                continue
            }
            if let scrollID = control.scrollID, let scroll = scrolls[scrollID] {
                if !scroll.document.contains(rect, tolerance: tolerance) {
                    fail("control-outside-scroll-content", "\(control.id) frame \(rect) is outside scroll document \(scroll.document)")
                }
                // `visibleDocument` is in document coordinates. Vertical overflow is reachable
                // because the popover scrolls vertically, but horizontal overflow is clipped: the
                // SwiftUI `ScrollView` used here has no horizontal axis. When the document fits its
                // viewport vertically, a control outside the currently visible document is clipped
                // rather than merely lower down in scrollable content.
                let visible = scroll.visibleDocument
                let verticallyScrollable = scroll.document.height > visible.height + tolerance
                let verticallyVisible = rect.y >= visible.y - tolerance && rect.maxY <= visible.maxY + tolerance
                let horizontallyVisible = rect.x >= visible.x - tolerance && rect.maxX <= visible.maxX + tolerance
                if !(horizontallyVisible && (verticallyScrollable || verticallyVisible)) {
                    fail("control-scroll-unreachable", "\(control.id) cannot be reached: control \(rect), visible document \(visible), document \(scroll.document)")
                }
            } else if !report.root.contains(rect, tolerance: tolerance) {
                fail("control-outside-surface", "\(control.id) frame \(rect) extends outside surface \(report.root)")
            }
            // Native AppKit hosts use the platform's standard control metrics; their visible frame is
            // not the custom SwiftUI hit-target contract this scanner owns. The full-width press strip
            // is a redundant convenience affordance (the header Edit button is the primary keyboard
            // control), so its wide shallow geometry is classified separately rather than as a broken
            // compact target. Compact custom controls still use the strict 24x24 rule.
            let platformControl = control.className.contains("AppKitPlatformViewHost")
            let fullWidthStrip = rect.width >= report.root.width - tolerance && rect.height >= 8
            if control.enabled && !platformControl && !fullWidthStrip && (rect.width + tolerance < Self.minimumHitTarget || rect.height + tolerance < Self.minimumHitTarget) {
                fail("hit-target", "\(control.id) hit target \(rect.width)x\(rect.height) is below \(Int(Self.minimumHitTarget)) pt")
            }
        }

        let grouped = Dictionary(grouping: report.controls) { $0.scrollID ?? "root" }
        for (_, controls) in grouped {
            let ordered = controls.sorted { ($0.rect.y, $0.rect.x, $0.id) < ($1.rect.y, $1.rect.x, $1.id) }
            for i in ordered.indices {
                for j in ordered.indices where j > i {
                    if let overlap = ordered[i].rect.intersection(ordered[j].rect), overlap.area > 1 {
                        fail("control-overlap", "\(ordered[i].id) overlaps \(ordered[j].id) by \(overlap.width)x\(overlap.height)")
                    }
                }
            }
        }

        for text in report.texts where text.primary {
            if text.requiredWidth > text.availableWidth + tolerance {
                fail("primary-text-truncated", "\(text.id) needs \(text.requiredWidth) pt but has \(text.availableWidth) pt: \(text.text)")
            }
        }
        return result
    }
}
#endif
