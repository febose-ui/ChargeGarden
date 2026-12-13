#if SELF_TEST
import Foundation

/// Deterministic scanner-core regressions for the popover accessibility matrix. The renderer
/// produces hosted view-tree measurements; these checks pin the pure failure rules without
/// creating an application, window, status item or view host.
@MainActor func swarmPopoverAX5ScannerChecks() {
    func source(_ name: String) -> String {
        (try? String(contentsOf: URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("NativeApp").appendingPathComponent(name), encoding: .utf8)) ?? ""
    }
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

    let unscrollableScroll = LayoutScanScrollView(id: "fixed", viewport: LayoutScanRect(x: 0, y: 0, width: 344, height: 200),
                                                  document: LayoutScanRect(x: 0, y: 0, width: 344, height: 180),
                                                  visibleDocument: LayoutScanRect(x: 0, y: 0, width: 344, height: 180))
    let verticallyClipped = LayoutScanReport(cell: "vertical-clip", root: root, controls: [
        control("clipped-bottom", LayoutScanRect(x: 20, y: 170, width: 90, height: 30), scrollID: "fixed"),
    ], scrollViews: [unscrollableScroll], texts: [])
    expect(LayoutScanEvaluator.violations(for: verticallyClipped).contains { $0.rule == "control-scroll-unreachable" },
           "popover ax5 scanner: flags a control clipped vertically when its document cannot scroll")

    let wideScroll = LayoutScanScrollView(id: "wide", viewport: LayoutScanRect(x: 0, y: 0, width: 344, height: 200),
                                          document: LayoutScanRect(x: 0, y: 0, width: 520, height: 600),
                                          visibleDocument: LayoutScanRect(x: 0, y: 0, width: 344, height: 200))
    let horizontallyClipped = LayoutScanReport(cell: "horizontal-clip", root: root, controls: [
        control("clipped-right", LayoutScanRect(x: 390, y: 500, width: 90, height: 30), scrollID: "wide"),
    ], scrollViews: [wideScroll], texts: [])
    expect(LayoutScanEvaluator.violations(for: horizontallyClipped).contains { $0.rule == "control-scroll-unreachable" },
           "popover ax5 scanner: flags horizontal overflow in a vertically scrolling popover")

    let display700 = CGSize(width: 1440, height: 700)
    expect(PopoverLayout.size(on: display700) == CGSize(width: 344, height: 320),
           "popover ax5 sizing: default Dynamic Type keeps the inherited 344x320 contract")
    expect(PopoverLayout.size(on: display700, typeSize: .large) == CGSize(width: 344, height: 320),
           "popover ax5 sizing: explicit large size is byte-layout identical to the inherited default")
    expect(PopoverLayout.size(on: display700, typeSize: .accessibility5) == CGSize(width: 344, height: 504),
           "popover ax5 sizing: accessibility5 grows to the 72 percent small-display cap")
    expect(PopoverLayout.size(on: CGSize(width: 1440, height: 900), typeSize: .accessibility5) == CGSize(width: 344, height: 528),
           "popover ax5 sizing: accessibility5 uses its proportional height when the display permits")
    expect(PopoverLayout.size(on: CGSize(width: 1440, height: 700), typeSize: .xLarge).height == 320,
           "popover ax5 sizing: non-accessibility large text sizes do not grow the popover shell")

    let platformAndStrip = LayoutScanReport(cell: "platform", root: root, controls: [
        LayoutScanControl(id: "native", className: "AppKitPlatformViewHost<PlatformViewRepresentableAdaptor<SystemSlider>>", rect: LayoutScanRect(x: 20, y: 20, width: 296, height: 14), scrollID: nil, enabled: true),
        control("strip", LayoutScanRect(x: 0, y: 308, width: 344, height: 12)),
    ], scrollViews: [], texts: [])
    expect(LayoutScanEvaluator.violations(for: platformAndStrip).isEmpty,
           "popover ax5 scanner: platform-standard native hosts and redundant full-width strip are not misclassified as compact custom targets")

    expect(PopoverLayout.scaledControlRowHeight(for: .xSmall) == 24,
           "popover ax5 hit targets: extra-small text never shrinks circular header controls below 24 pt")
    expect(PopoverLayout.scaledControlRowHeight(for: .large) == 28,
           "popover ax5 hit targets: default circular header control size remains exactly 28 pt")

    let renderer = rendererSource()
    expect(renderer.contains("popover-matrix") && renderer.contains("LayoutScanEvaluator.violations"),
           "popover ax5 scanner: offscreen renderer has a popover matrix mode wired to the evaluator")
    expect(renderer.contains("DynamicTypeSize.allCases") && renderer.contains("accessibility5"),
           "popover ax5 scanner: matrix covers every Dynamic Type size through accessibility5")
    let popoverSource = source("Popover.swift")
    expect(popoverSource.contains("typeSize.isAccessibilitySize") && popoverSource.contains("accessibilityMaximumHeight") && popoverSource.contains("preferredSize.height * DS.Font.typeScale(typeSize)"),
           "popover ax5 sizing: popover shell growth is proportional and limited to accessibility sizes")
    expect(popoverSource.contains("preferredSizeChange") && popoverSource.contains("onChange(of: dynamicTypeSize)"),
           "popover ax5 sizing: real popover reports Dynamic Type resolved size back to its NSPopover")
    for fragment in ["english", "portuguese", "light", "dark", "reduceTransparency", "increaseContrast", "calibrating", "all-widgets", "longest-titles"] {
        expect(renderer.contains(fragment), "popover ax5 scanner: matrix source includes \(fragment)")
    }
    for fragment in ["surface-matrix-manifest.json", "scanReferencePage", "scanOnboarding", "surfacePages", "\"menubar\"", "\"help\"", "\"sleep\""] {
        expect(renderer.contains(fragment), "popover ax5 scanner: reference/onboarding surface matrix includes \(fragment)")
    }
    let controlStyles = source("ControlStyles.swift")
    expect(controlStyles.contains("struct AccessibleDisclosureGroup") && controlStyles.contains(".frame(minHeight: 24)"),
           "popover ax5 hit targets: disclosure headers expose a 24 pt-or-larger pointer target")
    let settingsGeneral = source("SettingsGeneral.swift")
    expect(settingsGeneral.contains("AccessibleDisclosureGroup(title: AppText.ReferenceLayout.diagnostics") && settingsGeneral.contains(".frame(minHeight: 24)"),
           "popover ax5 hit targets: diagnostics disclosure and menu metric rows keep 24 pt targets")
    expect(!source("SettingsEnergy.swift").contains(" DisclosureGroup(") && !source("PopoverEditing.swift").contains(" DisclosureGroup("),
           "popover ax5 hit targets: sub-24 pt native disclosure chevrons are not reintroduced")
}
#endif
