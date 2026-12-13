import SwiftUI
import AppKit

@MainActor final class RenderContext {
    let out: URL
    let only: Set<String>?
    let temp: URL
    let now: Date
    let fixed: BatterySnapshot
    let points: [TelemetryPoint]
    let helper: ReadOnlyHelper
    let model: BatteryModel

    init(out: URL, only: Set<String>?, temp: URL, now: Date, fixed: BatterySnapshot, points: [TelemetryPoint], helper: ReadOnlyHelper, model: BatteryModel) {
        self.out = out
        self.only = only
        self.temp = temp
        self.now = now
        self.fixed = fixed
        self.points = points
        self.helper = helper
        self.model = model
    }

    struct MenuBarReviewRow {
        let name: String
        let icon: NSImage?
        let title: NSAttributedString
    }

    /// Draw the exact menu-bar content into three clipping boxes. The notch column shows the
    /// camera housing at the left edge of the available trailing strip; it is an explicit layout
    /// simulation, not a claim about undocumented menu-bar internals.
    func writeMenuBarReview(rows: [MenuBarReviewRow], dark: Bool, to url: URL) {
        let size = CGSize(width: 980, height: 88 + rows.count * 62)
        let image = NSImage(size: size, flipped: true) { rect in
            (dark ? NSColor(calibratedWhite: 0.09, alpha: 1) : NSColor(calibratedWhite: 0.94, alpha: 1)).setFill()
            rect.fill()
            let ink: NSColor = dark ? .white : NSColor(calibratedWhite: 0.04, alpha: 1)
            let secondary: NSColor = dark ? NSColor(calibratedWhite: 0.72, alpha: 1) : NSColor(calibratedWhite: 0.34, alpha: 1)
            let labelFont = NSFont.systemFont(ofSize: 11, weight: .medium)
            let headerFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
            func text(_ value: String, at point: NSPoint, color: NSColor = secondary, font: NSFont = labelFont) {
                NSAttributedString(string: value, attributes: [.font: font, .foregroundColor: color]).draw(at: point)
            }
            text("Menu-bar variants clipped to simulated trailing widths — exact ChargeGarden glyphs, font and spacing", at: NSPoint(x: 18, y: 14), color: ink, font: headerFont)
            let columns: [(name: String, width: CGFloat, notch: Bool)] = [
                ("narrow · 160 pt", 160, false),
                ("notch side · 220 pt", 220, true),
                ("wide · 360 pt", 360, false),
            ]
            var xPositions: [CGFloat] = []
            var x: CGFloat = 150
            for column in columns {
                xPositions.append(x)
                text(column.name, at: NSPoint(x: x, y: 38), color: ink, font: headerFont)
                x += column.width + 25
            }
            for (rowIndex, row) in rows.enumerated() {
                let y = 64 + CGFloat(rowIndex) * 62
                text(row.name, at: NSPoint(x: 18, y: y + 8), color: ink, font: headerFont)
                for (columnIndex, column) in columns.enumerated() {
                    let cell = NSRect(x: xPositions[columnIndex], y: y, width: column.width, height: 26)
                    (dark ? NSColor(calibratedWhite: 0.18, alpha: 1) : NSColor(calibratedWhite: 0.86, alpha: 1)).setFill()
                    NSBezierPath(roundedRect: cell, xRadius: 4, yRadius: 4).fill()
                    if column.notch {
                        NSColor.black.setFill()
                        NSBezierPath(roundedRect: NSRect(x: cell.minX, y: cell.minY, width: 28, height: 26), xRadius: 6, yRadius: 6).fill()
                    }
                    NSGraphicsContext.saveGraphicsState()
                    NSBezierPath(rect: cell).addClip()
                    let iconSize = row.icon?.size ?? .zero
                    let titleSize = row.title.size()
                    let gap: CGFloat = iconSize.width > 0 && titleSize.width > 0 ? MenuBarLayout.imageTitleGap : 0
                    let contentWidth = MenuBarLayout.horizontalPadding + iconSize.width + gap + titleSize.width
                    var cursor = cell.maxX - contentWidth + MenuBarLayout.horizontalPadding / 2
                    if let icon = row.icon {
                        let iconHeight = min(iconSize.height, 18)
                        icon.draw(in: NSRect(x: cursor, y: cell.midY - iconHeight / 2, width: iconSize.width, height: iconHeight))
                        cursor += iconSize.width + gap
                    }
                    row.title.draw(at: NSPoint(x: cursor, y: cell.midY - titleSize.height / 2))
                    NSGraphicsContext.restoreGraphicsState()
                    (contentWidth <= column.width ? secondary : NSColor.systemRed).setStroke()
                    NSBezierPath(roundedRect: cell, xRadius: 4, yRadius: 4).stroke()
                    text(String(format: "content %.0f pt", contentWidth), at: NSPoint(x: cell.minX, y: cell.maxY + 7), color: contentWidth <= column.width ? secondary : .systemRed)
                }
            }
            return true
        }
        if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
    }

