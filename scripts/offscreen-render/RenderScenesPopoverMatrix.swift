#if SELF_TEST
import SwiftUI
import AppKit
import CryptoKit

/// Hosted popover geometry scanner. The scan uses real NSHostingView layout and an unordered
/// borderless window object (never ordered onto any screen), then normalises SwiftUI/AppKit view
/// frames into either popover-root or scroll-document coordinates. It is a render scanner rather
/// than a source-only approximation, but nothing becomes visible or active.
extension RenderContext {
    private struct PopoverMatrixMode {
        var suffix: String
        var reduceMotion: Bool
        var reduceTransparency: Bool
        var increaseContrast: Bool
    }

    private struct PopoverMatrixKey: Hashable {
        var language: String
        var typeLabel: String
        var listName: String
        var displayHeight: Int
    }

    private struct PopoverMatrixCellResult: Codable {
        var cell: String
        var measurementKey: String
        var violationCount: Int
    }

    private struct PopoverMatrixManifest: Codable {
        var schemaVersion: Int
        var cells: [PopoverMatrixCellResult]
        var reports: [String: LayoutScanReport]
        var violationsByMeasurement: [String: [LayoutScanViolation]]
        var violationCount: Int
        var failingCells: [String]
    }

    private struct SurfaceMatrixManifest: Codable {
        var schemaVersion: Int
        var cells: [LayoutScanReport]
        var violations: [LayoutScanViolation]
        var violationCount: Int
        var failingCells: [String]
    }

    private struct ScanControlSeed {
        var className: String
        var rect: LayoutScanRect
        var scrollID: String?
        var enabled: Bool
    }

    @MainActor private func walkViews(_ root: NSView, _ body: (NSView, Int, NSView?) -> Void) {
        func walk(_ view: NSView, _ depth: Int, _ parent: NSView?) {
            body(view, depth, parent)
            for subview in view.subviews { walk(subview, depth + 1, view) }
        }
        walk(root, 0, nil)
    }

    @MainActor private func containsControl(_ view: NSView) -> Bool {
        if view is NSControl { return true }
        return view.subviews.contains(where: containsControl)
    }

    @MainActor private func controlEnabled(_ view: NSView) -> Bool {
        if let control = view as? NSControl { return control.isEnabled }
        for subview in view.subviews where containsControl(subview) {
            if let control = subview as? NSControl { return control.isEnabled }
            if !controlEnabled(subview) { return false }
        }
        return true
    }

    /// Harvest the outermost focus/keyboard/native-control proxies visible in the current hosted
    /// tree. SwiftUI's private view names are not treated as API; they are renderer evidence only,
    /// and duplicate focus/key proxies for the same frame are collapsed below.
    @MainActor private func harvestControls(host: NSView, scrollDocuments: [ObjectIdentifier: (id: String, document: NSView)]) -> [ScanControlSeed] {
        var seeds: [ScanControlSeed] = []
        var scrollForView: [ObjectIdentifier: (id: String, document: NSView)] = [:]
        func inheritedScroll(for view: NSView) -> (id: String, document: NSView)? {
            var current: NSView? = view
            while let node = current {
                if let found = scrollDocuments[ObjectIdentifier(node)] ?? scrollForView[ObjectIdentifier(node)] { return found }
                current = node.superview
            }
            return nil
        }
        var controlAncestors: Set<ObjectIdentifier> = []
        func walk(_ view: NSView, insideControl: Bool) {
            let typeName = String(describing: type(of: view))
            let focusCandidate = typeName.contains("_FocusRingView") || typeName.contains("KeyViewProxy")
            let nativeCandidate = typeName.contains("AppKitPlatformViewHost") && containsControl(view)
            let candidate = (focusCandidate || nativeCandidate) && !insideControl && !view.isHidden && view.alphaValue > 0.01 && view.frame.width > 0 && view.frame.height > 0
            if candidate {
                var rect: CGRect
                var scrollID: String?
                if let scroll = inheritedScroll(for: view) {
                    rect = view.convert(view.bounds, to: scroll.document)
                    scrollID = scroll.id
                } else {
                    rect = view.convert(view.bounds, to: host)
                }
                seeds.append(ScanControlSeed(className: typeName, rect: LayoutScanRect(rect).rounded(), scrollID: scrollID, enabled: controlEnabled(view)))
                controlAncestors.insert(ObjectIdentifier(view))
            }
            for subview in view.subviews { walk(subview, insideControl: insideControl || candidate) }
        }
        // Record scroll-view membership once before control harvesting. Views inside the document
        // are found by ancestry, so no SwiftUI implementation detail is needed for this part.
        for (_, scroll) in scrollDocuments {
            scrollForView[ObjectIdentifier(scroll.document)] = scroll
        }
        walk(host, insideControl: false)

        // KeyViewProxy and _FocusRingView often describe the same SwiftUI control. Keep the
        // focus-ring measurement because it is the keyboard-visible target and drop exact duplicates.
        var deduped: [ScanControlSeed] = []
        for seed in seeds {
            let duplicate = deduped.contains { existing in
                existing.scrollID == seed.scrollID && abs(existing.rect.x - seed.rect.x) < 0.51 && abs(existing.rect.y - seed.rect.y) < 0.51 &&
                abs(existing.rect.width - seed.rect.width) < 0.51 && abs(existing.rect.height - seed.rect.height) < 0.51
            }
            if !duplicate { deduped.append(seed) }
        }
        return deduped
    }

