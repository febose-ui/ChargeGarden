import AppKit
import SwiftUI
import Combine
import os

/// ChargeGarden's own menu bar glyphs: a leaf with a small badge for the current state.
extension Notification.Name { static let chargeGardenShowPopover = Notification.Name("ChargeGardenShowPopover") }


/// One-shot VoiceOver announcements for real state transitions. The first observation only
/// primes the planner (launch must not speak a status the user did not ask for), an unchanged
/// key never speaks again, and each genuinely different state speaks exactly once.
struct AccessibilityAnnouncementPlanner: Equatable {
    private var primed = false
    private var lastKey = ""
    mutating func plan(key: String, message: String) -> String? {
        guard primed else {
            primed = true
            lastKey = key
            return nil
        }
        guard key != lastKey else { return nil }
        lastKey = key
        return message
    }
}

enum StatusBarAccessibility {
    /// Live metric items read as the metric name with the current value, and their tooltip
    /// carries the same value instead of freezing at whatever was true when the item was made.
    static func metricAccessibilityToolTip(title: String, value: String) -> String {
        let base = AppText.StatusBarController.chargeGardenPrefix + title
        return value.isEmpty ? base : base + " · " + value
    }
    /// The spoken transition carries the same freshness and latest-attempt outcome as the menu
    /// bar sentence, so a mode title (Top Up, Calibration, …) cannot hide a stale or failed read.
    static func announcementMessage(title: String, freshness: BatteryReadoutStatus, attemptFailed: Bool) -> String {
        var message = title
        if freshness != .current { message += CopyText.format(" · battery reading {status}", values: ["status": freshness.title]) }
        if attemptFailed { message += CopyText.tr(" · latest refresh failed") }
        return message
    }
    static func postAnnouncement(_ message: String, element: Any) {
        NSAccessibility.post(element: element, notification: .announcementRequested, userInfo: [
            .announcement: message,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }
}

enum StatusIcon {
    static func symbol(for state: ChargePolicy.LiveState) -> (base: String, badge: String?) {
        switch state {
        case .charging: return ("leaf.fill", "bolt.fill")
        case .holding: return ("leaf.fill", "pause.fill")
        case .pluggedDischarging: return ("leaf.fill", "arrow.down")
        case .onBattery: return ("leaf", nil)
        }
    }
    /// An unread or unreported source is not a power state: keep the same menu-bar canvas with a
    /// neutral question-mark badge instead of borrowing the on-battery leaf.
    static func symbol(for state: ChargePolicy.LiveState, powerSource: PowerSourceReadout) -> (base: String, badge: String?) {
        powerSource.isNeutral ? ("leaf", "questionmark") : symbol(for: state)
    }
    /// Feature badges override the plain state while that feature owns charging. Readout
    /// freshness, a failed latest attempt and a sample that has not been read are orthogonal to
    /// those power states and take precedence: a feature badge drawn from an unverified reading
    /// would be worse than no feature badge at all. A failure is shown even when the retained
    /// sample is still recent, so the icon never implies the last refresh succeeded.
    static func badge(heat: Bool, topUp: Bool, calibrating: Bool, freshness: BatteryReadoutStatus = .current, attemptFailed: Bool = false, hasSample: Bool = true) -> String? {
        if !hasSample { return "questionmark" }
        if freshness == .unavailable { return BatteryReadoutStatus.unavailable.symbol }
        if attemptFailed { return BatteryReadoutStatus.unavailable.symbol }
        if freshness == .delayed { return BatteryReadoutStatus.delayed.symbol }
        return calibrating ? "arrow.triangle.2.circlepath" : heat ? "thermometer.medium" : topUp ? "plus" : nil
    }
    private static var cache: [String: NSImage] = [:]
    static func image(base: String, badge: String?, description: String) -> NSImage? {
        let key = base + "|" + (badge ?? "")
        if let cached = cache[key] { cached.accessibilityDescription = description; return cached }
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        guard let leaf = NSImage(systemSymbolName: base, accessibilityDescription: description)?.withSymbolConfiguration(config) else { return nil }
        guard let badge, let mark = NSImage(systemSymbolName: badge, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 8, weight: .heavy)) else {
            leaf.isTemplate = true
            if cache.count >= 24 { cache.removeAll(keepingCapacity: true) }
            cache[key] = leaf
            return leaf
        }
        let size = NSSize(width: 20, height: 16)
        let image = NSImage(size: size, flipped: false) { _ in
            leaf.draw(in: NSRect(x: 0, y: 1, width: 15, height: 15))
            // Knock a ring out of the leaf so the badge stays legible on any menu bar.
            let ring = NSRect(x: 9, y: 0, width: 11, height: 11)
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: ring).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            let m = mark.size, scale = min(8 / m.width, 8 / m.height)
            mark.draw(in: NSRect(x: ring.midX - m.width * scale / 2, y: ring.midY - m.height * scale / 2, width: m.width * scale, height: m.height * scale))
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = description
        if cache.count >= 24 { cache.removeAll(keepingCapacity: true) }
        cache[key] = image
        return image
    }
    private static var tintedCache: [String: NSImage] = [:]
    static func tinted(_ image: NSImage, color: NSColor, key: String) -> NSImage {
        if let cached = tintedCache[key] { return cached }
        let size = image.size.width > 0 && image.size.height > 0 ? image.size : NSSize(width: 18, height: 16)
        let rendered = NSImage(size: size, flipped: false) { rect in
            image.draw(in: rect)
            color.setFill()
            rect.fill(using: .sourceIn)
            return true
        }
        rendered.isTemplate = false
        rendered.accessibilityDescription = image.accessibilityDescription
        if tintedCache.count >= 24 { tintedCache.removeAll(keepingCapacity: true) }
        tintedCache[key] = rendered
        return rendered
    }
    private static var menuSymbolCache: [String: NSImage] = [:]
    static func menuSymbol(named name: String, description: String) -> NSImage? {
        if let cached = menuSymbolCache[name] { return cached }
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: description) else { return nil }
        image.isTemplate = true
        if menuSymbolCache.count >= 24 { menuSymbolCache.removeAll(keepingCapacity: true) }
        menuSymbolCache[name] = image
        return image
    }
    static func trimCaches() {
        if cache.count > 8 { cache.removeAll() }
        if tintedCache.count > 8 { tintedCache.removeAll() }
        if menuSymbolCache.count > 12 { menuSymbolCache.removeAll() }
    }
    /// macOS-style battery glyph for the "Battery" style.
    static func batterySymbol(percent: Int, charging: Bool) -> String {
        charging ? "battery.100percent.bolt" : percent < 15 ? "battery.0percent" : percent < 40 ? "battery.25percent" : percent < 65 ? "battery.50percent" : percent < 90 ? "battery.75percent" : "battery.100percent"
    }
    /// Battery glyph for the menu bar. An unavailable readout gets the same battery canvas with
    /// a slash instead of an empty battery, so the icon never claims 0% and the item keeps the
    /// same size when the first reading arrives.
    static func batteryImage(percent: Int, charging: Bool, available: Bool, description: String, template: Bool) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        guard let base = NSImage(systemSymbolName: batterySymbol(percent: percent, charging: charging), accessibilityDescription: description)?.withSymbolConfiguration(config) else { return nil }
        guard !available else { base.isTemplate = template; return base }
        let size = base.size
        let image = NSImage(size: size, flipped: false) { _ in
            base.draw(in: NSRect(origin: .zero, size: size))
            let slash = NSBezierPath()
            slash.lineWidth = 1.5
            slash.move(to: NSPoint(x: 5, y: 2))
            slash.line(to: NSPoint(x: size.width - 6, y: size.height - 2))
            NSColor.black.setStroke()
            slash.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = description
        return image
    }
}

