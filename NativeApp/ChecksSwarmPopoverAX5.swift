#if SELF_TEST
import Foundation

/// Deterministic scanner-core regressions for the popover accessibility matrix. The renderer
/// produces hosted view-tree measurements; these checks pin the pure failure rules without
/// creating an application, window, status item or view host.
@MainActor func swarmPopoverAX5ScannerChecks() {
    let root = LayoutScanRect(x: 0, y: 0, width: 344, height: 320)
    let scroll = LayoutScanScrollView(id: "s", viewport: LayoutScanRect(x: 0, y: 0, width: 344, height: 200),
                                      document: LayoutScanRect(x: 0, y: 0, width: 344, height: 600),
                                      visibleDocument: LayoutScanRect(x: 0, y: 0, width: 344, height: 200))
    func control(_ id: String, _ rect: LayoutScanRect, scrollID: String? = nil, enabled: Bool = true) -> LayoutScanControl {
        LayoutScanControl(id: id, className: "fixture", rect: rect, scrollID: scrollID, enabled: enabled)
    }
    let good = LayoutScanReport(cell: "good", root: root, controls: [
        control("header", LayoutScanRect(x: 280, y: 8, width: 46, height: 46)),
        control("action", LayoutScanRect(x: 20, y: 500, width: 90, height: 31), scrollID: "s"),
    ], scrollViews: [scroll], texts: [
        LayoutScanTextMeasurement(id: "action", text: "Stop Charging", requiredWidth: 84, availableWidth: 90, primary: true)
    ])
    expect(LayoutScanEvaluator.violations(for: good).isEmpty, "popover ax5 scanner: reachable non-overlapping controls pass")

    let clipped = LayoutScanReport(cell: "clipped", root: root, controls: [
        control("outside", LayoutScanRect(x: 320, y: 4, width: 40, height: 30)),
        control("small", LayoutScanRect(x: 20, y: 20, width: 40, height: 12)),
        control("a", LayoutScanRect(x: 20, y: 100, width: 80, height: 30), scrollID: "s"),
        control("b", LayoutScanRect(x: 30, y: 110, width: 80, height: 30), scrollID: "s"),
    ], scrollViews: [scroll], texts: [
        LayoutScanTextMeasurement(id: "primary", text: "Parar carga", requiredWidth: 120, availableWidth: 80, primary: true),
        LayoutScanTextMeasurement(id: "secondary", text: "detail", requiredWidth: 120, availableWidth: 80, primary: false),
    ])
    let rules = Set(LayoutScanEvaluator.violations(for: clipped).map(\.rule))
    expect(rules.contains("control-outside-surface"), "popover ax5 scanner: flags a control outside the surface")
    expect(rules.contains("hit-target"), "popover ax5 scanner: flags a sub-24 pt hit target")
    expect(rules.contains("control-overlap"), "popover ax5 scanner: flags overlapping controls")
    expect(rules.contains("primary-text-truncated"), "popover ax5 scanner: flags primary text that cannot fit")
    expect(!rules.contains("secondary"), "popover ax5 scanner: secondary text measurements do not use the primary-label rule")

    let renderer = rendererSource()
    expect(renderer.contains("popover-matrix") && renderer.contains("LayoutScanEvaluator.violations"),
           "popover ax5 scanner: offscreen renderer has a popover matrix mode wired to the evaluator")
    expect(renderer.contains("DynamicTypeSize.allCases") && renderer.contains("accessibility5"),
           "popover ax5 scanner: matrix covers every Dynamic Type size through accessibility5")
    for fragment in ["english", "portuguese", "light", "dark", "reduceTransparency", "increaseContrast", "calibrating", "all-widgets", "longest-titles"] {
        expect(renderer.contains(fragment), "popover ax5 scanner: matrix source includes \(fragment)")
    }
}
#endif
