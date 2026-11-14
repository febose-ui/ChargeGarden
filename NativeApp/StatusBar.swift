import AppKit
import SwiftUI
import Combine

@MainActor final class StatusBarController: NSObject, NSPopoverDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private var subscription: AnyCancellable?
    private let model: BatteryModel
    private var updateQueued = false
    private var lastAppearance: String?
    private var lastTitle: NSAttributedString?
    private var lastToolTip: String?
    init(model: BatteryModel) {
        self.model = model; super.init()
        popover.behavior = .transient
        popover.delegate = self
        if let button = item.button { button.target = self; button.action = #selector(clicked); button.sendAction(on: [.leftMouseUp, .rightMouseUp]) }
        // objectWillChange fires once per changed property; coalesce them into one redraw.
        subscription = model.objectWillChange.sink { [weak self] _ in
            guard let self, !self.updateQueued else { return }
            self.updateQueued = true
            DispatchQueue.main.async { self.updateQueued = false; self.update() }
        }
        update()
    }
    // The popover's SwiftUI tree exists only while it is open, so hidden views are not re-rendered on
    // every model change.
    func popoverWillShow(_ notification: Notification) {
        if popover.contentViewController == nil { popover.contentViewController = NSHostingController(rootView: ReferenceAppView(model: model, menu: true)) }
    }
    func popoverDidShow(_ notification: Notification) { model.popoverShown = true }
    func popoverDidClose(_ notification: Notification) { model.popoverShown = false; popover.contentViewController = nil }
    func update() {
        guard let button = item.button else { return }
        let preferences = model.state.preferences
        let hasText = !preferences.menuItems.isEmpty
        let shouldShow = preferences.iconStyle != "none" || hasText
        if item.isVisible != shouldShow { item.isVisible = shouldShow }
        let tint: NSColor = preferences.lowPowerTint && ((model.battery.plugged && model.lowPowerAdapter) || (!model.battery.plugged && model.lowPowerBattery)) ? .systemYellow : .labelColor
        // Only touch the status item when its appearance changed; every assignment makes the menu bar
        // relayout and redraw.
        let appearance = [preferences.iconStyle, model.menuSymbol, model.statusTitle, tint.description, String(model.battery.percent <= 20)].joined(separator: "|")
        if appearance != lastAppearance {
            lastAppearance = appearance
            if preferences.iconStyle != "none" {
            let baseImage = NSImage(systemSymbolName: model.menuSymbol, accessibilityDescription: model.statusTitle)
            let image = preferences.iconStyle == "colored" ? baseImage?.withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [model.battery.percent <= 20 ? .systemRed : .systemGreen])) : baseImage
            image?.isTemplate = preferences.iconStyle != "colored"
            button.image = image
            button.contentTintColor = preferences.iconStyle == "colored" ? (model.battery.percent <= 20 ? .systemRed : .systemGreen) : tint
            } else { button.image = nil }
        }
        let text = NSMutableAttributedString()
        for key in preferences.menuItems {
            let value = model.metric(key); if value.isEmpty { continue }
            if text.length > 0 { text.append(NSAttributedString(string: String(repeating: " ", count: max(1, Int(preferences.menuSpacing) / 2)))) }
            if preferences.menuItemIcons.contains(key), let metric = MenuMetric.catalog.first(where: { $0.id == key }), let image = NSImage(systemSymbolName: metric.symbol, accessibilityDescription: metric.title) {
                image.isTemplate = true
                let attachment = NSTextAttachment(); attachment.image = image; attachment.bounds = CGRect(x: 0, y: -2, width: 12, height: 12)
                text.append(NSAttributedString(attachment: attachment)); text.append(NSAttributedString(string: " "))
            }
            text.append(NSAttributedString(string: value, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular), .foregroundColor: tint]))
        }
        if lastTitle.map({ !$0.isEqual(to: text) }) ?? true { lastTitle = text; button.attributedTitle = text; button.imagePosition = .imageLeading }
        let toolTip = "ChargeGarden · " + model.statusTitle
        if toolTip != lastToolTip { lastToolTip = toolTip; button.toolTip = toolTip }
    }
    @objc private func clicked() {
        if NSApplication.shared.currentEvent?.type == .rightMouseUp {
            switch model.state.preferences.rightClickAction {
            case "context": showContext(); return
            case "topUp": Task { await model.run(.init(action: .topUp)) }; return
            case "pause": Task { await model.run(.init(action: .pause)) }; return
            case "dashboard": showMain(); return
            default: break
            }
        }
        guard let button = item.button else { return }
        if popover.isShown { popover.performClose(nil) } else {
            popover.animates = model.state.preferences.popupAnimation
            if popover.contentViewController == nil { popover.contentViewController = NSHostingController(rootView: ReferenceAppView(model: model, menu: true)) }
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }
    private func showContext() {
        let menu = NSMenu()
        for (title, selector) in [("Top Up", #selector(topUp)), ("Pause Charging", #selector(pause)), ("Resume Charging", #selector(resume)), ("Dashboard", #selector(showMain)), ("Quit", #selector(quit))] {
            let action = NSMenuItem(title: title, action: selector, keyEquivalent: ""); action.target = self; menu.addItem(action)
        }
        item.menu = menu; item.button?.performClick(nil); item.menu = nil
    }
    @objc private func topUp() { Task { await model.run(.init(action: .topUp)) } }
    @objc private func pause() { Task { await model.run(.init(action: .pause)) } }
    @objc private func resume() { Task { await model.run(.init(action: .resume)) } }
    @objc private func showMain() {
        popover.performClose(nil); model.selectedTab = "dashboard"
        NSApplication.shared.activate(ignoringOtherApps: true)
        NSApplication.shared.windows.first(where: { $0.title == "ChargeGarden" })?.makeKeyAndOrderFront(nil)
    }
    @objc private func quit() { NSApplication.shared.terminate(nil) }
}
