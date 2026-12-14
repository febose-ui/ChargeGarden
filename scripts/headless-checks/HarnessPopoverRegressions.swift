import Foundation
import SwiftUI
import AppKit
import Combine

/// Popover header actions are small circular controls at the default size, but they must not stay
/// fixed there when accessibility text is enlarged. The hit target and visible circle use the same
/// manual scale as the glyphs and settings switches; default layout is bit-for-bit unchanged.
func popoverControlScalingRegression() {
    expect(abs(PopoverLayout.scaledControlRowHeight(for: .large) - 28) < 0.001,
           "popover control scaling: default side remains exactly 28 pt")
    expect(abs(PopoverLayout.scaledControlRowHeight(for: .accessibility5) - 46.2) < 0.001,
           "popover control scaling: accessibility-5 side grows exactly with the 1.65 type scale")
    expect(PopoverLayout.scaledControlRowHeight(for: .xSmall) < PopoverLayout.scaledControlRowHeight(for: .large),
           "popover control scaling: smaller type sizes use the same proportional contract")
    guard let text = try? String(contentsOfFile: "NativeApp/Popover.swift", encoding: .utf8) else {
        expect(false, "popover control scaling: Popover.swift is readable")
        return
    }
    expect(text.contains("@Environment(\\.dynamicTypeSize) private var dynamicTypeSize") && text.contains("let controlSide = PopoverLayout.scaledControlRowHeight(for: dynamicTypeSize)"),
           "popover control scaling: header reads the environment and derives one scaled side")
    expect(!text.contains(".frame(width: PopoverLayout.controlRowHeight, height: PopoverLayout.controlRowHeight)"),
           "popover control scaling: circular header buttons no longer use the fixed 28 pt frame")
    expect(text.contains(".frame(width: controlSide, height: controlSide)"), "popover control scaling: circular header buttons use the scaled frame")
}

/// The popover's only tap-only interaction is its edit handle. It must also be in the keyboard
/// focus chain, visibly show focus, and activate with Space or Return while retaining the VoiceOver action.
func popoverKeyboardEditingRegression() {
    guard let text = try? String(contentsOfFile: "NativeApp/Popover.swift", encoding: .utf8) else {
        expect(false, "popover keyboard: Popover.swift is readable")
        return
    }
    expect(text.contains("@FocusState private var editHandleFocused"), "popover keyboard: edit handle focus state exists")
    expect(text.contains(".focusable()") && text.contains(".focused($editHandleFocused)"), "popover keyboard: edit handle is in the keyboard focus chain")
    expect(text.contains(".onKeyPress(keys: [.space, .return])"), "popover keyboard: Space and Return activate edit mode")
    expect(text.contains("strokeBorder(editHandleFocused ? model.accentColor : Color.clear"), "popover keyboard: edit handle has a visible focus ring")
    expect(text.contains(".accessibilityAction { Motion.run(reduce) { model.popoverEditing = true } }"), "popover keyboard: VoiceOver activation remains available")
    let tapOnly = text.components(separatedBy: .newlines).filter { $0.contains("onTapGesture") || $0.contains("onLongPressGesture") }
    expect(tapOnly.count == 1 && tapOnly[0].contains("onLongPressGesture"), "popover keyboard: the edit handle remains the only tap-only popover interaction")
}

/// Warm popover reopens reuse both the hosted SwiftUI controller and the completed NSPopover object
/// for a bounded period. This is a lifecycle contract, not an always-resident popover: after the
/// retention window the controller and window are detached so closed menu-bar mode can release their
/// backing stores. The renderer keeps the cold-open/warm-host cost split used to size the fix.
func popoverWarmReuseRegression() {
    expect(PopoverWarmthPolicy.retentionSeconds == 30, "popover warm reuse: retention is exactly the bounded 30-second policy")
    expect(PopoverWarmthPolicy.retentionSeconds >= 12 && PopoverWarmthPolicy.retentionSeconds <= 120,
           "popover warm reuse: retention remains a short warm-cache window, not permanent residency")
    guard let lifecycle = try? String(contentsOfFile: "NativeApp/StatusBarPopover.swift", encoding: .utf8),
          let controller = try? String(contentsOfFile: "NativeApp/StatusBarController.swift", encoding: .utf8),
          let renderer = Optional(rendererSource()) else {
        expect(false, "popover warm reuse: lifecycle, controller and renderer sources are readable")
        return
    }
    expect(controller.contains("var standbyPopover: NSPopover?"), "popover warm reuse: controller owns bounded standby popover storage")
    expect(lifecycle.contains("if let standbyPopover {") && lifecycle.contains("self.standbyPopover = nil"),
           "popover warm reuse: opening consumes the standby popover instead of allocating another one")
    expect(lifecycle.contains("standbyPopover = closed"), "popover warm reuse: only a cleanly completed close becomes standby")
    expect(lifecycle.contains("if popover.contentViewController !== content"), "popover warm reuse: an attached warm controller is not detached and reattached")
    expect(lifecycle.contains("self.standbyPopover?.contentViewController = nil") && lifecycle.contains("self.popoverContent = nil"),
           "popover warm reuse: expiry detaches both the popover window and hosted content")
    expect(lifecycle.contains("PopoverWarmthPolicy.retentionSeconds"), "popover warm reuse: expiry uses the explicit bounded policy")
    expect(!lifecycle.contains("        let popover = NSPopover()\n"), "popover warm reuse: popover allocation is no longer unconditional on every open")
    expect(renderer.contains("CG_PERF_FOCUS") && renderer.contains("popovercold") && renderer.contains("popover warm host/cold window"),
           "popover warm reuse: renderer keeps the focused cold-open/warm-host measurement")
}