    @MainActor private func measureText(_ text: String, size: CGFloat, weight: NSFont.Weight, typeSize: DynamicTypeSize, available: Double, id: String, primary: Bool = true) -> LayoutScanTextMeasurement {
        let font = NSFont.systemFont(ofSize: size * DS.Font.typeScale(typeSize), weight: weight)
        let width = Double((text as NSString).size(withAttributes: [.font: font]).width)
        return LayoutScanTextMeasurement(id: id, text: text, requiredWidth: (width * 100).rounded() / 100, availableWidth: available, primary: primary)
    }

    @MainActor private func longestRealCopy(_ body: @MainActor () -> String) -> String {
        let original = CopyText.preference.rawValue
        var longest = ""
        for language in ["english", "portuguese"] {
            CopyText.setPreference(language)
            let candidate = body()
            if candidate.count > longest.count { longest = candidate }
        }
        CopyText.setPreference(original)
        return longest
    }

    @MainActor private func measureLongestCopy(_ body: @escaping @MainActor () -> String, size: CGFloat, weight: NSFont.Weight, typeSize: DynamicTypeSize, available: Double, id: String) -> LayoutScanTextMeasurement {
        measureText(longestRealCopy(body), size: size, weight: weight, typeSize: typeSize, available: available, id: id)
    }

    /// Primary single-line labels whose available width is known from the compact-card layout
    /// contract. Body copy already wraps through fixedSize; these are the labels that can still
    /// become an ellipsis if the row contract regresses.
    @MainActor private func popoverPrimaryTextMeasurements(typeSize: DynamicTypeSize, popoverWidth: CGFloat) -> [LayoutScanTextMeasurement] {
        let contentWidth = Double(popoverWidth - PopoverLayout.horizontalPadding * 2 - DS.Space.m * 2)
        let padding = Double(DS.Inset.controlHorizontalCompact * 2)
        return [
            measureLongestCopy({ AppText.WidgetCharge.topUp }, size: DS.Font.actionLabelSmallSize, weight: .semibold, typeSize: typeSize, available: contentWidth - padding, id: "charge-action-top-up"),
            measureLongestCopy({ AppText.WidgetCharge.dischargeAction }, size: DS.Font.actionLabelSmallSize, weight: .semibold, typeSize: typeSize, available: contentWidth - padding, id: "charge-action-discharge"),
            measureLongestCopy({ AppText.WidgetCharge.stopCharging }, size: DS.Font.actionLabelSmallSize, weight: .semibold, typeSize: typeSize, available: contentWidth - padding, id: "charge-action-stop"),
            measureLongestCopy({ AppText.Common.apply }, size: DS.Font.actionLabelSmallSize, weight: .semibold, typeSize: typeSize, available: contentWidth - padding, id: "charge-apply"),
        ]
    }

