import AppKit
import SwiftUI
import Combine
import os

/// ChargeGarden's own menu bar glyphs: a leaf with a small badge for the current state.
extension Notification.Name { static let chargeGardenShowPopover = Notification.Name("ChargeGardenShowPopover") }

enum StatusIcon {
    static func symbol(for state: ChargePolicy.LiveState) -> (base: String, badge: String?) {
        switch state {
        case .charging: return ("leaf.fill", "bolt.fill")
        case .holding: return ("leaf.fill", "pause.fill")
        case .pluggedDischarging: return ("leaf.fill", "arrow.down")
        case .onBattery: return ("leaf", nil)
        }
    }
    /// Feature badges override the plain state while that feature owns charging.
    static func badge(heat: Bool, topUp: Bool, calibrating: Bool) -> String? {
        calibrating ? "arrow.triangle.2.circlepath" : heat ? "thermometer.medium" : topUp ? "plus" : nil
    }
    private static var cache: [String: NSImage] = [:]
    static func image(base: String, badge: String?, description: String) -> NSImage? {
        let key = base + "|" + (badge ?? "")
        if let cached = cache[key] { return cached }
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        guard let leaf = NSImage(systemSymbolName: base, accessibilityDescription: description)?.withSymbolConfiguration(config) else { return nil }
        guard let badge, let mark = NSImage(systemSymbolName: badge, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 8, weight: .heavy)) else {
            leaf.isTemplate = true; cache[key] = leaf; return leaf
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
        cache[key] = image
        return image
    }
    private static var menuSymbolCache: [String: NSImage] = [:]
    static func menuSymbol(named name: String, description: String) -> NSImage? {
        if let cached = menuSymbolCache[name] { return cached }
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: description) else { return nil }
        image.isTemplate = true
        menuSymbolCache[name] = image
        return image
    }
    /// macOS-style battery glyph for the "Battery" style.
    static func batterySymbol(percent: Int, charging: Bool) -> String {
        charging ? "battery.100percent.bolt" : percent < 15 ? "battery.0percent" : percent < 40 ? "battery.25percent" : percent < 65 ? "battery.50percent" : percent < 90 ? "battery.75percent" : "battery.100percent"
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
    static func autosaveName(_ key: String) -> String { "ChargeGarden.value." + key }
    /// AppKit's own defaults keys for an autosaved status item.
    static func positionDefaultsKeys(_ key: String) -> [String] {
        let name = autosaveName(key)
        return ["NSStatusItem Preferred Position " + name, "NSStatusItem Visible " + name]
    }
    static let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    /// One value as drawn in the menu bar: its icon (unless hidden) and its text.
    static func text(key: String, value: String, showIcon: Bool, color: NSColor) -> NSAttributedString {
        let text = NSMutableAttributedString()
        if key != "percentage", showIcon, let metric = MenuMetric.catalog.first(where: { $0.id == key }), let image = StatusIcon.menuSymbol(named: metric.symbol, description: metric.title) {
            let attachment = NSTextAttachment(); attachment.image = image; attachment.bounds = CGRect(x: 0, y: -2, width: 12, height: 12)
            text.append(NSAttributedString(attachment: attachment)); text.append(NSAttributedString(string: "\u{2009}", attributes: [.font: font]))
        }
        text.append(NSAttributedString(string: value, attributes: [.font: font, .foregroundColor: color]))
        return text
    }
}

