import AppKit
import SwiftUI
import Combine
import os

@MainActor final class StatusBarController: NSObject, NSPopoverDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var activePopover: NSPopover?
    private var closingPopover: NSPopover?
    private var localEventMonitor: Any?
    private var globalEventMonitor: Any?
    private var spaceObserver: NSObjectProtocol?
    private var statusItemMonitor: Any?
    private var appearanceObservation: NSKeyValueObservation?
    private var subscription: AnyCancellable?
    private let model: BatteryModel
    private var updateQueued = false
    private var lastAppearance: String?
    private var lastTextKey: String?
    private var lastToolTip: String?
    /// Live values (temperature, watts, …) are read at the user's update interval into the
    /// model's shared readout, so the menu bar and popover never compare two different snapshots.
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
    private func queueUpdate() {
        guard !updateQueued else { return }
        updateQueued = true
        DispatchQueue.main.async { self.updateQueued = false; self.update(); self.scheduleMetricTimer() }
    }
    var statusItemVisible: Bool { item.isVisible || valueItems.values.contains { $0.isVisible } }
    private func scheduleMetricTimer() {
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
    // Built lazily on first click and released shortly after closing so closed menu-bar mode keeps
    // zero SwiftUI/Metal/IOSurface backing stores resident while rapid toggles stay warm.
    private var popoverContent: NSHostingController<PopoverRoot>?
    private var popoverReleaseWork: DispatchWorkItem?
    private func obtainPopoverContent(size: CGSize) -> NSHostingController<PopoverRoot> {
        popoverReleaseWork?.cancel()
        popoverReleaseWork = nil
        if let existing = popoverContent {
            if existing.rootView.size != size {
                existing.rootView = PopoverRoot(model: model, size: size)
            }
            return existing
        }
        let created = NSHostingController(rootView: PopoverRoot(model: model, size: size))
        popoverContent = created
        return created
    }
    private func schedulePopoverRelease() {
        popoverReleaseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.activePopover == nil, self.closingPopover == nil else { return }
            self.popoverContent = nil
            StatusIcon.trimCaches()
        }
        popoverReleaseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: work)
    }
    func popoverWillShow(_ notification: Notification) {
        guard let popover = notification.object as? NSPopover, popover === activePopover else { return }
        if let popoverWindow = popover.contentViewController?.view.window {
            popoverWindow.collectionBehavior.insert([.canJoinAllSpaces, .fullScreenAuxiliary])
            popoverWindow.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        }
        model.popoverShown = true
    }
    func popoverDidClose(_ notification: Notification) {
        guard let closed = notification.object as? NSPopover else { return }
        if closed === activePopover {
            activePopover = nil
            stopPopoverMonitors()
            model.popoverShown = false
        }
        if closed === closingPopover { closingPopover = nil }
        if let content = popoverContent, closed.contentViewController === content, activePopover?.contentViewController !== content {
            closed.contentViewController = nil
        }
        if activePopover == nil && closingPopover == nil {
            schedulePopoverRelease()
        }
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
        let refreshing = model.readoutRefreshing
        let readoutText = MenuBarReadoutText(model: model, battery: battery, now: now)
        let description = readoutText.description
        // Only touch the status item when its appearance changed; every assignment makes the menu bar
        // relayout and redraw. Availability is part of the key so the placeholder glyph is replaced
        // when the first reading arrives even if that reading is a real 0%.
        let appearance = [preferences.iconStyle, state.rawValue, powerSource.state.rawValue, freshness.rawValue, failed ? "failed" : "", featureBadge ?? "", hasReading ? "read" : "noreading", String(battery.percent / 5), String(battery.charging), String(lowPowerOn && preferences.lowPowerTint), refreshing ? "refreshing" : "", String(darkMenuBar)].joined(separator: "|")
        if appearance != lastAppearance {
            lastAppearance = appearance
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
        button.image?.accessibilityDescription = description
        // The visible percentage text is a placeholder until a successful sample exists; the
        // button's accessible label carries the same honest state instead of "dash percent".
        button.setAccessibilityLabel(description)
        let values = layout.main.map { ($0, model.metric($0, battery: battery)) }.filter { !$0.1.isEmpty }
        let tintedText = preferences.iconStyle != "colored" && tint != nil
        let color: NSColor = preferences.iconStyle == "colored" ? (darkMenuBar ? .white : .labelColor) : (tint ?? (darkMenuBar ? .white : .labelColor))
        let colorKey = "\(darkMenuBar)|\(tintedText)"
        let hiddenIcons = Set(preferences.hiddenItemIcons)
        let textKey = MenuBarLayout.textKey(colorKey: colorKey, menuSpacing: preferences.menuSpacing, hiddenIcons: preferences.hiddenItemIcons, values: values)
        if textKey != lastTextKey {
            lastTextKey = textKey
            let text = NSMutableAttributedString()
            for (key, value) in values {
                if text.length > 0 {
                    // Exact gap between items: a space whose advance is the chosen spacing (0–20 pt).
                    text.append(NSAttributedString(string: "\u{200A}", attributes: [.font: MenuBarLayout.font, .kern: max(0, preferences.menuSpacing) - 1]))
                }
                text.append(MenuBarLayout.text(key: key, value: value, showIcon: !hiddenIcons.contains(key), color: color, tintKey: colorKey))
            }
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
    private func updateValueItems(_ keys: [String], battery: BatterySnapshot, color: NSColor, colorKey: String, statusAppearance: NSAppearance?, hiddenIcons: Set<String>) {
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
                    button.toolTip = AppText.StatusBarController.chargeGardenPrefix + (MenuMetric.catalog.first { $0.id == key }?.title ?? key)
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
        }
    }
    @objc private func clicked(_ sender: NSStatusBarButton) {
        let event = NSApplication.shared.currentEvent
        if event?.type == .leftMouseDown || event?.type == .leftMouseUp || event?.type == .rightMouseDown || event?.type == .rightMouseUp { return }
        if PopoverClickPolicy.shouldIgnoreClick(eventType: event?.type, modifiers: event?.modifierFlags ?? []) { return }
        let source = valueItems.values.first { $0.button === sender } ?? item
        handleClick(on: source, button: sender, eventType: event?.type, modifiers: event?.modifierFlags ?? [])
    }
    private func handleClick(on source: NSStatusItem, button: NSStatusBarButton, eventType: NSEvent.EventType?, modifiers: NSEvent.ModifierFlags) {
        if PopoverClickPolicy.isSecondaryClick(eventType: eventType, modifiers: modifiers) {
            switch model.state.preferences.rightClickAction {
            case "none": return
            case "context": closePopover(reason: "context menu"); showContext(on: source); return
            case "toggleCharging": toggleCharging(); return
            case "toggleLowPower": toggleLowPower(); return
            case "dashboard": showMain(); return
            default: break // "popover": like left click
            }
        }
        togglePopover(from: button)
    }
    var popoverIsShown: Bool { activePopover?.isShown == true }
    /// Opens the popover under the item that was clicked; otherwise under the main icon, or under the
    /// first visible value item when the main icon is hidden.
    func togglePopover(from anchor: NSStatusBarButton? = nil) {
        switch PopoverClickPolicy.toggleDecision(isShown: popoverIsShown) {
        case .close:
            closePopover(reason: "status item toggle")
            return
        case .open:
            break
        }
        let visibleItems = [item] + (valueOrder ?? []).compactMap { valueItems[$0] }
        let fallback = visibleItems.lazy.filter(\.isVisible).compactMap(\.button).first { $0.window != nil }
        let button = anchor.flatMap { $0.window == nil ? nil : $0 } ?? fallback
        guard let button, let window = button.window else {
            Self.perfLog.info("togglePopover skipped: no visible status button window")
            return
        }
        let size = window.screen.map { PopoverLayout.size(on: $0.visibleFrame.size) } ?? PopoverLayout.preferredSize
        let content = obtainPopoverContent(size: size)
        // Detach the shared hosting controller from any still-animating closing popover before
        // attaching it to the new one, so an earlier close completion cannot clear it.
        if let closingPopover {
            closingPopover.contentViewController = nil
            self.closingPopover = nil
        }
        let popover = NSPopover()
        popover.behavior = .applicationDefined
        popover.delegate = self
        popover.animates = model.state.preferences.popupAnimation && !Motion.reduced
        popover.contentViewController = content
        popover.contentSize = size
        activePopover = popover
        installPopoverMonitors()
        popoverRequested = CFAbsoluteTimeGetCurrent()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: PopoverLayout.preferredEdge(isFlipped: button.isFlipped))
        let ms = (CFAbsoluteTimeGetCurrent() - popoverRequested) * 1000
        Self.perfLog.info("popover show() returned in \(ms, format: .fixed(precision: 1)) ms")
        if let popoverWindow = popover.contentViewController?.view.window {
            popoverWindow.collectionBehavior.insert([.canJoinAllSpaces, .fullScreenAuxiliary])
            popoverWindow.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
            popoverWindow.orderFrontRegardless()
            popoverWindow.makeKey()
        }
    }
    private func closePopover(reason: String = "unspecified") {
        stopPopoverMonitors()
        guard let popover = activePopover else { return }
        Self.perfLog.info("closing popover: \(reason, privacy: .public)")
        activePopover = nil
        closingPopover = popover
        model.popoverShown = false
        popover.performClose(nil)
    }
    private func installPopoverMonitors() {
        stopPopoverMonitors()
        localEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self, let popover = self.activePopover else { return event }
            let popoverWindow = popover.contentViewController?.view.window
            if event.type == .keyDown {
                if event.keyCode == 53, popoverWindow?.attachedSheet == nil {
                    self.closePopover(reason: "escape key")
                    return nil
                }
                return event
            }
            if event.window === popoverWindow || event.window?.parent === popoverWindow || popoverWindow?.childWindows?.contains(where: { $0 === event.window }) == true {
                return event
            }
            let statusWindows = ([self.item] + Array(self.valueItems.values)).compactMap { $0.button?.window }
            if statusWindows.contains(where: { $0 === event.window }) {
                return event
            }
            self.closePopover(reason: "local click outside popover")
            return event
        }
        globalEventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in self?.closePopover(reason: "global click outside") }
        }
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.closePopover(reason: "active space changed") }
        }
    }
    private func stopPopoverMonitors() {
        if let localEventMonitor { NSEvent.removeMonitor(localEventMonitor); self.localEventMonitor = nil }
        if let globalEventMonitor { NSEvent.removeMonitor(globalEventMonitor); self.globalEventMonitor = nil }
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver); self.spaceObserver = nil }
    }
    /// Builds the right-click menu. Internal so the self-test can inspect and invoke the same
    /// item the user sees, instead of a duplicate copy of its state.
    func makeContextMenu() -> NSMenu {
        let menu = NSMenu()
        if let item = MenuBarReadoutText.retryItem(model: model) {
            let retry = NSMenuItem(title: item.title, action: #selector(retryBatteryReading), keyEquivalent: "")
            retry.target = self
            retry.isEnabled = item.enabled
            retry.toolTip = item.toolTip
            menu.addItem(retry)
            menu.addItem(.separator())
        }
        let charging = model.care?.paused == true ? AppText.StatusBarController.startCharging : AppText.StatusBarController.stopCharging
        for (title, selector) in [(AppText.StatusBarController.topUp, #selector(topUp)), (charging, #selector(toggleChargingAction)), (AppText.StatusBarController.turnLowPowerMode(active: lowPowerActive), #selector(toggleLowPowerAction)), (AppText.StatusBarController.dashboard, #selector(showMain)), (AppText.StatusBarController.quit, #selector(quit))] {
            let action = NSMenuItem(title: title, action: selector, keyEquivalent: ""); action.target = self; menu.addItem(action)
        }
        return menu
    }
    private func showContext(on item: NSStatusItem) {
        item.menu = makeContextMenu(); item.button?.performClick(nil); item.menu = nil
    }
    /// A menu item can still deliver its action after the menu closed, so the same pending-read
    /// guard protects it. The item itself is disabled while a read is pending.
    @objc func retryBatteryReading() {
        _ = model.requestBatteryRetry()
    }
    private var lowPowerActive: Bool { model.readout.snapshot.plugged ? model.lowPowerAdapter : model.lowPowerBattery }
    private func toggleCharging() { Task { await model.run(.init(action: model.care?.paused == true ? .resume : .stopCharging)) } }
    private func toggleLowPower() { Task { await model.run(.init(action: lowPowerActive ? .lowPowerOff : .lowPowerOn)) } }
    @objc private func toggleChargingAction() { toggleCharging() }
    @objc private func toggleLowPowerAction() { toggleLowPower() }
    @objc private func topUp() { Task { await model.run(.init(action: .topUp)) } }
    @objc func showMain() {
        closePopover(reason: "open dashboard"); model.selectedTab = "dashboard"
        DashboardWindowController.shared.show(model: model)
    }
    @objc private func quit() { NSApplication.shared.terminate(nil) }
}

/// The menu bar's readout wording as plain values: the status item's accessible description,
/// its tooltip and the context menu's Retry item. Kept out of `StatusBarController.update()` so
/// the same text can be compared with the dashboard and popover without creating a status item.