    /// Geometry scanner shared by the popover matrix and the reference/onboarding surface matrix.
    /// The root is hosted in an unordered borderless window object; lazy scroll content is then
    /// materialised in an identical-width tall host. Control identifiers are assigned only after
    /// deterministic geometric sorting, so the scanner does not encode Dictionary iteration noise.
    @MainActor private func scanHostedSurface<Content: View>(rootView: Content, size: CGSize, cell: String, texts: [LayoutScanTextMeasurement], ready: @MainActor (NSView) -> Bool = { _ in true }) async -> LayoutScanReport {
        func seedKey(_ seed: ScanControlSeed) -> String {
            [seed.scrollID ?? "root", seed.className, String(seed.rect.x), String(seed.rect.y), String(seed.rect.width), String(seed.rect.height)].joined(separator: "|")
        }
        func pump(_ host: NSView, _ delay: TimeInterval = 0.03) {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(delay))
            host.layoutSubtreeIfNeeded()
        }
        // The scanner itself is MainActor. Pumping without yielding can leave the very
        // SwiftUI/AppKit continuations that finish lazy scroll geometry unable to start.
        func settle(_ host: NSView, _ delay: TimeInterval = 0.03) async {
            pump(host, delay)
            await Task.yield()
            try? await Task.sleep(nanoseconds: 1_000_000)
            pump(host, 0)
        }
        func scrollSignature(_ objects: [(id: String, scroll: NSScrollView, document: NSView)], host: NSView) -> String {
            objects.map { item in
                let viewport = LayoutScanRect(item.scroll.convert(item.scroll.bounds, to: host)).rounded()
                let document = LayoutScanRect(item.document.bounds).rounded()
                let visible = LayoutScanRect(item.scroll.documentVisibleRect).rounded()
                return "\(item.id)|\(viewport)|\(document)|\(visible)"
            }.joined(separator: ";")
        }
        func settledScrolls(_ host: NSView, cell: String, phase: String) async -> [(id: String, scroll: NSScrollView, document: NSView)] {
            var objects = collectScrolls(host: host)
            var last = scrollSignature(objects, host: host)
            var identicalTurns = 0
            for _ in 0..<40 {
                await settle(host, 0.02)
                objects = collectScrolls(host: host)
                let current = scrollSignature(objects, host: host)
                if current == last { identicalTurns += 1 } else { identicalTurns = 0; last = current }
                if identicalTurns >= 1 { return objects }
            }
            print("surface scan ERROR: scroll geometry did not become stable for \(cell) during \(phase)")
            exit(1)
        }
        func collectScrolls(host: NSView) -> [(id: String, scroll: NSScrollView, document: NSView)] {
            var result: [(id: String, scroll: NSScrollView, document: NSView)] = []
            walkViews(host) { view, _, _ in
                if let scroll = view as? NSScrollView, let document = scroll.documentView, !result.contains(where: { $0.scroll === scroll }) {
                    result.append(("scroll-\(result.count)", scroll, document))
                }
            }
            return result
        }
        func scrollMap(_ objects: [(id: String, scroll: NSScrollView, document: NSView)]) -> [ObjectIdentifier: (id: String, document: NSView)] {
            var result: [ObjectIdentifier: (id: String, document: NSView)] = [:]
            for item in objects { result[ObjectIdentifier(item.document)] = (item.id, item.document) }
            return result
        }
        func harvestInto(_ host: NSView, _ objects: [(id: String, scroll: NSScrollView, document: NSView)], _ harvested: inout [String: ScanControlSeed]) {
            let documents = scrollMap(objects)
            for seed in harvestControls(host: host, scrollDocuments: documents) { harvested[seedKey(seed)] = seed }
        }

        let host = NSHostingView(rootView: rootView)
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.animationBehavior = .none
        window.contentView = host
        let readinessDeadline = Date().addingTimeInterval(10)
        while !ready(host) && Date() < readinessDeadline { await settle(host) }
        guard ready(host) else {
            print("surface scan ERROR: readiness condition did not settle for \(cell)")
            exit(1)
        }
        await settle(host)