@MainActor final class StatusBarController: NSObject, NSPopoverDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private var subscription: AnyCancellable?
    private let model: BatteryModel
    private var updateQueued = false
    private var lastAppearance: String?
    private var lastTextKey: String?
    private var lastToolTip: String?
    /// Live values (temperature, watts, …) are read here at the user's update interval, straight from
    /// IOKit, so the menu bar stays current without re-reading the helper or redrawing any window.
    private var menuSnapshot: BatterySnapshot?
    private var metricTimer: Timer?
    /// "Separate Menu Bar Items": one status item per value, keyed by metric id.
    private var valueItems: [String: NSStatusItem] = [:]
    /// Value item order as last laid out; nil until the first layout after launch.
    private var valueOrder: [String]?
    private var valueTextKeys: [String: String] = [:]
    /// Whether each item's content was present on the previous update; nil/absent until first seen,
    /// so a relaunch never force-shows an item the user removed (see StatusItemVisibility).
    private var itemWasPresent: [String: Bool] = [:]
    /// Whether the main item's content (icon or text) was present on the previous update.
    private var mainWasPresent: Bool?
    static let liveMetrics: Set<String> = ["temperature", "power", "voltage", "current", "system", "adapterPower", "adapterVoltage", "adapterCurrent", "remaining", "hardware"]
    init(model: BatteryModel) {
        self.model = model; super.init()
        popover.behavior = .transient
        popover.delegate = self
        if let button = item.button { button.target = self; button.action = #selector(clicked(_:)); button.sendAction(on: [.leftMouseUp, .rightMouseUp]) }
        // objectWillChange fires once per changed property; coalesce them into one redraw.
        subscription = model.objectWillChange.sink { [weak self] _ in
            guard let self, !self.updateQueued else { return }
            self.updateQueued = true
            DispatchQueue.main.async { self.updateQueued = false; self.menuSnapshot = nil; self.update(); self.scheduleMetricTimer() }
        }
        update()
        scheduleMetricTimer()
        NotificationCenter.default.addObserver(forName: .chargeGardenShowPopover, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in guard let self else { return }; if !self.popover.isShown { self.togglePopover() } }
        }
    }
    var statusItemVisible: Bool { item.isVisible || valueItems.values.contains { $0.isVisible } }
    private func scheduleMetricTimer() {
        let preferences = model.state.preferences
        let needed = preferences.menuItems.contains(where: Self.liveMetrics.contains)
        let interval = max(2, min(20, preferences.updateInterval))
        if !needed { metricTimer?.invalidate(); metricTimer = nil; return }
        if let metricTimer, metricTimer.isValid, metricTimer.timeInterval == interval { return }
        metricTimer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in guard let self else { return }; self.menuSnapshot = BatterySnapshot.read(); self.update() }
        }
        timer.tolerance = interval * 0.2
        RunLoop.main.add(timer, forMode: .common)
        metricTimer = timer
    }
    // The popover's SwiftUI tree is built once and kept, so it opens instantly on every click; its
    // views only observe the model while the popover is on screen.
    private lazy var popoverContent = NSHostingController(rootView: PopoverRoot(model: model))
    func popoverWillShow(_ notification: Notification) {
        if popover.contentViewController == nil { popover.contentViewController = popoverContent }
        model.popoverShown = true
    }
    func popoverDidClose(_ notification: Notification) {
        model.popoverShown = false
        // Take the (still built) view out of the popover's hidden window: SwiftUI only re-renders a
        // hosting view that sits in a window, so a closed popover costs no CPU when readings change.
        popover.contentViewController = nil
    }
    /// Click-to-visible time, logged at debug level (`log stream --level debug --predicate 'subsystem == "local.chargegarden.app"'`).
    private var popoverRequested: CFAbsoluteTime = 0
    private static let perfLog = Logger(subsystem: "local.chargegarden.app", category: "performance")
    func popoverDidShow(_ notification: Notification) {
        let ms = (CFAbsoluteTimeGetCurrent() - popoverRequested) * 1000
        Self.perfLog.debug("popover shown in \(ms, format: .fixed(precision: 1)) ms")
    }
    func update() {
        guard let button = item.button else { return }
        let preferences = model.state.preferences
        let battery = menuSnapshot ?? model.battery
        let layout = MenuBarLayout.split(preferences.menuItems, separate: preferences.separateMenuItems)
        let hasText = !layout.main.isEmpty
        let present = preferences.iconStyle != "none" || hasText
        switch StatusItemVisibility.change(isVisible: item.isVisible, previouslyPresent: mainWasPresent, present: present) {
        case .hide: item.isVisible = false
        case .show: item.isVisible = true
        case .none: break
        }
        mainWasPresent = present
        let lowPowerOn = (battery.plugged && model.lowPowerAdapter) || (!battery.plugged && model.lowPowerBattery)
        let tint: NSColor? = preferences.lowPowerTint && lowPowerOn ? .systemYellow : nil
        let state = model.liveState
        let featureBadge = StatusIcon.badge(heat: model.care?.heatHeld == true, topUp: model.care?.topUp == true, calibrating: model.calibrationActive)
        let description = "ChargeGarden · " + state.title
        // Only touch the status item when its appearance changed; every assignment makes the menu bar
        // relayout and redraw.
        let appearance = [preferences.iconStyle, state.rawValue, featureBadge ?? "", String(battery.percent / 5), String(battery.charging), String(lowPowerOn && preferences.lowPowerTint)].joined(separator: "|")
        if appearance != lastAppearance {
            lastAppearance = appearance
            switch preferences.iconStyle {
            case "none": button.image = nil
            case "leaf": button.image = StatusIcon.image(base: "leaf.fill", badge: nil, description: description)
            case "battery", "colored":
                let image = NSImage(systemSymbolName: StatusIcon.batterySymbol(percent: battery.percent, charging: battery.charging), accessibilityDescription: description)
                image?.isTemplate = preferences.iconStyle == "battery"
                button.image = image
            default: // "status": live status icon (the default)
                let symbols = StatusIcon.symbol(for: state)
                button.image = StatusIcon.image(base: symbols.base, badge: featureBadge ?? symbols.badge, description: description)
            }
            button.contentTintColor = preferences.iconStyle == "colored" ? (battery.percent <= 20 ? .systemRed : .systemGreen) : tint
        }
        let values = layout.main.map { ($0, model.metric($0, battery: battery)) }.filter { !$0.1.isEmpty }
        let tintedText = preferences.iconStyle != "colored" && tint != nil
        let color: NSColor = preferences.iconStyle == "colored" ? .labelColor : (tint ?? .labelColor)
        let hiddenIcons = Set(preferences.hiddenItemIcons)
        let textKey = "\(tintedText)|\(preferences.menuSpacing)|\(preferences.hiddenItemIcons.sorted().joined(separator: ","))|" + values.map { "\($0.0)=\($0.1)" }.joined(separator: ";")
        if textKey != lastTextKey {
            lastTextKey = textKey
            let text = NSMutableAttributedString()
            for (key, value) in values {
                if text.length > 0 {
                    // Exact gap between items: a space whose advance is the chosen spacing (0–20 pt).
                    text.append(NSAttributedString(string: "\u{200A}", attributes: [.font: MenuBarLayout.font, .kern: max(0, preferences.menuSpacing) - 1]))
                }
                text.append(MenuBarLayout.text(key: key, value: value, showIcon: !hiddenIcons.contains(key), color: color))
            }
            button.attributedTitle = text
            button.imagePosition = text.length == 0 ? .imageOnly : .imageLeading
        }
        let toolTip = "ChargeGarden · " + model.statusTitle
        if toolTip != lastToolTip { lastToolTip = toolTip; button.toolTip = toolTip }
        updateValueItems(layout.own, battery: battery, color: color, tinted: tintedText, hiddenIcons: hiddenIcons)
    }
    /// Lays out and redraws the separate value items. Like the main item, a value item is only
    /// touched when its own text changed. Status-only values (Top Up, Heat, …) hide while inactive
    /// instead of being removed, so they keep the place they were dragged to.
    private func updateValueItems(_ keys: [String], battery: BatterySnapshot, color: NSColor, tinted: Bool, hiddenIcons: Set<String>) {
        if keys != valueOrder {
            let forget = MenuBarLayout.forgetsPositions(previous: valueOrder, next: keys)
            for item in valueItems.values { NSStatusBar.system.removeStatusItem(item) }
            if forget {
                for key in Set(keys + (valueOrder ?? [])) { MenuBarLayout.positionDefaultsKeys(key).forEach(UserDefaults.standard.removeObject(forKey:)) }
            }
            valueItems = [:]; valueTextKeys = [:]; itemWasPresent = [:]
            // macOS places each new item left of the ones created before it (and the main item is
            // created first), so creating them in reverse reads left to right in list order.
            for key in keys.reversed() {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                item.autosaveName = MenuBarLayout.autosaveName(key)
                if let button = item.button {
                    button.target = self; button.action = #selector(clicked(_:)); button.sendAction(on: [.leftMouseUp, .rightMouseUp])
                    button.imagePosition = .noImage
                    button.toolTip = "ChargeGarden · " + (MenuMetric.catalog.first { $0.id == key }?.title ?? key)
                }
                valueItems[key] = item
            }
            valueOrder = keys
        }
        for key in keys {
            guard let item = valueItems[key], let button = item.button else { continue }
            let value = model.metric(key, battery: battery)
            switch StatusItemVisibility.change(isVisible: item.isVisible, previouslyPresent: itemWasPresent[key], present: !value.isEmpty) {
            case .hide: item.isVisible = false
            case .show: item.isVisible = true
            case .none: break
            }
            itemWasPresent[key] = !value.isEmpty
            let showIcon = !hiddenIcons.contains(key)
            let textKey = "\(tinted)|\(showIcon)|\(value)"
            guard !value.isEmpty, textKey != valueTextKeys[key] else { continue }
            valueTextKeys[key] = textKey
            button.attributedTitle = MenuBarLayout.text(key: key, value: value, showIcon: showIcon, color: color)
        }
    }
    @objc private func clicked(_ sender: NSStatusBarButton) {
        let source = valueItems.values.first { $0.button === sender } ?? item
        if NSApplication.shared.currentEvent?.type == .rightMouseUp {
            switch model.state.preferences.rightClickAction {
            case "none": return
            case "context": showContext(on: source); return
            case "toggleCharging": toggleCharging(); return
            case "toggleLowPower": toggleLowPower(); return
            case "dashboard": showMain(); return
            default: break // "popover": like left click
            }
        }
        togglePopover(from: sender)
    }
    /// Builds and lays out the popover once at its 440pt width shortly after launch, so the first click is fast.
    func prewarmPopover() {
        guard !popover.isShown else { return }
        let view = popoverContent.view
        if view.frame.width < 100 { view.setFrameSize(NSSize(width: 440, height: 720)) }
        view.layoutSubtreeIfNeeded()
    }
    var popoverIsShown: Bool { popover.isShown }
    /// Opens the popover under the item that was clicked; otherwise under the main icon, or under the
    /// first visible value item when the main icon is hidden.
    func togglePopover(from anchor: NSStatusBarButton? = nil) {
        if popover.isShown { popover.performClose(nil); return }
        let fallback = item.isVisible ? item.button : valueOrder?.lazy.compactMap { self.valueItems[$0] }.first { $0.isVisible }?.button
        guard let button = anchor ?? fallback ?? item.button else { return }
        popover.animates = model.state.preferences.popupAnimation && !Motion.reduced
        popoverRequested = CFAbsoluteTimeGetCurrent()
        if popover.contentViewController == nil { popover.contentViewController = popoverContent }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        let ms = (CFAbsoluteTimeGetCurrent() - popoverRequested) * 1000
        Self.perfLog.debug("popover show() returned in \(ms, format: .fixed(precision: 1)) ms")
        popover.contentViewController?.view.window?.makeKey()
    }
    private func showContext(on item: NSStatusItem) {
        let menu = NSMenu()
        let charging = model.care?.paused == true ? "Start Charging" : "Stop Charging"
        for (title, selector) in [("Top Up", #selector(topUp)), (charging, #selector(toggleChargingAction)), ("Turn Low Power Mode \(lowPowerActive ? "Off" : "On")", #selector(toggleLowPowerAction)), ("Dashboard", #selector(showMain)), ("Quit", #selector(quit))] {
            let action = NSMenuItem(title: title, action: selector, keyEquivalent: ""); action.target = self; menu.addItem(action)
        }
        item.menu = menu; item.button?.performClick(nil); item.menu = nil
    }
    private var lowPowerActive: Bool { model.battery.plugged ? model.lowPowerAdapter : model.lowPowerBattery }
    private func toggleCharging() { Task { await model.run(.init(action: model.care?.paused == true ? .resume : .stopCharging)) } }
    private func toggleLowPower() { Task { await model.run(.init(action: lowPowerActive ? .lowPowerOff : .lowPowerOn)) } }
    @objc private func toggleChargingAction() { toggleCharging() }
    @objc private func toggleLowPowerAction() { toggleLowPower() }
    @objc private func topUp() { Task { await model.run(.init(action: .topUp)) } }
    @objc func showMain() {
        popover.performClose(nil); model.selectedTab = "dashboard"
        DashboardWindowController.shared.show(model: model)
    }
    @objc private func quit() { NSApplication.shared.terminate(nil) }
}
