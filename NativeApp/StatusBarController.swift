import AppKit
import SwiftUI
import Combine
import os

@MainActor final class StatusBarController: NSObject, NSPopoverDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var activePopover: NSPopover?
    // NSPopover is absent from AXWindows. Expose its state on the actual disclosure button.
    weak var popoverAnchorButton: NSStatusBarButton? {
        didSet {
            oldValue?.setAccessibilityExpanded(false)
            popoverAnchorButton?.setAccessibilityExpanded(true)
        }
    }
    var closingPopover: NSPopover?
    var localEventMonitor: Any?
    var globalEventMonitor: Any?
    var spaceObserver: NSObjectProtocol?
    var statusItemMonitor: Any?
    var appearanceObservation: NSKeyValueObservation?
    var subscription: AnyCancellable?
    let model: BatteryModel
    var updateQueued = false
    var lastAppearance: String?
    var lastTextKey: String?
    var lastToolTip: String?
    var statusAnnouncementPlanner = AccessibilityAnnouncementPlanner()
    /// Live values (temperature, watts, …) are read at the user's update interval into the
    /// model's shared readout, so the menu bar and popover never compare two different snapshots.
    var metricTimer: Timer?
    /// "Separate Menu Bar Items": one status item per value, keyed by metric id.
    var valueItems: [String: NSStatusItem] = [:]
    /// Value item order as last laid out; nil until the first layout after launch.
    var valueOrder: [String]?
    var valueTextKeys: [String: String] = [:]
    /// Whether each item's content was present on the previous update; nil/absent until first seen,
    /// so a relaunch never force-shows an item the user removed (see StatusItemVisibility).
    var itemWasPresent: [String: Bool] = [:]
    /// Whether the main item's content (icon or text) was present on the previous update.
    var mainWasPresent: Bool?
    static let liveMetrics = MenuMetricRefreshPolicy.liveMetrics
    init(model: BatteryModel) {
        self.model = model; super.init()
        if let button = item.button { button.target = self; button.action = #selector(clicked(_:)) }
        statusItemMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            let items: [(NSStatusItem, NSStatusBarButton)] = ([self.item] + Array(self.valueItems.values)).compactMap { item in
                guard let button = item.button else { return nil }
                return (item, button)
            }
            guard let match = items.first(where: { $0.1.window === event.window }) else {
                return event
            }
            Self.perfLog.info("status item mouseDown type=\(event.type.rawValue) loc=(\(event.locationInWindow.x, format: .fixed(precision: 1)),\(event.locationInWindow.y, format: .fixed(precision: 1))) mods=\(event.modifierFlags.rawValue)")
            if PopoverClickPolicy.shouldIgnoreClick(eventType: event.type, modifiers: event.modifierFlags) {
                return event
            }
            self.handleClick(on: match.0, button: match.1, eventType: event.type, modifiers: event.modifierFlags)
            return nil
        }
        // objectWillChange fires once per changed property; coalesce them into one redraw.
        subscription = model.objectWillChange.sink { [weak self] _ in self?.queueUpdate() }
        model.readoutDidChange = { [weak self] in self?.queueUpdate() }
        update()
        scheduleMetricTimer()
        appearanceObservation = NSApplication.shared.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.update() }
        }
        NotificationCenter.default.addObserver(forName: .chargeGardenShowPopover, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in guard let self else { return }; if !self.popoverIsShown { self.togglePopover() } }
        }
    }
    func queueUpdate() {
        guard !updateQueued else { return }
        updateQueued = true
        DispatchQueue.main.async { self.updateQueued = false; self.update(); self.scheduleMetricTimer() }
    }
    var statusItemVisible: Bool { item.isVisible || valueItems.values.contains { $0.isVisible } }
    func scheduleMetricTimer() {
        let preferences = model.state.preferences
        let needed = MenuMetricRefreshPolicy.separateTimerNeeded(menuItems: preferences.menuItems, statusItemVisible: statusItemVisible, uiVisible: model.uiVisible)
        let interval = max(2, min(20, preferences.updateInterval))
        if !needed { metricTimer?.invalidate(); metricTimer = nil; return }
        if let metricTimer, metricTimer.isValid, metricTimer.timeInterval == interval { return }
        metricTimer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                // A status item can be dragged out without any model publication. Discover that on
                // the next tick, cancel this timer and never keep sampling for an invisible value.
                guard MenuMetricRefreshPolicy.separateTimerNeeded(menuItems: self.model.state.preferences.menuItems,
                                                                  statusItemVisible: self.statusItemVisible,
                                                                  uiVisible: self.model.uiVisible) else {
                    self.scheduleMetricTimer()
                    return
                }
                await self.model.refreshBatteryReadout()
            }
        }
        timer.tolerance = interval * 0.2
        RunLoop.main.add(timer, forMode: .common)
        metricTimer = timer
    }
    // Built lazily on first click. A cleanly closed popover is kept warm briefly (controller and
    // popover window), then both are released so long-term closed menu-bar mode does not keep the
    // SwiftUI/backing-store graph resident merely because someone opened the popover once.
    var popoverContent: NSHostingController<PopoverRoot>?
    var standbyPopover: NSPopover?
    var popoverReleaseWork: DispatchWorkItem?
    /// Click-to-visible time, logged at debug level (`log stream --level debug --predicate 'subsystem == "local.chargegarden.app"'`).
    var lastDescription: String?
    var popoverRequested: CFAbsoluteTime = 0
    static let perfLog = Logger(subsystem: "local.chargegarden.app", category: "performance")
    func update() {
        guard let button = item.button else { return }
        let preferences = model.state.preferences
        let battery = model.readout.snapshot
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
        // macOS can keep NSStatusBarWindow in VibrantLight even when Dark Mode / a dark menu bar is
        // active; pre-tint icons and text white so the status item stays legible on a dark bar.
        let darkMenuBar = NSApplication.shared.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua || preferences.theme == "dark"
        let statusAppearance = darkMenuBar ? NSAppearance(named: .vibrantDark) : nil
        if button.appearance !== statusAppearance { button.appearance = statusAppearance }
        let state = model.liveState
        let powerSource = model.powerSourceReadout
        let now = model.now()
        let freshness = model.readoutStatus(now: now)
        let failed = model.readoutAttemptFailed
        let hasReading = battery.available
        let featureBadge = StatusIcon.badge(heat: model.care?.heatHeld == true, topUp: model.care?.topUp == true, calibrating: model.calibrationActive, freshness: freshness, attemptFailed: failed, hasSample: hasReading)
        let readoutBadge = StatusIcon.badge(heat: false, topUp: false, calibrating: false, freshness: freshness, attemptFailed: failed, hasSample: hasReading)
        let readoutText = MenuBarReadoutText(model: model, battery: battery, now: now)
        let description = readoutText.description
        // State transitions are useful even when the popover is not open: the status item is the
        // app's permanent accessibility element, and the planner emits exactly one announcement
        // for a changed state/freshness/failure key rather than one per objectWillChange pass.
        let announcement = StatusBarAccessibility.announcementMessage(title: model.statusAccessibilityTitle, freshness: freshness, attemptFailed: failed)
        if let announcement = statusAnnouncementPlanner.plan(key: announcement, message: announcement) {
            StatusBarAccessibility.postAnnouncement(announcement, element: button)
        }
        // Only touch the status item when its appearance changed; every assignment makes the menu bar
        // relayout and redraw. Availability is part of the key so the placeholder glyph is replaced
        // when the first reading arrives even if that reading is a real 0%.
        let appearance = [preferences.iconStyle, state.rawValue, powerSource.state.rawValue, freshness.rawValue, failed ? "failed" : "", featureBadge ?? "", hasReading ? "read" : "noreading", String(battery.percent / 5), String(battery.charging), String(lowPowerOn && preferences.lowPowerTint), String(darkMenuBar)].joined(separator: "|")
        if appearance != lastAppearance {
            lastAppearance = appearance
            lastDescription = nil // a cached glyph still carries the description it was last shown with
            let iconTint: NSColor?
            if preferences.iconStyle == "colored" {
                iconTint = !hasReading ? (darkMenuBar ? .white : .secondaryLabelColor)
                    : failed ? .systemOrange : battery.percent <= 20 ? .systemRed : .systemGreen
            } else if preferences.iconStyle == "battery" && hasReading && failed {
                iconTint = .systemOrange
            } else {
                iconTint = tint ?? (darkMenuBar ? .white : nil)
            }
            var baseImage: NSImage?
            switch preferences.iconStyle {
            case "none": baseImage = nil
            case "leaf":
                let leafBase = powerSource.isNeutral ? "leaf" : "leaf.fill"
                baseImage = StatusIcon.image(base: leafBase, badge: readoutBadge, description: description)
            case "battery", "colored":
                let image = StatusIcon.batteryImage(percent: battery.percent, charging: battery.charging, available: hasReading, description: description, template: preferences.iconStyle == "battery")
                baseImage = image
            default: // "status": live status icon (the default)
                let symbols = StatusIcon.symbol(for: state, powerSource: powerSource)
                baseImage = StatusIcon.image(base: symbols.base, badge: featureBadge ?? symbols.badge, description: description)
            }
            if let baseImage, let iconTint {
                button.image = StatusIcon.tinted(baseImage, color: iconTint, key: "main|\(appearance)")
            } else {
                button.image = baseImage
            }
            button.contentTintColor = nil
        }
        // The glyph itself is only redrawn when its appearance changes, but its accessible
        // description must follow the current status and freshness even when the glyph does not.
        // Assignment touches the accessibility tree even when the string is unchanged, so it is
        // guarded like every other write in this update pass.
        if description != lastDescription {
            lastDescription = description
            button.image?.accessibilityDescription = description
            // The visible percentage text is a placeholder until a successful sample exists; the
            // button's accessible label carries the same honest state instead of "dash percent".
            button.setAccessibilityLabel(description)
        }
        let allValues = layout.main.map { ($0, model.metric($0, battery: battery)) }.filter { !$0.1.isEmpty }
        let values = MenuBarLayout.fittedValues(iconWidth: button.image?.size.width ?? 18, values: allValues, menuSpacing: preferences.menuSpacing, hiddenIcons: preferences.hiddenItemIcons)
        let tintedText = preferences.iconStyle != "colored" && tint != nil
        let color: NSColor = preferences.iconStyle == "colored" ? (darkMenuBar ? .white : .labelColor) : (tint ?? (darkMenuBar ? .white : .labelColor))
        let colorKey = "\(darkMenuBar)|\(tintedText)"
        let hiddenIcons = Set(preferences.hiddenItemIcons)
        let textKey = MenuBarLayout.textKey(colorKey: colorKey, menuSpacing: preferences.menuSpacing, hiddenIcons: preferences.hiddenItemIcons, values: values)
        if textKey != lastTextKey {
            lastTextKey = textKey
            let text = MenuBarLayout.attributedTitle(values: values, menuSpacing: preferences.menuSpacing, hiddenIcons: preferences.hiddenItemIcons, color: color, tintKey: colorKey)
            button.attributedTitle = text
            button.imagePosition = text.length == 0 ? .imageOnly : .imageLeading
        }
        let toolTip = readoutText.toolTip
        if toolTip != lastToolTip { lastToolTip = toolTip; button.toolTip = toolTip }
        updateValueItems(layout.own, battery: battery, color: color, colorKey: colorKey, statusAppearance: statusAppearance, hiddenIcons: hiddenIcons)
    }