        let scrollObjects = await settledScrolls(host, cell: cell, phase: "normal host")
        var scrollMeasurements: [LayoutScanScrollView] = []
        for item in scrollObjects {
            let viewport = LayoutScanRect(item.scroll.convert(item.scroll.bounds, to: host)).rounded()
            let document = LayoutScanRect(item.document.bounds).rounded()
            let visible = LayoutScanRect(item.scroll.documentVisibleRect).rounded()
            scrollMeasurements.append(LayoutScanScrollView(id: item.id, viewport: viewport, document: document, visibleDocument: visible))
        }

        var normalHarvested: [String: ScanControlSeed] = [:]
        harvestInto(host, scrollObjects, &normalHarvested)
        var merged: [String: ScanControlSeed] = normalHarvested.filter { $0.value.scrollID == nil }
        let maxOverflow = scrollObjects.map { max(0, $0.document.bounds.height - $0.scroll.documentVisibleRect.height) }.max() ?? 0
        if maxOverflow > 8 {
            let tallSize = CGSize(width: size.width, height: max(size.height + maxOverflow + 2, 8192))
            let tallHost = NSHostingView(rootView: rootView)
            tallHost.frame = CGRect(origin: .zero, size: tallSize)
            let tallWindow = NSWindow(contentRect: CGRect(origin: .zero, size: tallSize), styleMask: [.borderless], backing: .buffered, defer: false)
            tallWindow.animationBehavior = .none
            tallWindow.contentView = tallHost
            let tallDeadline = Date().addingTimeInterval(10)
            while !ready(tallHost) && Date() < tallDeadline { await settle(tallHost) }
            guard ready(tallHost) else {
                print("surface scan ERROR: tall-host readiness condition did not settle for \(cell)")
                exit(1)
            }
            await settle(tallHost)
            let tallScrollObjects = await settledScrolls(tallHost, cell: cell, phase: "tall host")
            var tallHarvested: [String: ScanControlSeed] = [:]
            harvestInto(tallHost, tallScrollObjects, &tallHarvested)
            for (key, seed) in tallHarvested where seed.scrollID != nil { merged[key] = seed }
            for (index, tallItem) in tallScrollObjects.enumerated() where index < scrollMeasurements.count {
                let trueDocument = LayoutScanRect(tallItem.document.bounds).rounded()
                if trueDocument.height > scrollMeasurements[index].document.height {
                    scrollMeasurements[index].document = trueDocument
                }
            }
            tallWindow.orderOut(nil)
            tallWindow.contentView = nil
        } else {
            for (key, seed) in normalHarvested { merged[key] = seed }
        }

