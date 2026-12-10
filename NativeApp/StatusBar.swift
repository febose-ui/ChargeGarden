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
    static func autosaveName(_ key: String) -> String { "ChargeGarden.value." + key }
    /// AppKit's own defaults keys for an autosaved status item.
    static func positionDefaultsKeys(_ key: String) -> [String] {
        let name = autosaveName(key)
        return ["NSStatusItem Preferred Position " + name, "NSStatusItem Visible " + name]
    }
    static let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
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
    static let liveMetrics: Set<String> = ["temperature", "power", "voltage", "current", "system", "adapterPower", "adapterVoltage", "adapterCurrent", "remaining", "hardware"]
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
        let needed = preferences.menuItems.contains(where: Self.liveMetrics.contains)
        let interval = max(2, min(20, preferences.updateInterval))
        if !needed { metricTimer?.invalidate(); metricTimer = nil; return }
        if let metricTimer, metricTimer.isValid, metricTimer.timeInterval == interval { return }
        metricTimer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in guard let self else { return }; await self.model.refreshBatteryReadout() }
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
            clearPopoverAnchor()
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
        let textKey = "\(colorKey)|\(preferences.menuSpacing)|\(preferences.hiddenItemIcons.sorted().joined(separator: ","))|" + values.map { "\($0.0)=\($0.1)" }.joined(separator: ";")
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
                    button.toolTip = "ChargeGarden · " + (MenuMetric.catalog.first { $0.id == key }?.title ?? key)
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
            let textKey = "\(colorKey)|\(showIcon)|\(value)"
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
    /// The status button the open popover is anchored to. Popover windows are child windows of the
    /// menu-bar-extra window and never enter the accessibility tree, so the anchor mirrors the
    /// open state as its expanded attribute — the standard disclosure pattern, readable by
    /// VoiceOver and automation.
    private weak var popoverAnchorButton: NSStatusBarButton?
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
        popoverAnchorButton?.setAccessibilityExpanded(false)
        popoverAnchorButton = button
        button.setAccessibilityExpanded(true)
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
        clearPopoverAnchor()
        popover.performClose(nil)
    }
    private func clearPopoverAnchor() {
        popoverAnchorButton?.setAccessibilityExpanded(false)
        popoverAnchorButton = nil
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
        // A quiet status line first, then the actions grouped by what they change.
        let status = NSMenuItem(title: model.battery.available
                                ? "\(model.battery.percent)% · \(model.statusTitle)"
                                : "Battery reading unavailable",
                                action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())
        if let item = MenuBarReadoutText.retryItem(model: model) {
            let retry = NSMenuItem(title: item.title, action: #selector(retryBatteryReading), keyEquivalent: "")
            retry.target = self
            retry.isEnabled = item.enabled
            retry.toolTip = item.toolTip
            retry.image = contextSymbol("arrow.clockwise")
            menu.addItem(retry)
            menu.addItem(.separator())
        }
        let charging = model.care?.paused == true ? "Start Charging" : "Stop Charging"
        addContextItem(to: menu, title: "Top Up", symbol: "bolt.fill", action: #selector(topUp))
        addContextItem(to: menu, title: charging, symbol: model.care?.paused == true ? "play.fill" : "pause.fill", action: #selector(toggleChargingAction))
        let lowPower = NSMenuItem(title: "Low Power Mode", action: #selector(toggleLowPowerAction), keyEquivalent: "")
        lowPower.target = self
        lowPower.state = lowPowerActive ? .on : .off
        lowPower.isEnabled = model.lowPowerSupported
        lowPower.image = contextSymbol("leaf")
        menu.addItem(lowPower)
        menu.addItem(.separator())
        addContextItem(to: menu, title: "Open Dashboard", symbol: "macwindow", action: #selector(showMain))
        addContextItem(to: menu, title: "Settings…", symbol: "gearshape", action: #selector(showSettings))
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit ChargeGarden", action: #selector(quit), keyEquivalent: "q")
        quit.keyEquivalentModifierMask = .command
        quit.target = self
        quit.image = contextSymbol("power")
        menu.addItem(quit)
        return menu
    }
    private func addContextItem(to menu: NSMenu, title: String, symbol: String, action: Selector) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.image = contextSymbol(symbol)
        menu.addItem(item)
    }
    /// Template symbols follow the menu's light/dark appearance.
    private func contextSymbol(_ name: String) -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        image?.isTemplate = true
        return image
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
    @objc func showSettings() {
        closePopover(reason: "open settings"); model.selectedTab = "general"
        DashboardWindowController.shared.show(model: model)
    }
    @objc private func quit() { NSApplication.shared.terminate(nil) }
}

/// The menu bar's readout wording as plain values: the status item's accessible description,
/// its tooltip and the context menu's Retry item. Kept out of `StatusBarController.update()` so
/// the same text can be compared with the dashboard and popover without creating a status item.
struct MenuBarReadoutText: Equatable {
    var description: String
    var toolTip: String

    /// `battery` is the snapshot the menu bar draws (the shared readout's last successful one).
    @MainActor init(model: BatteryModel, battery: BatterySnapshot, now: Date) {
        let freshness = model.readoutStatus(now: now)
        let failed = model.readoutAttemptFailed
        let hasReading = battery.available
        let refreshing = model.readoutRefreshing
        let status = model.statusReadout
        // Same classification as the Status heading and sentence: a power-source heading already
        // says "Last known power source…"; a mode heading (Calibration, Top Up, …) carries no
        // reading freshness, so the percentage itself is marked whenever the reading is retained,
        // not only after a failed refresh.
        let retained: Bool = { if case .lastKnown = status.freshness { return true } else { return false } }()
        let retainedPrefix = retained && hasReading && !status.isPowerSource ? "Last known " : ""
        let notEnforced = model.limitEnforcement == .notEnforced
        description = "ChargeGarden · " + model.statusAccessibilityTitle + (notEnforced ? " · " + LimitEnforcementCopy.menuDescription : "") + " · " + retainedPrefix + BatteryReadoutCopy.percentageAccessibility(percent: battery.percent, available: hasReading) + " · battery reading " + freshness.title + (failed ? " · latest refresh failed" : "") + (refreshing ? " · refreshing" : "")
        var tipParts = ["ChargeGarden · " + status.title]
        if hasReading {
            tipParts.append(BatteryReadoutCopy.percentageText(percent: battery.percent, available: hasReading))
            if battery.watts.isFinite, abs(battery.watts) >= 0.5 { tipParts.append(String(format: "%+.0f W", battery.watts)) }
            if battery.temperature != nil { tipParts.append(model.temperatureText(battery.temperature)) }
        }
        toolTip = tipParts.joined(separator: " · ") + "\n" + (notEnforced ? LimitEnforcementCopy.menuToolTip(limit: model.currentLimit) + "\n" : "")
            + status.explanation + "\n" + model.readoutLine(now: now)
    }

    /// The context menu's Retry item, or nil when the readout needs no retry. Disabled while the
    /// shared read is pending, matching the popover button.
    @MainActor static func retryItem(model: BatteryModel) -> (title: String, enabled: Bool, toolTip: String)? {
        guard model.readoutNeedsRetry() else { return nil }
        let refreshing = model.readoutRefreshing
        return (BatteryReadoutCopy.menuTitle(refreshing: refreshing), !refreshing, BatteryReadoutCopy.menuToolTip(refreshing: refreshing))
    }
}