/// How menu bar values are split between the main item and items of their own.
/// Status-item visibility policy. ⌘-dragging an item out of the menu bar is the standard way to
/// remove it, and macOS records that in the item's autosave instead of telling the app. So the
/// controller hides an item when its content goes away, and re-shows it only when content that
/// was absent comes back (or when a settings change re-adds it) — never on a steady tick, which
/// would resurrect an item seconds after the user removed it.
enum StatusItemVisibility {
    enum Change: Equatable { case none, hide, show }
    /// `previouslyPresent` is nil until the first observation after launch or a rebuild: unknown
    /// state never forces an item anywhere, so a persisted removal survives the relaunch.
    static func change(isVisible: Bool, previouslyPresent: Bool?, present: Bool) -> Change {
        if !present { return isVisible ? .hide : .none }
        return previouslyPresent == false && !isVisible ? .show : .none
    }
}
enum MenuBarLayout {
    /// With separate items on, only the percentage stays beside the main icon; every other value gets
    /// its own status item, in list order.
    static func split(_ items: [String], separate: Bool) -> (main: [String], own: [String]) {
        guard separate else { return (items, []) }
        return (items.filter { $0 == "percentage" }, items.filter { $0 != "percentage" })
    }
    /// macOS remembers where each item was ⌘-dragged (via its autosave name), across relaunches.
    /// When the list itself changes in Settings (`previous` is nil for the first layout after launch),
    /// those positions are forgotten so the items line up in the new list order.
    static func forgetsPositions(previous: [String]?, next: [String]) -> Bool {
        guard let previous else { return false }
        return previous != next
    }
    /// Keyboard reorder for the menu-bar item list: one step up/down, a no-op at the ends or
    /// when the id is missing (relay7 R7-26). The drag gesture uses the same list.
    static func moving(_ id: String, in order: [String], offset: Int) -> [String] {
        guard let index = order.firstIndex(of: id) else { return order }
        let target = index + offset
        guard order.indices.contains(target), offset != 0 else { return order }
        var copy = order
        copy.swapAt(index, target)
        return copy
    }
    static func autosaveName(_ key: String) -> String { "ChargeGarden.value." + key }
    /// AppKit's own defaults keys for an autosaved status item.
    static func positionDefaultsKeys(_ key: String) -> [String] {
        let name = autosaveName(key)
        return ["NSStatusItem Preferred Position " + name, "NSStatusItem Visible " + name]
    }
    static let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    /// Every input that can change the main item's attributed title. The controller assigns the
    /// title only when this key changes, because every assignment makes the menu bar relayout.
    static func textKey(colorKey: String, menuSpacing: Double, hiddenIcons: [String], values: [(key: String, value: String)]) -> String {
        "\(colorKey)|\(menuSpacing)|\(hiddenIcons.sorted().joined(separator: ","))|" + values.map { "\($0.0)=\($0.1)" }.joined(separator: ";")
    }
    /// Every input that can change one separate value item's attributed title.
    static func valueTextKey(colorKey: String, showIcon: Bool, value: String) -> String {
        "\(colorKey)|\(showIcon)|\(value)"
    }
    /// One value as drawn in the menu bar: its icon (unless hidden) and its text.
    static func text(key: String, value: String, showIcon: Bool, color: NSColor, tintKey: String = "default") -> NSAttributedString {
        let text = NSMutableAttributedString()
        if key != "percentage", showIcon, let metric = MenuMetric.catalog.first(where: { $0.id == key }), let image = StatusIcon.menuSymbol(named: metric.symbol, description: metric.title) {
            let icon = color == .labelColor ? image : StatusIcon.tinted(image, color: color, key: "metric|\(metric.symbol)|\(tintKey)")
            let attachment = NSTextAttachment(); attachment.image = icon; attachment.bounds = CGRect(x: 0, y: -2, width: 12, height: 12)
            text.append(NSAttributedString(attachment: attachment)); text.append(NSAttributedString(string: "\u{2009}", attributes: [.font: font]))
        }
        text.append(NSAttributedString(string: value, attributes: [.font: font, .foregroundColor: color]))
        return text
    }