        let orderedSeeds = merged.values.sorted {
            ($0.scrollID ?? "", $0.rect.y, $0.rect.x, $0.rect.width, $0.rect.height, $0.className) <
            ($1.scrollID ?? "", $1.rect.y, $1.rect.x, $1.rect.width, $1.rect.height, $1.className)
        }
        let controls = orderedSeeds.enumerated().map { index, seed in
            LayoutScanControl(id: "c\(index)-\(seed.className)", className: seed.className, rect: seed.rect, scrollID: seed.scrollID, enabled: seed.enabled)
        }.sorted { ($0.scrollID ?? "", $0.rect.y, $0.rect.x, $0.id) < ($1.scrollID ?? "", $1.rect.y, $1.rect.x, $1.id) }
        window.orderOut(nil)
        window.contentView = nil
        return LayoutScanReport(cell: cell,
                                root: LayoutScanRect(x: 0, y: 0, width: Double(size.width), height: Double(size.height)).rounded(),
                                controls: controls,
                                scrollViews: scrollMeasurements,
                                texts: texts)
    }

    @MainActor private func scanPopover(typeSize: DynamicTypeSize, typeLabel: String, displayHeight: Int, listName: String, widgets: [String], calibrating: Bool, cell: String) async -> LayoutScanReport {
        model.state.preferences.popoverWidgets = widgets
        if calibrating {
            model.calibration = ["phase": "DischargeToThreshold", "paused": false]
        } else {
            model.calibration = [:]
        }
        let visible = CGSize(width: 1440, height: CGFloat(displayHeight))
        let size = PopoverLayout.size(on: visible, typeSize: typeSize)
        return await scanHostedSurface(rootView: PopoverRoot(model: model, size: size).dynamicTypeSize(typeSize), size: size, cell: cell,
                                 texts: popoverPrimaryTextMeasurements(typeSize: typeSize, popoverWidth: size.width))
    }

    /// Primary single-line navigation labels in the reference window. Section subtitles and body
    /// copy explicitly wrap; sidebar rows are the remaining fixed single-line text contract.
    @MainActor private func referencePrimaryTextMeasurements(typeSize: DynamicTypeSize) -> [LayoutScanTextMeasurement] {
        let sidebarWidth: CGFloat = typeSize.isAccessibilitySize ? 280 : 220
        let available = Double(sidebarWidth - (DS.Layout.sidebarContentHorizontal * 2) - (DS.Layout.sidebarRowHorizontal * 2) - 24 - 10)
        return NavSection.all.map { section in
            measureLongestCopy({ section.title }, size: DS.Font.sidebarRowSize, weight: .regular, typeSize: typeSize, available: available, id: "sidebar-\(section.id)")
        }
    }

    @MainActor private func scanReferencePage(_ tab: String, typeSize: DynamicTypeSize, cell: String) async -> LayoutScanReport {
        model.selectedTab = tab
        let size = CGSize(width: 1000, height: 810)
        return await scanHostedSurface(rootView: ReferenceAppView(model: model).dynamicTypeSize(typeSize), size: size, cell: cell,
                                 texts: referencePrimaryTextMeasurements(typeSize: typeSize),
                                 ready: { host in referenceSearchFieldReady(host, typeSize: typeSize) })
    }

    @MainActor private func scanOnboarding(step: Int, typeSize: DynamicTypeSize, cell: String) async -> LayoutScanReport {
        let size = CGSize(width: 560, height: typeSize.isAccessibilitySize ? 640 : 470)
        return await scanHostedSurface(rootView: OnboardingView(model: model, initialStep: step).dynamicTypeSize(typeSize), size: size, cell: cell, texts: [])
    }

    @MainActor func renderSurfaceMatrixSmoke() async {
        Motion.overrideReduceMotion = false
        DS.overrideIncreaseContrast = false
        var reports: [LayoutScanReport] = []
        for typeSize in [DynamicTypeSize.large, DynamicTypeSize.accessibility5] {
            reports.append(await scanReferencePage("general", typeSize: typeSize, cell: "smoke-general-\(uiTypeSizeLabel(typeSize))"))
            reports.append(await scanOnboarding(step: 0, typeSize: typeSize, cell: "smoke-onboarding-\(uiTypeSizeLabel(typeSize))"))
        }
        for report in reports {
            let violations = LayoutScanEvaluator.violations(for: report)
            print("surface smoke \(report.cell) root \(report.root) scrolls \(report.scrollViews.count) controls \(report.controls.count) violations \(violations.count)")
            for violation in violations.prefix(20) { print("violation \(violation.rule): \(violation.detail)") }
        }
        exit(0)
    }

    @MainActor func renderPopoverMatrixSmoke() async {
        Motion.overrideReduceMotion = false
        DS.overrideIncreaseContrast = false
        let start = Date()
        let report = await scanPopover(typeSize: .accessibility5, typeLabel: "accessibility5", displayHeight: 700,
                                 listName: "all-widgets", widgets: (PopoverCatalog.widgets + PopoverCatalog.graphs).map(\.id), calibrating: false,
                                 cell: "smoke")
        let violations = LayoutScanEvaluator.violations(for: report)
        print("smoke scan seconds \(Date().timeIntervalSince(start)) root \(report.root) scrolls \(report.scrollViews.count) controls \(report.controls.count) violations \(violations.count)")
        for scroll in report.scrollViews { print("scroll \(scroll)") }
        for control in report.controls.prefix(40) { print("control \(control)") }
        for violation in violations { print("violation \(violation.rule): \(violation.detail)") }
        exit(0)
    }

    @MainActor func renderPopoverMatrix() async {
        var results: [PopoverMatrixCellResult] = []
        var scans: [PopoverMatrixKey: (report: LayoutScanReport, violations: [LayoutScanViolation])] = [:]
        let originalWidgets = model.state.preferences.popoverWidgets
        let originalLanguage = model.state.preferences.copyLanguage
        let originalTheme = model.state.preferences.theme
        let originalTab = model.selectedTab
        let modes = [
            PopoverMatrixMode(suffix: "default", reduceMotion: false, reduceTransparency: false, increaseContrast: false),
            PopoverMatrixMode(suffix: "reduce-motion", reduceMotion: true, reduceTransparency: false, increaseContrast: false),
            PopoverMatrixMode(suffix: "reduce-transparency", reduceMotion: false, reduceTransparency: true, increaseContrast: false),
            PopoverMatrixMode(suffix: "increase-contrast", reduceMotion: false, reduceTransparency: false, increaseContrast: true),
            PopoverMatrixMode(suffix: "combined", reduceMotion: true, reduceTransparency: true, increaseContrast: true),
        ]
        for (language, languageSuffix) in [("english", "en"), ("portuguese", "pt")] {
            CopyText.setPreference(language)
            model.state.preferences.copyLanguage = language
            let catalogIDs = (PopoverCatalog.widgets + PopoverCatalog.graphs).map(\.id)
            let longest = catalogIDs.sorted { lhs, rhs in
                let left = PopoverCatalog.title(lhs), right = PopoverCatalog.title(rhs)
                return left.count == right.count ? lhs < rhs : left.count > right.count
            }
            let lists: [(name: String, widgets: [String], calibrating: Bool)] = [
                ("default-three", ["status", "flow", "specs"], false),
                ("all-widgets", catalogIDs, false),
                ("longest-titles", longest, false),
                ("calibrating", ["status", "flow", "specs"], true),
            ]
            for typeSize in DynamicTypeSize.allCases {
                let typeLabel = uiTypeSizeLabel(typeSize)
                for displayHeight in [700, 900, 1440] {
                    for list in lists {
                        let key = PopoverMatrixKey(language: language, typeLabel: typeLabel, listName: list.name, displayHeight: displayHeight)
                        let keyText = "\(languageSuffix)-\(typeLabel)-\(list.name)-h\(displayHeight)"
                        for theme in ["light", "dark"] {
                            for mode in modes {
                                model.state.preferences.theme = theme
                                model.state.preferences.reduceTransparency = mode.reduceTransparency
                                Motion.overrideReduceMotion = mode.reduceMotion
                                DS.overrideIncreaseContrast = mode.increaseContrast
                                let cell = "\(keyText)-\(theme)-\(mode.suffix)"
                                if scans[key] == nil {
                                    let started = Date()
                                    let report = await scanPopover(typeSize: typeSize, typeLabel: typeLabel, displayHeight: displayHeight,
                                                             listName: list.name, widgets: list.widgets, calibrating: list.calibrating, cell: cell)
                                    scans[key] = (report, LayoutScanEvaluator.violations(for: report))
                                    print("matrix measured \(scans.count)/288 \(keyText) in \(String(format: "%.2f", Date().timeIntervalSince(started)))s")
                                }
                                var scan = scans[key]!
                                scan.report.cell = cell
                                scan.violations = scan.violations.map { LayoutScanViolation(cell: cell, rule: $0.rule, detail: $0.detail) }
                                results.append(PopoverMatrixCellResult(cell: cell, measurementKey: keyText, violationCount: scan.violations.count))
                            }
                        }
                    }
                }
            }
        }
        Motion.overrideReduceMotion = nil
        DS.overrideIncreaseContrast = nil
        model.state.preferences.popoverWidgets = originalWidgets
        model.state.preferences.copyLanguage = originalLanguage
        model.state.preferences.theme = originalTheme
        model.state.preferences.reduceTransparency = false
        model.calibration = [:]
        CopyText.setPreference("system")

        var reports: [String: LayoutScanReport] = [:]
        var violationsByMeasurement: [String: [LayoutScanViolation]] = [:]
        for (key, scan) in scans {
            let keyText = "\(key.language == "english" ? "en" : "pt")-\(key.typeLabel)-\(key.listName)-h\(key.displayHeight)"
            var report = scan.report
            report.cell = keyText
            reports[keyText] = report
            violationsByMeasurement[keyText] = scan.violations
        }
        let violations = scans.values.flatMap(\.violations)
        let violationCount = results.reduce(0) { $0 + $1.violationCount }
        let failing = results.filter { $0.violationCount > 0 }.map(\.cell)
        let manifest = PopoverMatrixManifest(schemaVersion: 2, cells: results, reports: reports, violationsByMeasurement: violationsByMeasurement,
                                             violationCount: violationCount, failingCells: failing)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            let data = try encoder.encode(manifest)
            let url = out.appendingPathComponent("popover-matrix-manifest.json")
            try data.write(to: url, options: .atomic)
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            try? (digest + "  popover-matrix-manifest.json\n").write(to: out.appendingPathComponent("SHA256SUMS"), atomically: true, encoding: .utf8)
        } catch {
            print("popover-matrix manifest write failed: \(error)")
        }
        print("popover matrix: \(results.count) cells, \(scans.count) unique measured layouts, \(violationCount) cell violations (\(violations.count) unique measured violations), \(failing.count) failing cells")
        if !failing.isEmpty { print("first failing cells: \(failing.prefix(30).joined(separator: ", "))") }

        // Reference-window and onboarding geometry matrix. This covers every navigation page in
        // English and Portuguese at the default and largest accessibility text sizes, plus every
        // onboarding step. Geometry is independent of theme here; contrast is audited separately.
        var surfaceReports: [LayoutScanReport] = []
        var surfaceViolations: [LayoutScanViolation] = []
        let surfacePages = ["dashboard", "insights", "charge", "magsafe", "energy", "sleep", "schedule", "shortcuts", "general", "appearance", "menubar", "popover", "features", "help"]
        for (language, languageSuffix) in [("english", "en"), ("portuguese", "pt")] {
            CopyText.setPreference(language)
            model.state.preferences.copyLanguage = language
            for typeSize in [DynamicTypeSize.large, DynamicTypeSize.accessibility5] {
                let typeLabel = uiTypeSizeLabel(typeSize)
                for tab in surfacePages {
                    let cell = "\(languageSuffix)-\(typeLabel)-page-\(tab)"
                    let report = await scanReferencePage(tab, typeSize: typeSize, cell: cell)
                    surfaceReports.append(report)
                    surfaceViolations.append(contentsOf: LayoutScanEvaluator.violations(for: report))
                }
                for step in 0...5 {
                    let cell = "\(languageSuffix)-\(typeLabel)-onboarding-\(step)"
                    let report = await scanOnboarding(step: step, typeSize: typeSize, cell: cell)
                    surfaceReports.append(report)
                    surfaceViolations.append(contentsOf: LayoutScanEvaluator.violations(for: report))
                }
            }
        }
        CopyText.setPreference(originalLanguage == "system" ? "system" : originalLanguage)
        model.state.preferences.copyLanguage = originalLanguage
        model.selectedTab = originalTab
        let surfaceFailing = Array(Set(surfaceViolations.map(\.cell))).sorted()
        let surfaceManifest = SurfaceMatrixManifest(schemaVersion: 1, cells: surfaceReports, violations: surfaceViolations,
                                                    violationCount: surfaceViolations.count, failingCells: surfaceFailing)
        do {
            let data = try encoder.encode(surfaceManifest)
            let url = out.appendingPathComponent("surface-matrix-manifest.json")
            try data.write(to: url, options: .atomic)
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            let sumsURL = out.appendingPathComponent("SHA256SUMS")
            let existing = (try? String(contentsOf: sumsURL, encoding: .utf8)) ?? ""
            try? (existing + digest + "  surface-matrix-manifest.json\n").write(to: sumsURL, atomically: true, encoding: .utf8)
        } catch {
            print("surface-matrix manifest write failed: \(error)")
        }
        print("surface matrix: \(surfaceReports.count) cells, \(surfaceViolations.count) violations, \(surfaceFailing.count) failing cells")
        if !surfaceFailing.isEmpty { print("first failing surface cells: \(surfaceFailing.prefix(30).joined(separator: ", "))") }
        print("helper writes attempted: \(helper.writes.count) \(helper.writes)")
        exit(violationCount == 0 && surfaceViolations.isEmpty ? 0 : 1)
    }
}
#endif
