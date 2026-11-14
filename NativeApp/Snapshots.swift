import SwiftUI
import AppKit

/// `ChargeGarden --snapshots <dir>` renders every dashboard page, the popover and the live status
/// icons to PNG files without showing anything on screen, so the UI can be reviewed (and compared
/// between builds) on a Mac where screen recording isn't allowed. Reads state, never writes it.
@MainActor enum Snapshots {
    static var directory: URL? {
        guard let index = CommandLine.arguments.firstIndex(of: "--snapshots"), CommandLine.arguments.count > index + 1 else { return nil }
        return URL(fileURLWithPath: CommandLine.arguments[index + 1], isDirectory: true)
    }
    static let pages = ["dashboard", "charge", "features", "sleep", "energy", "schedule", "shortcuts", "popover", "menubar", "other", "general", "help"]
    static func run(model: BatteryModel, to directory: URL) async {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for _ in 0..<40 { await model.refresh(); if model.gardenReady { break }; try? await Task.sleep(nanoseconds: 250_000_000) }
        model.popoverShown = true // lets live readings and samplers publish as they do on screen
        try? await Task.sleep(nanoseconds: 6_000_000_000)
        for page in pages {
            model.selectedTab = page
            await write(ReferenceAppView(model: model), size: CGSize(width: 1000, height: 1500), to: directory.appendingPathComponent("page-\(page).png"))
        }
        await write(ReferenceAppView(model: model, menu: true).frame(width: 440, height: 720), size: CGSize(width: 440, height: 720), to: directory.appendingPathComponent("popover.png"))
        model.popoverEditing = true
        await write(ReferenceAppView(model: model, menu: true).frame(width: 440, height: 720), size: CGSize(width: 440, height: 720), to: directory.appendingPathComponent("popover-editing.png"))
        model.popoverEditing = false
        await write(IconSheet(), size: CGSize(width: 520, height: 150), to: directory.appendingPathComponent("status-icons.png"))
        NSApplication.shared.terminate(nil)
    }
    private static func write<V: View>(_ view: V, size: CGSize, to url: URL) async {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host; window.orderBack(nil)
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(nanoseconds: 700_000_000)
        host.layoutSubtreeIfNeeded()
        if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: url)
        }
        window.orderOut(nil)
    }
    /// The live status glyphs as they appear in a light and a dark menu bar.
    struct IconSheet: View {
        let states: [(String, ChargePolicy.LiveState, String?)] = [("Charging", .charging, nil), ("Holding", .holding, nil), ("Plugged, on battery", .pluggedDischarging, nil), ("Unplugged", .onBattery, nil), ("Heat", .holding, StatusIcon.badge(heat: true, topUp: false, calibrating: false)), ("Top Up", .charging, StatusIcon.badge(heat: false, topUp: true, calibrating: false)), ("Calibration", .charging, StatusIcon.badge(heat: false, topUp: false, calibrating: true))]
        var body: some View {
            VStack(spacing: 0) {
                row(dark: false); row(dark: true)
            }
        }
        func row(dark: Bool) -> some View {
            HStack(spacing: 14) {
                ForEach(states, id: \.0) { item in
                    VStack(spacing: 4) {
                        let symbols = StatusIcon.symbol(for: item.1)
                        if let image = StatusIcon.image(base: symbols.base, badge: item.2 ?? symbols.badge, description: item.0) {
                            Image(nsImage: image).renderingMode(.template).foregroundStyle(dark ? Color.white : Color.black)
                        }
                        Text(item.0).font(.system(size: 8)).foregroundStyle(dark ? Color.white : Color.black)
                    }.frame(width: 58)
                }
            }.frame(width: 520, height: 75).background(dark ? Color(white: 0.15) : Color(white: 0.92))
        }
    }
}