#if SELF_TEST
    /// Read-only seams for the self-test binary: the values the menu bar is actually showing.
    var menuBarToolTip: String? { item.button?.toolTip }
    var menuBarTitle: String { item.button?.attributedTitle.string ?? "" }
    var menuBarDescription: String? { item.button?.image?.accessibilityDescription }
#endif
    /// Lays out and redraws the separate value items. Like the main item, a value item is only
    /// touched when its own text changed. Status-only values (Top Up, Heat, …) hide while inactive
    /// instead of being removed, so they keep the place they were dragged to.
    func updateValueItems(_ keys: [String], battery: BatterySnapshot, color: NSColor, colorKey: String, statusAppearance: NSAppearance?, hiddenIcons: Set<String>) {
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
                    button.target = self; button.action = #selector(clicked(_:))
                    button.imagePosition = .noImage
                    let metricTitle = MenuMetric.catalog.first { $0.id == key }?.title ?? key
                    button.setAccessibilityLabel(metricTitle)
                    button.toolTip = StatusBarAccessibility.metricAccessibilityToolTip(title: metricTitle, value: "")
                }
                valueItems[key] = item
            }
            valueOrder = keys
        }
        for key in keys {
            guard let item = valueItems[key], let button = item.button else { continue }
            if button.appearance !== statusAppearance { button.appearance = statusAppearance }
            let value = model.metric(key, battery: battery)
            switch StatusItemVisibility.change(isVisible: item.isVisible, previouslyPresent: itemWasPresent[key], present: !value.isEmpty) {
            case .hide: item.isVisible = false
            case .show: item.isVisible = true
            case .none: break
            }
            itemWasPresent[key] = !value.isEmpty
            let showIcon = !hiddenIcons.contains(key)
            let textKey = MenuBarLayout.valueTextKey(colorKey: colorKey, showIcon: showIcon, value: value)
            guard !value.isEmpty, textKey != valueTextKeys[key] else { continue }
            valueTextKeys[key] = textKey
            button.attributedTitle = MenuBarLayout.text(key: key, value: value, showIcon: showIcon, color: color, tintKey: colorKey)
            let metricTitle = MenuMetric.catalog.first { $0.id == key }?.title ?? key
            button.setAccessibilityLabel(metricTitle)
            button.setAccessibilityValue(value)
            button.toolTip = StatusBarAccessibility.metricAccessibilityToolTip(title: metricTitle, value: value)
        }
    }
    var popoverIsShown: Bool { activePopover?.isShown == true }
    var lowPowerActive: Bool { model.readout.snapshot.plugged ? model.lowPowerAdapter : model.lowPowerBattery }
}