/// Reorder grips are pointer affordances, not independent VoiceOver destinations. Keyboard and
/// VoiceOver users already get explicit Move Up/Move Down/Remove buttons in the same row, so the
/// grip must not add a dead traversal stop for every dashboard or popover widget.
func reorderVoiceOverRegression() {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let source = (try? String(contentsOf: root.appendingPathComponent("NativeApp/WidgetsCore.swift"), encoding: .utf8)) ?? ""
    expect(!source.contains(".accessibilityLabel(AppText.WidgetsCore.dragToReorder)"), "reorder accessibility: pointer-only drag grip is not a VoiceOver stop")
    expect(source.contains(".accessibilityHidden(true)"), "reorder accessibility: drag grip is hidden from assistive technology")
    expect(source.contains("accessibilityLabel(AppText.WidgetsCore.moveUp(title))") && source.contains("accessibilityLabel(AppText.WidgetsCore.moveDown(title))") && source.contains("accessibilityLabel(AppText.WidgetsCore.remove(title))"),
           "reorder accessibility: explicit move up/down/remove actions remain labelled")
}

/// The active power-flow diagram contains a real button on the Mac node. Combining the whole
/// geometry canvas into one accessibility element flattened that button away; the node labels and
/// visible caption already provide the passive values, so the interactive control must remain a
/// separate accessible action with the current Mac watts as its value.
func powerFlowVoiceOverRegression() {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let source = ((try? String(contentsOf: root.appendingPathComponent("NativeApp/PowerFlow.swift"), encoding: .utf8)) ?? "")
        + ((try? String(contentsOf: root.appendingPathComponent("NativeApp/PowerFlowNodes.swift"), encoding: .utf8)) ?? "")
    expect(!source.contains("}.accessibilityElement(children: .combine).accessibilityLabel(flow.accessibilityCaption)"),
           "power flow accessibility: active diagram no longer swallows the Mac breakdown button")
    expect(source.contains(".accessibilityLabel(PowerFlowCopy.breakdownLabel(details: details))") && source.contains(".accessibilityValue(flow.macWattsText)"),
           "power flow accessibility: Mac breakdown button keeps an action label and current watts value")
    expect(source.contains("Text(flow.displayCaption)"), "power flow accessibility: visible caption remains the passive full-sentence summary")
    expect(source.contains(".accessibilityElement(children: .ignore)") && source.contains(".accessibilityValue(watts.map { DisplayFormat.watts($0, signed: signed) } ??"),
           "power flow accessibility: passive nodes expose one concise label/value instead of scattered text fragments")
    let detailBlock = source.components(separatedBy: "ForEach(Array(flow.visibleBreakdown.enumerated())").dropFirst().first ?? ""
    expect(detailBlock.contains(".accessibilityHidden(true)"), "power flow accessibility: positioned detail labels do not duplicate the accessible rows below")
}

/// The fresh visual audit must cover every navigation page/settings tab in both themes, both copy
/// languages and default/accessibility-5 type, plus the menu popover itself.
func fullPageAuditMatrixRegression() {
    let text = rendererSource()
    guard !text.isEmpty else {
        expect(false, "audit matrix: offscreen renderer source is readable")
        return
    }
    let required = ["dashboard", "insights", "charge", "magsafe", "energy", "sleep", "schedule", "shortcuts", "menubar", "popover", "appearance", "general", "features", "help"]
    for page in required { expect(text.contains("\"\(page)\""), "audit matrix: missing page \(page)") }
    for fragment in ["if only == [\"audit\"]", "for theme in [\"light\", \"dark\"]", "(langSuffix, lang) in [(\"\", \"english\"), (\"-pt\", \"portuguese\")]", "DynamicTypeSize.accessibility5", "audit-menupopover", "audit-menupopover-\\(style)", "audit-onboarding", "audit-menubaritem", "PopoverPreset.find(style)"] {
        expect(text.contains(fragment), "audit matrix: missing \(fragment)")
    }
}