    /// Exact title assembly shared by the live controller, the width audit and the offscreen
    /// contact sheet. Keeping this here prevents a review render from drifting away from the real
    /// spacing and icon rules.
    static func attributedTitle(values: [(key: String, value: String)], menuSpacing: Double, hiddenIcons: [String], color: NSColor, tintKey: String) -> NSMutableAttributedString {
        let text = NSMutableAttributedString()
        let hidden = Set(hiddenIcons)
        for (key, value) in values {
            if text.length > 0 {
                // Exact gap between items: a space whose advance is the chosen spacing (0–20 pt).
                text.append(NSAttributedString(string: "\u{200A}", attributes: [.font: font, .kern: max(0, menuSpacing) - 1]))
            }
            text.append(Self.text(key: key, value: value, showIcon: !hidden.contains(key), color: color, tintKey: tintKey))
        }
        return text
    }

    static let horizontalPadding: CGFloat = 12
    static let imageTitleGap: CGFloat = 4
    /// Widest combined readout ChargeGarden will publish. Beyond this the menu bar becomes greedy;
    /// overflow is degraded by removing whole trailing metrics in the user's priority order, never
    /// by letting AppKit slice through a number or unit.
    static let maximumWidth: CGFloat = 360

    /// Conservative width of one shared status item. AppKit owns the final cell metrics, but this
    /// uses the real attributed title and image width; the fixed padding/gap are deliberately
    /// generous enough for the narrow-width audit to catch crowding before the system clips it.
    static func width(iconWidth: CGFloat, values: [(key: String, value: String)], menuSpacing: Double, hiddenIcons: [String], color: NSColor = .labelColor) -> CGFloat {
        let titleWidth = attributedTitle(values: values, menuSpacing: menuSpacing, hiddenIcons: hiddenIcons, color: color, tintKey: "width").size().width
        return horizontalPadding + iconWidth + (iconWidth > 0 && titleWidth > 0 ? imageTitleGap : 0) + titleWidth
    }

