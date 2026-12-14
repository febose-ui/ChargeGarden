import SwiftUI
import AppKit

extension RenderContext {
    @MainActor func renderNarrow() async {
        // Narrowest supported widths, normal and largest text: the window at its 920 pt minimum,
        // the power-flow strip at the 328/408 pt widths the native checks use, the popover.
        for theme in ["light", "dark"] {
            model.state.preferences.theme = theme
            let dark = theme == "dark"
            for (suffix, size) in [("", DynamicTypeSize.large), ("-xxxl", DynamicTypeSize.accessibility5)] {
                for page in ["dashboard", "insights", "general", "charge", "sleep"] {
                    model.selectedTab = page
                    await write(ReferenceAppView(model: model).dynamicTypeSize(size), size: CGSize(width: 920, height: page == "dashboard" ? 1100 : 900), dark: dark,
                                to: out.appendingPathComponent("\(theme)-\(page)-920\(suffix).png"),
                                ready: { host in referenceSearchFieldReady(host, typeSize: size) }, readyDescription: "settings search field reached \(size) metrics")
                }
                for width in [CGFloat(328), 408] {
                    await write(Snapshots.Themed(theme: theme, accent: model.accentColor) { PowerFlowBar(model: model, tracksVisibility: false).padding(8) }.dynamicTypeSize(size),
                                size: CGSize(width: width + 16, height: 72), dark: dark, to: out.appendingPathComponent("\(theme)-flowbar-\(Int(width))\(suffix).png"))
                }
                await write(PopoverRoot(model: model).dynamicTypeSize(size), size: PopoverLayout.preferredSize, dark: dark, to: out.appendingPathComponent("\(theme)-popover\(suffix).png"))
                model.popoverEditing = true
                await write(PopoverRoot(model: model).dynamicTypeSize(size), size: PopoverLayout.preferredSize, dark: dark, to: out.appendingPathComponent("\(theme)-popover-editing\(suffix).png"))
                model.popoverEditing = false
                let editorHeight: CGFloat = size == .large ? 520 : 620
                await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                    PopoverAddSection(model: model)
                        .padding(PopoverLayout.horizontalPadding)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }.dynamicTypeSize(size), size: CGSize(width: PopoverLayout.preferredSize.width, height: editorHeight), dark: dark,
                            to: out.appendingPathComponent("\(theme)-popover-add-editor\(suffix).png"))
            }
        }
        print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
        exit(0)
    
    }

    @MainActor func renderAudit() async {
        // Fresh full-page audit matrix (relay8b): every navigation page/settings tab in both
        // themes, both copy languages, default and accessibility-5 type, plus the popover. These
        // are real hosted windows at the supported minimum width; tall viewports expose as much
        // scrollable content as possible without resizing controls differently from the app.
        let pages = ["dashboard", "insights", "charge", "magsafe", "energy", "sleep", "schedule", "shortcuts", "menubar", "popover", "appearance", "general", "features", "help"]
        let defaultWidgets = model.state.preferences.popoverWidgets
        for theme in ["light", "dark"] {
            model.state.preferences.theme = theme
            let dark = theme == "dark"
            for (langSuffix, lang) in [("", "english"), ("-pt", "portuguese")] {
                CopyText.setPreference(lang)
                model.state.preferences.copyLanguage = lang
                for (suffix, size) in [("", DynamicTypeSize.large), ("-a11y5", DynamicTypeSize.accessibility5)] {
                    let height: CGFloat = size == .large ? 1_250 : 1_800
                    for page in pages {
                        model.selectedTab = page
                        await write(ReferenceAppView(model: model).dynamicTypeSize(size), size: CGSize(width: 920, height: height), dark: dark,
                                    to: out.appendingPathComponent("\(theme)-audit-\(page)\(langSuffix)\(suffix).png"),
                                    ready: { host in referenceSearchFieldReady(host, typeSize: size) }, readyDescription: "settings search field reached \(size) metrics")
                    }
                    model.state.preferences.popoverWidgets = defaultWidgets
                    await write(PopoverRoot(model: model).dynamicTypeSize(size), size: PopoverLayout.preferredSize, dark: dark,
                                to: out.appendingPathComponent("\(theme)-audit-menupopover\(langSuffix)\(suffix).png"))
                    for style in ["health", "power"] {
                        model.state.preferences.popoverWidgets = PopoverPreset.find(style).widgets
                        await write(PopoverRoot(model: model).dynamicTypeSize(size), size: PopoverLayout.preferredSize, dark: dark,
                                    to: out.appendingPathComponent("\(theme)-audit-menupopover-\(style)\(langSuffix)\(suffix).png"))
                    }
                    model.state.preferences.popoverWidgets = defaultWidgets
                    await write(Snapshots.Themed(theme: theme, accent: model.accentColor) { OnboardingView(model: model).dynamicTypeSize(size) },
                                size: CGSize(width: 620, height: size == .large ? 520 : 720), dark: dark,
                                to: out.appendingPathComponent("\(theme)-audit-onboarding\(langSuffix)\(suffix).png"))
                }
            // The menu-bar item itself does not use Dynamic Type, but language changes its value copy.
            // These clipped variants exercise the real glyphs, font, spacing and notch truncation path.
            var menuReading = fixed
            menuReading.percent = 72; menuReading.hardwarePercent = 71.8; menuReading.plugged = false; menuReading.physicalAdapter = false
            menuReading.charging = false; menuReading.watts = -12.5
            let percent = MetricFormatting.text("percentage", battery: menuReading, fahrenheit: false) ?? "—"
            let remaining = model.measuredTimeEstimate(snapshot: menuReading, now: now).map { BatteryTimeCalculationCopy.menuText($0) } ?? "—"
            let power = MetricFormatting.text("power", battery: menuReading, fahrenheit: false) ?? "—"
            let ink: NSColor = dark ? .white : NSColor(calibratedWhite: 0.04, alpha: 1)
            let base = StatusIcon.image(base: "leaf", badge: nil, description: "ChargeGarden menu bar fixture")
            let icon = base.map { StatusIcon.tinted($0, color: ink, key: "menubar-audit|\(theme)") }
            let rows = [
                MenuBarReviewRow(name: "icon only", icon: icon, title: MenuBarLayout.attributedTitle(values: [], menuSpacing: 5, hiddenIcons: [], color: ink, tintKey: theme)),
                MenuBarReviewRow(name: "percent", icon: icon, title: MenuBarLayout.attributedTitle(values: [("percentage", percent)], menuSpacing: 5, hiddenIcons: [], color: ink, tintKey: theme)),
                MenuBarReviewRow(name: "compact", icon: nil, title: MenuBarLayout.attributedTitle(values: [("percentage", percent), ("remaining", remaining), ("power", power)], menuSpacing: 5, hiddenIcons: ["remaining", "power"], color: ink, tintKey: theme)),
            ]
            writeMenuBarReview(rows: rows, dark: dark, to: out.appendingPathComponent("\(theme)-audit-menubaritem\(langSuffix).png"))
            }
        }
        CopyText.setPreference("system")
        print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
        exit(0)
    
    }

    @MainActor func renderControls() async {
        // Focused native-control evidence (relay8b): real settings surfaces in both themes,
        // both copy languages and default/accessibility-5 text. The same filenames are rendered
        // before and after control changes so the font growth is directly comparable.
        var editorTask = ScheduledTask()
        editorTask.name = "Control render"
        editorTask.action = .topUp
        editorTask.repeatRule = .weekly
        editorTask.start = now.addingTimeInterval(2 * 3600)
        editorTask.nextRun = editorTask.start
        for theme in ["light", "dark"] {
            model.state.preferences.theme = theme
            let dark = theme == "dark"
            for (langSuffix, lang) in [("", "english"), ("-pt", "portuguese")] {
                CopyText.setPreference(lang)
                for (suffix, size) in [("", DynamicTypeSize.large), ("-a11y5", DynamicTypeSize.accessibility5)] {
                    let height: CGFloat = size == .large ? 980 : 1420
                    let surfaces: [(String, AnyView)] = [
                        ("charge", AnyView(ChargeReferenceSettings(model: model))),
                        ("sleep", AnyView(AdvancedSleepSettings(model: model))),
                        ("appearance", AnyView(AppearanceSettings(model: model))),
                        ("energy", AnyView(VStack(spacing: 20) { PowerModeWidget(model: model, forceExpanded: true); EnergyOptions(model: model) })),
                        ("schedule", AnyView(ScheduleEditor(task: editorTask, highPower: true) { _ in }))
                    ]
                    for (name, surface) in surfaces {
                        await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                            surface
                                .dsFont(size: DS.Font.pageSubtitleSize)
                                .toggleStyle(SettingsSwitchStyle())
                                .buttonStyle(PillButtonStyle())
                                .padding(24)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                .dynamicTypeSize(size)
                        }, size: CGSize(width: 920, height: height), dark: dark,
                                    to: out.appendingPathComponent("\(theme)-controls-\(name)\(langSuffix)\(suffix).png"))
                    }
                }
            }
        }
        CopyText.setPreference("system")
        print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
        exit(0)
    
    }

    @MainActor func renderPagesA11y() async {
        // Every settings page at accessibility-5, light, Portuguese, for the large-type sweep.
        model.state.preferences.theme = "light"
        CopyText.setPreference("portuguese")
        for page in ["dashboard", "appearance", "schedule", "shortcuts", "help", "features", "magsafe", "popover", "general", "charge", "sleep", "energy", "menubar"] {
            model.selectedTab = page
            await write(ReferenceAppView(model: model).dynamicTypeSize(.accessibility5), size: CGSize(width: 1000, height: 1800), dark: false,
                        to: out.appendingPathComponent("\(page)-a11y.png"),
                        ready: { host in referenceSearchFieldReady(host, typeSize: .accessibility5) }, readyDescription: "settings search field reached accessibility-5 metrics")
        }
        CopyText.setPreference("system")
        print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
        exit(0)
    
    }

    @MainActor func renderMenuBarPage() async {
        // Menu-bar settings page at default and accessibility-1 type, for row/chip layout review.
        for theme in ["light", "dark"] {
            model.state.preferences.theme = theme
            model.selectedTab = "menubar"
            for (sizeSuffix, size) in [("", DynamicTypeSize.large), ("-a11y", DynamicTypeSize.accessibility1)] {
                await write(ReferenceAppView(model: model).dynamicTypeSize(size), size: CGSize(width: 1000, height: 1500), dark: theme == "dark",
                            to: out.appendingPathComponent("\(theme)-menubar\(sizeSuffix).png"),
                            ready: { host in referenceSearchFieldReady(host, typeSize: size) }, readyDescription: "settings search field reached \(size) metrics")
            }
        }
        print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
        exit(0)
    
    }

    @MainActor func renderUIAccessibility() async {
        // relay9 ui-a11y evidence: lane surfaces under Reduce Motion, Reduce Transparency,
        // Increase Contrast and their combination, in English light/dark at default and
        // accessibility-5 text. The same mode also renders the popover at every Dynamic Type size.
        // PNG count stays reviewable because each image is a contact sheet rather than one frame
        // per surface; the individual surfaces inside it are the production views.
        CopyText.setPreference("english")
        for theme in ["light", "dark"] {
            model.state.preferences.theme = theme
            let dark = theme == "dark"
            await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                PopoverDynamicTypeSheet(model: model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }, size: CGSize(width: 1120, height: 1480), dark: dark,
            to: out.appendingPathComponent("\(theme)-popover-every-dynamic-type.png"))
            let modes: [(suffix: String, reduceMotion: Bool, reduceTransparency: Bool, increaseContrast: Bool)] = [
                ("reduce-motion", true, false, false),
                ("reduce-transparency", false, true, false),
                ("increase-contrast", false, false, true),
                ("combined", true, true, true),
            ]
            for mode in modes {
                Motion.overrideReduceMotion = mode.reduceMotion
                DS.overrideIncreaseContrast = mode.increaseContrast
                model.state.preferences.reduceTransparency = mode.reduceTransparency
                for (typeSuffix, typeSize, height) in [("default", DynamicTypeSize.large, CGFloat(1350)), ("a11y5", DynamicTypeSize.accessibility5, CGFloat(1750))] as [(String, DynamicTypeSize, CGFloat)] {
                    await write(Snapshots.Themed(theme: theme, accent: model.accentColor) {
                        UIAccessibilityModeSheet(model: model, typeSize: typeSize)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .environment(\.accessibilityReduceMotionOverride, mode.reduceMotion)
                    }, size: CGSize(width: 640, height: height), dark: dark,
                    to: out.appendingPathComponent("\(theme)-uiaccessibility-\(mode.suffix)-\(typeSuffix).png"))
                }
            }
            Motion.overrideReduceMotion = nil
            DS.overrideIncreaseContrast = nil
            model.state.preferences.reduceTransparency = false
        }
        CopyText.setPreference("system")
        print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
        exit(0)
    
    }

    @MainActor func renderSearchJump() async {
        // Focused evidence for settings search's exact-control jump. These are interaction-state
        // captures, not part of the standard visual matrix: the target is set before hosting, the
        // offscreen window is given time for ScrollViewReader to consume it, and the captured page
        // should be scrolled so the requested control is centred rather than merely selected.
        model.state.preferences.theme = "light"
        model.selectedTab = "charge"
        model.settingsSearchTarget = SettingsSearchTarget(id: "calibration", page: "charge")
        await write(ReferenceAppView(model: model), size: CGSize(width: 1000, height: 900), dark: false,
                    to: out.appendingPathComponent("light-searchjump-calibration.png"),
                    ready: { _ in model.settingsSearchTarget == nil }, readyDescription: "calibration search target consumed")
        model.selectedTab = "general"
        model.settingsSearchTarget = SettingsSearchTarget(id: "notifications", page: "general")
        await write(ReferenceAppView(model: model), size: CGSize(width: 1000, height: 900), dark: false,
                    to: out.appendingPathComponent("light-searchjump-notifications.png"),
                    ready: { _ in model.settingsSearchTarget == nil }, readyDescription: "notifications search target consumed")
        print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
        exit(0)
    
    }

    @MainActor func renderDocs() async {
        // Same file names and sizes as `ChargeGarden --snapshots`, but from synthetic data.
        for theme in ["light", "dark"] {
            model.state.preferences.theme = theme
            let dark = theme == "dark"
            // Both copy languages, like the states and narrow passes: an english-only sweep of the
            // docs pages is what let the weekday-symbol and axis-locale defects ship unnoticed.
            for (langSuffix, lang) in [("", "english"), ("-pt", "portuguese")] {
                CopyText.setPreference(lang)
                for page in Snapshots.pages {
                    model.selectedTab = page
                    await write(ReferenceAppView(model: model), size: CGSize(width: 1000, height: 1500), dark: dark, to: out.appendingPathComponent("\(theme)-page-\(page)\(langSuffix).png"))
                }
                await write(PopoverRoot(model: model), size: PopoverLayout.preferredSize, dark: dark, to: out.appendingPathComponent("\(theme)-popover\(langSuffix).png"))
                model.popoverEditing = true
                await write(PopoverRoot(model: model), size: PopoverLayout.preferredSize, dark: dark, to: out.appendingPathComponent("\(theme)-popover-editing\(langSuffix).png"))
                model.popoverEditing = false
                await write(Snapshots.Themed(theme: theme, accent: model.accentColor) { OnboardingView(model: model) }, size: CGSize(width: 560, height: 470), dark: dark,
                            to: out.appendingPathComponent("\(theme)-onboarding\(langSuffix).png"))
            }
            CopyText.setPreference("system")
        }
        await write(Snapshots.IconSheet(), size: CGSize(width: 520, height: 150), dark: false, to: out.appendingPathComponent("status-icons.png"))
        print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
        exit(0)
    
    }

    @MainActor func renderDefault() async {
        for theme in ["light", "dark"] {
            model.state.preferences.theme = theme
            let dark = theme == "dark"
            for page in ["dashboard", "insights", "charge", "energy", "sleep", "schedule", "shortcuts", "general", "appearance", "menubar", "popover", "magsafe", "features", "help"] {
                guard only == nil || only!.contains(page) else { continue }
                model.selectedTab = page
                // `tall` in the page list renders whole settings pages for review (relay5), not
                // just the first 900 pt the docs set shows.
                let tall = only?.contains("tall") == true
                await write(ReferenceAppView(model: model), size: CGSize(width: 1000, height: tall ? 2600 : page == "dashboard" ? 1300 : 900), dark: dark,
                            to: out.appendingPathComponent("\(theme)-\(page).png"))
            }
            if only == nil || only!.contains("window") {
                model.selectedTab = "dashboard"
                await write(ReferenceAppView(model: model), size: CGSize(width: 1000, height: 810), dark: dark, to: out.appendingPathComponent("\(theme)-window.png"))
            }
            if only == nil || only!.contains("popover") {
                await write(PopoverRoot(model: model), size: PopoverLayout.preferredSize, dark: dark, to: out.appendingPathComponent("\(theme)-popover-view.png"))
                await write(PopoverRoot(model: model, size: CGSize(width: PopoverLayout.preferredSize.width, height: 620)), size: CGSize(width: PopoverLayout.preferredSize.width, height: 620), dark: dark, to: out.appendingPathComponent("\(theme)-popover-tall.png"))
            }
        }
        print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
        exit(0)
    }
}
