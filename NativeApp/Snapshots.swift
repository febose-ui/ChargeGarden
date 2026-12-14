import SwiftUI
import AppKit

/// `ChargeGarden --snapshots <dir>` renders every dashboard page, the popover (normal and edit mode),
/// onboarding and the live status icons to PNG files without showing anything on screen, so the UI can
/// be reviewed (and compared between builds) on a Mac where screen recording isn't allowed. Every
/// screen is rendered in both Light and Dark using a distinct filename prefix. Reads state, never
/// writes it: the theme is swapped in memory only and the original value is restored before exit.
@MainActor enum Snapshots {
    static var directory: URL? {
        guard let index = CommandLine.arguments.firstIndex(of: "--snapshots"), CommandLine.arguments.count > index + 1 else { return nil }
        return URL(fileURLWithPath: CommandLine.arguments[index + 1], isDirectory: true)
    }
    static let pages = ["dashboard", "insights", "charge", "features", "sleep", "energy", "schedule", "shortcuts", "popover", "menubar", "appearance", "magsafe", "general", "help"]

    static func run(model: BatteryModel, to directory: URL) async {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            report(AppText.Snapshots.couldNotCreateDirectory(path: directory.path, error: error.localizedDescription))
            exit(1)
        }
        var failures: [String] = []
        for _ in 0..<40 { await model.refresh(); if model.gardenReady { break }; try? await Task.sleep(nanoseconds: 250_000_000) }
        model.popoverShown = true // lets live readings and samplers publish as they do on screen
        try? await Task.sleep(nanoseconds: 6_000_000_000)

        // Swap only the in-memory theme to produce both appearances from one live model. Nothing here
        // calls customize()/persist(), so the user's saved theme is never written; the original value
        // is restored below before the app terminates.
        model.state.preferences.onboardingCompleted = true // render onboarding separately
        model.state.preferences.restoreWindowLayout = false
        let savedTheme = model.state.preferences.theme
        for theme in ["light", "dark"] {
            model.state.preferences.theme = theme
            let prefix = theme == "light" ? "light" : "dark"
            for page in pages {
                model.selectedTab = page
                let pageURL = directory.appendingPathComponent("\(prefix)-page-\(page).png")
                if !(await write(ReferenceAppView(model: model), size: CGSize(width: 1000, height: 1500), dark: theme == "dark", to: pageURL)) { failures.append(pageURL.path) }
            }
            let popoverURL = directory.appendingPathComponent("\(prefix)-popover.png")
            if !(await write(PopoverRoot(model: model), size: PopoverLayout.preferredSize, dark: theme == "dark", to: popoverURL)) { failures.append(popoverURL.path) }
            model.popoverEditing = true
            let editingURL = directory.appendingPathComponent("\(prefix)-popover-editing.png")
            if !(await write(PopoverRoot(model: model), size: PopoverLayout.preferredSize, dark: theme == "dark", to: editingURL)) { failures.append(editingURL.path) }
            model.popoverEditing = false
            // Onboarding normally appears inside a themed sheet, so give the standalone render the
            // same background and colour scheme the sheet inherits from the main window.
            let onboardingURL = directory.appendingPathComponent("\(prefix)-onboarding.png")
            if !(await write(Themed(theme: theme, accent: model.accentColor) { OnboardingView(model: model) }, size: CGSize(width: 560, height: 470), dark: theme == "dark", to: onboardingURL)) { failures.append(onboardingURL.path) }
        }
        model.state.preferences.theme = savedTheme

        // The icon sheet already draws each glyph in a light and a dark menu-bar row.
        let iconsURL = directory.appendingPathComponent("status-icons.png")
        if !(await write(IconSheet(), size: CGSize(width: 520, height: 150), to: iconsURL)) { failures.append(iconsURL.path) }
        if !failures.isEmpty {
            report(AppText.Snapshots.failedToWriteImages(count: failures.count, paths: failures.joined(separator: ", ")))
            exit(1)
        }
        NSApplication.shared.terminate(nil)
    }

    private static func report(_ message: String) {
        AppLog.snapshots.error("\(message, privacy: .private)")
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }

    private static func write<V: View>(_ view: V, size: CGSize, dark: Bool = false, to url: URL) async -> Bool {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
        // SwiftUI's preferredColorScheme recolours SwiftUI views but AppKit-backed controls (menu
        // pickers, toggles, steppers) resolve their colours from the window's effective appearance.
        // Set it explicitly so both themes render faithfully offscreen.
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host; window.orderBack(nil)
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(nanoseconds: 700_000_000)
        host.layoutSubtreeIfNeeded()
        // Render at 1x pixels so the PNGs stay a reasonable size for review and for the repository.
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                   pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        var written = false
        if let rep {
            host.cacheDisplay(in: host.bounds, to: rep)
            do {
                guard let data = rep.representation(using: .png, properties: [:]) else {
                    report(AppText.Snapshots.couldNotEncodePNG(path: url.path))
                    window.orderOut(nil)
                    return false
                }
                try data.write(to: url)
                written = true
            } catch {
                report(AppText.Snapshots.couldNotWritePNG(path: url.path, error: error.localizedDescription))
            }
        }
        window.orderOut(nil)
        return written
    }

    /// Applies the same theme plumbing the app's windows use, for views (like onboarding) that
    /// normally inherit it from a sheet's host window.
    struct Themed<Content: View>: View {
        let theme: String
        let accent: Color
        @ViewBuilder var content: Content
        var body: some View {
            content
                .background(DS.windowBackground(dark: theme == "dark"))
                .preferredColorScheme(theme == "light" ? .light : .dark)
                .readableAccentTint(accent)
                .environment(\.cardAccent, accent)
                .copyLanguageEnvironment()
        }
    }

    /// The live status glyphs as they appear in a light and a dark menu bar.
    struct IconSheet: View {
        let states: [(String, ChargePolicy.LiveState, String?)] = [(AppText.Snapshots.charging, .charging, nil), (AppText.Snapshots.holding, .holding, nil), (AppText.Snapshots.pluggedOnBattery, .pluggedDischarging, nil), (AppText.Snapshots.unplugged, .onBattery, nil), (AppText.Snapshots.heat, .holding, StatusIcon.badge(heat: true, topUp: false, calibrating: false)), (AppText.Snapshots.topUp, .charging, StatusIcon.badge(heat: false, topUp: true, calibrating: false)), (AppText.Snapshots.calibration, .charging, StatusIcon.badge(heat: false, topUp: false, calibrating: true))]
        var body: some View {
            VStack(spacing: DS.Space.none) {
                row(dark: false); row(dark: true)
            }
        }
        func row(dark: Bool) -> some View {
            HStack(spacing: 14) {
                ForEach(states, id: \.0) { item in
                    VStack(spacing: DS.Space.xs) {
                        let symbols = StatusIcon.symbol(for: item.1)
                        if let image = StatusIcon.image(base: symbols.base, badge: item.2 ?? symbols.badge, description: item.0) {
                            Image(nsImage: image).renderingMode(.template).foregroundStyle(dark ? Color.white : Color.black)
                        }
                        Text(item.0).font(DS.Font.snapshotLabel).foregroundStyle(dark ? Color.white : Color.black)
                    }.frame(width: 58)
                }
            }.frame(width: 520, height: 75).background(dark ? Color(white: 0.15) : Color(white: 0.92))
        }
    }
}