    /// Values that fit the combined-item width cap. The list order is the user's priority order,
    /// so degradation removes the trailing (lowest-priority) metric first and preserves every
    /// surviving metric as a complete value.
    static func fittedValues(iconWidth: CGFloat, values: [(key: String, value: String)], menuSpacing: Double, hiddenIcons: [String], maxWidth: CGFloat = maximumWidth, color: NSColor = .labelColor) -> [(key: String, value: String)] {
        var fitted = values
        while fitted.count > 1, width(iconWidth: iconWidth, values: fitted, menuSpacing: menuSpacing, hiddenIcons: hiddenIcons, color: color) > maxWidth {
            fitted.removeLast()
        }
        return fitted
    }
}

/// Pure click and toggle decisions for menu bar status items, separated from AppKit event monitors for testing.
enum PopoverClickPolicy {
    enum ToggleAction: Equatable { case open, close }

    static func shouldIgnoreClick(eventType: NSEvent.EventType?, modifiers: NSEvent.ModifierFlags) -> Bool {
        modifiers.contains(.command) && (eventType == .leftMouseDown || eventType == .leftMouseUp)
    }

    static func isSecondaryClick(eventType: NSEvent.EventType?, modifiers: NSEvent.ModifierFlags) -> Bool {
        if eventType == .rightMouseDown || eventType == .rightMouseUp { return true }
        return (eventType == .leftMouseDown || eventType == .leftMouseUp) && modifiers.contains(.control)
    }

    static func toggleDecision(isShown: Bool) -> ToggleAction {
        isShown ? .close : .open
    }
}

/// Decides whether live menu-bar metrics need their own battery-read timer. While any app UI is
/// visible the model already reads at the user's update interval; while every status item is hidden
/// there is nothing to draw. In those cases a separate timer would only duplicate IOKit reads.
enum MenuMetricRefreshPolicy {
    static let liveMetrics: Set<String> = ["temperature", "power", "voltage", "current", "system", "adapterPower", "adapterVoltage", "adapterCurrent", "remaining", "hardware"]
    static func separateTimerNeeded(menuItems: [String], statusItemVisible: Bool, uiVisible: Bool) -> Bool {
        statusItemVisible && !uiVisible && menuItems.contains(where: liveMetrics.contains)
    }
}