    @MainActor func write<V: View>(_ view: V, size: CGSize, dark: Bool, to url: URL,
                                   ready: @MainActor () -> Bool = { true }, readyDescription: String? = nil) async {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host; window.orderBack(nil)
        host.layoutSubtreeIfNeeded()

        func pump(_ slice: TimeInterval = 0.02) {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(slice))
        }
        // This executable has no application event loop of its own. A bare Task.sleep only suspends
        // the capture function; it does not reliably drain DispatchQueue.main work, animation
        // timers or deferred AppKit layout. Pump the run loop, then yield the MainActor so work
        // created by those sources can start. The readiness half is condition-based (used by the
        // settings-search scroll evidence); the timed half lets animations finish after that state
        // is reached, while the same pumping prevents load from deciding when they start.
        let readinessDeadline = Date().addingTimeInterval(2)
        while !ready() && Date() < readinessDeadline {
            pump()
            await Task.yield()
            host.layoutSubtreeIfNeeded()
        }
        if !ready() {
            print("render ERROR: readiness condition did not settle: \(readyDescription ?? "unspecified capture")")
            window.orderOut(nil)
            exit(1)
        }
        // Give first-turn dispatch and layout work one real chance to start, then let the pixel
        // stream decide how long to wait. A fixed 1.5 s pause made every artifact pay the worst
        // animation cost even when the tree was already stable; continuing animations are not
        // trusted here because consecutive captures keep differing until they finish.
        pump()
        await Task.yield()
        host.layoutSubtreeIfNeeded()
        func capture() -> (rep: NSBitmapImageRep, bytes: Data)? {
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4,
                                             hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                  let planes = rep.bitmapData else { return nil }
            host.cacheDisplay(in: host.bounds, to: rep)
            return (rep, Data(bytes: planes, count: rep.bytesPerRow * rep.pixelsHigh))
        }
        // Layout and text input geometry can settle through more than one deferred AppKit turn.
        // Require two consecutive pixel captures to be byte-identical after another pumped run-loop
        // turn. A static view finishes in milliseconds; a running animation keeps changing the
        // pixels and therefore extends the wait until it actually finishes (or fails loudly at the
        // deadline). Continuous animation would never stabilize; the renderer's copied sources pin
        // those inputs, so a stable pair is evidence that the hosted tree rather than luck produced
        // the artifact.
        guard var previous = capture() else {
            print("render ERROR: bitmap capture unavailable")
            window.orderOut(nil)
            exit(1)
        }
        var stable = false
        let stabilityDeadline = Date().addingTimeInterval(2)
        while Date() < stabilityDeadline {
            pump(0.05)
            await Task.yield()
            host.layoutSubtreeIfNeeded()
            guard let current = capture() else { continue }
            if current.bytes == previous.bytes {
                try? current.rep.representation(using: .png, properties: [:])?.write(to: url)
                stable = true
                break
            }
            previous = current
        }
        if !stable {
            print("render ERROR: capture did not reach pixel stability")
            window.orderOut(nil)
            exit(1)
        }
        window.orderOut(nil)
    }
}
