import SwiftUI
import AppKit
import Combine

// Split from StatusBarController.swift (relay3 item 5): popover lifecycle, positioning and event monitors.

/// Warm-repeat policy for the menu popover. The first open still pays for a real window; habitual
/// reopens inside this bounded window reuse the closed popover instead of allocating another one.
/// The timeout keeps a one-off open from retaining the view/window graph indefinitely.
enum PopoverWarmthPolicy {
    static let retentionSeconds: TimeInterval = 30
}

extension StatusBarController {
    func obtainPopoverContent(size: CGSize, visibleSize: CGSize? = nil) -> NSHostingController<PopoverRoot> {
        popoverReleaseWork?.cancel()
        popoverReleaseWork = nil
        let root = PopoverRoot(model: model, size: size, visibleSize: visibleSize) { [weak self] preferred in
            self?.updatePopoverContentSize(preferred)
        }
        if let existing = popoverContent {
            if existing.rootView.size != size || existing.rootView.visibleSize != visibleSize {
                existing.rootView = root
            }
            return existing
        }
        let created = NSHostingController(rootView: root)
        popoverContent = created
        return created
    }

    func updatePopoverContentSize(_ size: CGSize) {
        guard let activePopover, activePopover.contentSize != size else { return }
        activePopover.contentSize = size
    }

    func schedulePopoverRelease() {
        popoverReleaseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.activePopover == nil, self.closingPopover == nil else { return }
            self.standbyPopover?.contentViewController = nil
            self.standbyPopover = nil
            self.popoverContent = nil
            StatusIcon.trimCaches()
        }
        popoverReleaseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + PopoverWarmthPolicy.retentionSeconds, execute: work)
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
            popoverAnchorButton = nil
            stopPopoverMonitors()
            model.popoverShown = false
        }
        if closed === closingPopover { closingPopover = nil }
        if let content = popoverContent, closed.contentViewController === content {
            if activePopover == nil {
                // A completed close can be re-shown cheaply. Keep the popover object with the same
                // hosted content attached; the bounded release above still tears both down. If a new
                // popover somehow owns the content already, detach this old one instead.
                if standbyPopover !== closed { standbyPopover?.contentViewController = nil }
                standbyPopover = closed
            } else if activePopover?.contentViewController !== content {
                closed.contentViewController = nil
            }
        }
        if activePopover == nil && closingPopover == nil {
            schedulePopoverRelease()
        }
    }

    func popoverDidShow(_ notification: Notification) {
        let ms = (CFAbsoluteTimeGetCurrent() - popoverRequested) * 1000
        Self.perfLog.debug("popover shown in \(ms, format: .fixed(precision: 1)) ms")
    }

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
        let visibleSize = window.screen?.visibleFrame.size
        let size = visibleSize.map { PopoverLayout.size(on: $0) } ?? PopoverLayout.preferredSize
        let content = obtainPopoverContent(size: size, visibleSize: visibleSize)
        // Detach the shared hosting controller from any still-animating closing popover before
        // attaching it to the new one, so an earlier close completion cannot clear it.
        if let closingPopover {
            closingPopover.contentViewController = nil
            self.closingPopover = nil
        }
        let popover: NSPopover
        if let standbyPopover {
            popover = standbyPopover
            self.standbyPopover = nil
        } else {
            popover = NSPopover()
        }
        popover.behavior = .applicationDefined
        popover.delegate = self
        popover.animates = model.state.preferences.popupAnimation && !Motion.reduced
        if popover.contentViewController !== content { popover.contentViewController = content }
        popover.contentSize = size
        activePopover = popover
        installPopoverMonitors()
        popoverRequested = CFAbsoluteTimeGetCurrent()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: PopoverLayout.preferredEdge(isFlipped: button.isFlipped))
        let ms = (CFAbsoluteTimeGetCurrent() - popoverRequested) * 1000
        if activePopover === popover && popover.isShown { popoverAnchorButton = button }
        Self.perfLog.info("popover show() returned in \(ms, format: .fixed(precision: 1)) ms")
        if let popoverWindow = popover.contentViewController?.view.window {
            popoverWindow.collectionBehavior.insert([.canJoinAllSpaces, .fullScreenAuxiliary])
            popoverWindow.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
            popoverWindow.orderFrontRegardless()
            popoverWindow.makeKey()
        }
    }

    func closePopover(reason: String = "unspecified") {
        stopPopoverMonitors()
        guard let popover = activePopover else { return }
        Self.perfLog.info("closing popover: \(reason, privacy: .public)")
        activePopover = nil
        popoverAnchorButton = nil
        closingPopover = popover
        model.popoverShown = false
        popover.performClose(nil)
    }

    func installPopoverMonitors() {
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

    func stopPopoverMonitors() {
        if let localEventMonitor { NSEvent.removeMonitor(localEventMonitor); self.localEventMonitor = nil }
        if let globalEventMonitor { NSEvent.removeMonitor(globalEventMonitor); self.globalEventMonitor = nil }
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver); self.spaceObserver = nil }
    }
}
