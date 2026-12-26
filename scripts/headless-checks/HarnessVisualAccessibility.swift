import Foundation
import SwiftUI
import AppKit

@MainActor func accessibleText() {
    expect(StatTile.spokenValue(value: "2.0\u{00A0}h", detail: nil) == "2.0 hours", "tile: hours spoken in words")
    expect(StatTile.spokenValue(value: "—", detail: "676 cycles") == "not available, 676 cycles", "tile: a dash is spoken as not available")
    expect(FlowNode.spokenValue(value: "25.6\u{00A0}W", active: true) == "25.6 watts", "flow node: watts spoken in words")
    expect(FlowNode.spokenValue(value: "+0.0\u{00A0}W", active: false) == "+0.0 watts, idle", "flow node: idle is said, not only greyed")
    expect(FlowNode.spokenValue(value: "—", active: false) == "not measured, idle", "flow node: no reading is not measured")
}

/// Fourth accessibility pass (item 17). SwiftUI does not suppress `.contentTransition` or honor
/// Increase Contrast automatically on macOS, so both are enforced here as permanent ratchets:
/// every numeric readout must route through `numericTextUnlessReduced`, hairlines strengthen
/// through `DS.strokeOpacity`/`DS.hairline(dark:increaseContrast:)`, and every action must be a
/// real control (Button/Toggle/Slider/Picker/TextField) so keyboard focus and VoiceOver activation
/// come by construction — an action-bearing `.onTapGesture` is invisible to both.
func accessibilityPass4Checks() {
    // Pure stroke strengthening logic used by CardSurface, SymbolTile and hairlines.
    expect(DS.strokeOpacity(0.075, increaseContrast: false) == 0.075, "increase contrast: off leaves hairline alpha unchanged")
    expect(DS.strokeOpacity(0.075, increaseContrast: true) >= 0.5, "increase contrast: faint hairline strengthens to a legible boundary")
    expect(DS.strokeOpacity(0.18, increaseContrast: true) >= 0.5, "increase contrast: tile overlay strengthens")
    expect(DS.strokeOpacity(0.5, increaseContrast: true) == 0.5, "increase contrast: already-legible strokes are not exaggerated")
    expect(DS.strokeOpacity(0.9, increaseContrast: true) == 0.9, "increase contrast: strong strokes unchanged, never exceeding 1")
    expect(DS.strokeOpacity(1.2, increaseContrast: true) == 1, "increase contrast: result is capped at full opacity")

    let appDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("NativeApp")
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: appDirectory.path)) ?? []).sorted()
    expect(!names.isEmpty, "accessibility pass 4: NativeApp sources are readable")
    var rawTransitions: [String] = []
    var tapGestures: [String] = []
    var unlabeledIconButtons: [String] = []
    var gatedTransitions = 0
    var labelCount = 0
    var materialCount = 0
    for name in names where name.hasSuffix(".swift") && !name.hasPrefix("Checks") && name != "ParityChecks.swift" {
        guard let text = try? String(contentsOf: appDirectory.appendingPathComponent(name), encoding: .utf8) else {
            expect(false, "accessibility pass 4: cannot read \(name)")
            continue
        }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        for (index, line) in lines.enumerated() {
            if line.contains(".contentTransition(.numericText())") {
                rawTransitions.append("\(name):\(index + 1)")
            }
            if line.contains("numericTextUnlessReduced(") && !line.contains("static func numericTextUnlessReduced") {
                gatedTransitions += 1
            }
            if line.contains(".onTapGesture") {
                tapGestures.append("\(name):\(index + 1)")
            }
            if line.contains(".accessibilityLabel") {
                labelCount += line.components(separatedBy: ".accessibilityLabel").count - 1
            }
            if line.range(of: #"(?:^|[^\w])\.(?:thin|regular|thick|ultraThin|ultraThick)Material"#, options: .regularExpression) != nil {
                materialCount += 1
            }
        }
        // Icon-only button scan: a Button whose label content has no visible Text must carry an
        // explicit accessibility label within the button's modifier chain. The scan window covers
        // the label closure plus the trailing modifiers (25 lines), matching how these buttons are
        // written in this codebase.
        for (index, line) in lines.enumerated() {
            guard line.range(of: #"Button\s*(\{|\()"#, options: .regularExpression) != nil else { continue }
            let window = lines[index..<min(index + 25, lines.count)].joined(separator: "\n")
            guard window.contains("Image(systemName") || window.contains("Label(") else { continue }
            let labelRegion = window.components(separatedBy: "label:").count > 1 ? window.components(separatedBy: "label:")[1] : window
            // `Label(title, systemImage:)` always carries a visible text title, so only
            // a bare `Image(systemName:` label without any Text or Label title is icon-only.
            let hasVisibleText = labelRegion.range(of: #"Text\("#, options: .regularExpression) != nil
                || labelRegion.range(of: #"Label\("#, options: .regularExpression) != nil
                || line.range(of: #"Button\(""#, options: .regularExpression) != nil
            if !hasVisibleText && !window.contains(".accessibilityLabel") {
                unlabeledIconButtons.append("\(name):\(index + 1)")
            }
        }
    }
    expect(rawTransitions.isEmpty, "accessibility pass 4: raw numericText transitions bypass reduce-motion gating at \(rawTransitions.prefix(10).joined(separator: ", "))")
    expect(gatedTransitions >= 11, "accessibility pass 4: only \(gatedTransitions) gated numeric transitions, expected at least the audited 11")
    expect(tapGestures.isEmpty, "accessibility pass 4: action-bearing tap gestures are keyboard/VoiceOver-invisible at \(tapGestures.prefix(10).joined(separator: ", "))")
    expect(unlabeledIconButtons.isEmpty, "accessibility pass 4: icon-only buttons without labels at \(unlabeledIconButtons.prefix(10).joined(separator: ", "))")
    expect(labelCount >= 43, "accessibility pass 4: accessibility label coverage regressed to \(labelCount) (audited 43)")
    expect(materialCount == 0, "accessibility pass 4: \(materialCount) Material uses appeared — translucency must degrade deliberately under Reduce Transparency")
}

/// Relay7: the Enhancements presets explain the real reason they are disabled, and calibration
/// progress is one VoiceOver step instead of four loose labels.
@MainActor func enhancementAccessibilityChecks() {
    func blocker(charging: Bool = true, ready: Bool = true, garden: Bool = true, busy: Bool = false,
                 calibrating: Bool = false, override: Bool = false, stopped: Bool = false, fits: Bool = true) -> ChargePresetAvailability.Blocker {
        ChargePresetAvailability.blocker(chargingSupported: charging, ready: ready, gardenReady: garden,
                                         busy: busy, calibrating: calibrating, systemOverride: override,
                                         calibrationStopped: stopped, presetFitsRange: fits)
    }
    expect(blocker(charging: false, ready: false) == .unsupported, "presets: unsupported hardware is the root reason")
    expect(blocker(ready: false, busy: true, fits: false) == .needsHelper, "presets: a missing helper is named before busy or range")
    expect(blocker(garden: false) == .needsHelper, "presets: a missing helper garden is the helper reason")
    expect(blocker(busy: true, calibrating: true) == .calibration, "presets: calibration is named before busy")
    expect(blocker(busy: true, calibrating: true, stopped: true, fits: false) == .calibrationStopped, "presets: a stopped calibration has its own reason before an active one")
    expect(blocker(override: true) == .calibration, "presets: a macOS override is the calibration reason")
    expect(blocker(busy: true, fits: false) == .busy, "presets: a running action is named before the range")
    expect(blocker(fits: false) == .gated, "presets: only the below-80 gate maps to the permission message")
    expect(blocker() == .none, "presets: a usable preset has no blocker")

    CopyText.setPreference("english")
    expect(ChargePresetAvailability.message(.none, target: 50) == "Set the charge limit to 50%", "presets: enabled tooltip keeps its English wording")
    expect(ChargePresetAvailability.message(.needsHelper, target: 50) == "Charge controls need the charging helper.", "presets: helper reason in English")
    expect(ChargePresetAvailability.message(.calibrationStopped, target: 50) == "End the stopped calibration to change charge controls.", "presets: stopped-calibration reason in English")
    // Charge actions (R7-8): capability reasons outrank transient busy, and each action names
    // the blocker the user can actually fix.
    expect(ChargeActionAvailability.topUpBlocker(ready: false, gardenReady: true, busy: true, calibrating: true, calibrationStopped: false, physicalAdapter: true) == .helper,
           "actions: Top Up names the helper first")
    expect(ChargeActionAvailability.topUpBlocker(ready: true, gardenReady: true, busy: true, calibrating: false, calibrationStopped: false, physicalAdapter: false) == .noAdapter,
           "actions: Top Up names the adapter before busy")
    expect(ChargeActionAvailability.topUpBlocker(ready: true, gardenReady: true, busy: false, calibrating: true, calibrationStopped: false, physicalAdapter: true) == .calibration,
           "actions: Top Up names calibration")
    expect(ChargeActionAvailability.topUpBlocker(ready: true, gardenReady: true, busy: true, calibrating: false, calibrationStopped: true, physicalAdapter: true) == .calibrationStopped,
           "actions: Top Up names a stopped calibration")
    expect(ChargeActionAvailability.topUpBlocker(ready: true, gardenReady: true, busy: false, calibrating: false, calibrationStopped: false, physicalAdapter: true) == .none,
           "actions: a possible Top Up has no blocker")
    expect(ChargeActionAvailability.dischargeBlocker(ready: true, gardenReady: true, busy: false, calibrating: false, calibrationStopped: false,
                                                     adapterControl: false, physicalAdapter: false, targetBelowLevel: false) == .firmware,
           "actions: Discharge names firmware capability before the adapter")
    expect(ChargeActionAvailability.dischargeBlocker(ready: true, gardenReady: true, busy: false, calibrating: false, calibrationStopped: false,
                                                     adapterControl: true, physicalAdapter: true, targetBelowLevel: false) == .target,
           "actions: Discharge names a target that is not below the level")
    expect(ChargeActionAvailability.dischargeBlocker(ready: true, gardenReady: true, busy: true, calibrating: false, calibrationStopped: false,
                                                     adapterControl: true, physicalAdapter: true, targetBelowLevel: true) == .busy,
           "actions: Discharge names a running action last")
    expect(ChargeActionAvailability.stopBlocker(ready: true, gardenReady: true, busy: false, calibrating: false, calibrationStopped: false, directControl: false) == .firmware,
           "actions: Pause names firmware control")
    expect(ChargeActionAvailability.stopBlocker(ready: true, gardenReady: true, busy: false, calibrating: false, calibrationStopped: false, directControl: true) == .none,
           "actions: a possible Pause has no blocker")
    expect(ChargeActionAvailability.message(.noAdapter, for: .topUp) == "Top Up is only possible when the power adapter is connected.", "actions: Top Up adapter reason in English")
    expect(ChargeActionAvailability.message(.target, for: .discharge) == "Enter a target below the current battery level.", "actions: discharge target reason in English")
    expect(ChargeActionAvailability.message(.firmware, for: .stop) == "This helper can't pause charging directly.", "actions: pause firmware reason in English")
    expect(ChargeActionAvailability.message(.none, for: .topUp) == nil, "actions: enabled actions have no reason")
    expect(ChargeActionAvailability.resumeBlocker(ready: false, gardenReady: true, busy: false, calibrating: false, calibrationStopped: false) == .helper
           && ChargeActionAvailability.resumeBlocker(ready: true, gardenReady: true, busy: true, calibrating: false, calibrationStopped: false) == .busy
           && ChargeActionAvailability.resumeBlocker(ready: true, gardenReady: true, busy: false, calibrating: false, calibrationStopped: false) == .none,
           "actions: resume needs the helper/calibration gates but not direct pause control")
    expect(CalibrationAvailability.unavailableReason(ready: false, supported: true) == "Install or update the charging helper first."
           && CalibrationAvailability.unavailableReason(ready: true, supported: false) == "Calibration is unavailable on this hardware."
           && CalibrationAvailability.unavailableReason(ready: true, supported: true) == nil,
           "calibration: a missing helper is not reported as missing hardware")
    expect(AppText.WidgetCalibration.progressValue(step: 2, count: 4, stage: "10%") == "Step 2 of 4: 10%", "calibration: progress value in English")
    expect(AppText.FeatureDirectory.openFeature("Dashboard") == "Open Dashboard", "accessibility: Feature Finder Open names the feature")
    expect(AppText.SettingsViews.editTask("Morning top-up") == "Edit Morning top-up", "accessibility: a schedule Edit names the task")
    expect(AppText.ReferenceLayout.useStyle("Minimalist") == "Use Minimalist", "accessibility: popover style button names the style")
    expect(AppText.ReferenceLayout.applySailingRange == "Apply sailing range" && AppText.ReferenceLayout.applyMaximumTemperature == "Apply maximum temperature" && AppText.WidgetCharge.applyChargeLimit == "Apply charge limit",
           "accessibility: the three Apply buttons are distinguishable in English")
    CopyText.setPreference("portuguese")
    expect(ChargePresetAvailability.message(.none, target: 50) == "Defina o limite de carga para 50%", "presets: enabled tooltip in Portuguese")
    expect(ChargePresetAvailability.message(.needsHelper, target: 50) == "Os controlos de carga precisam do auxiliar de carregamento.", "presets: helper reason in Portuguese")
    expect(ChargePresetAvailability.message(.calibrationStopped, target: 50) == "Termine a calibração parada para alterar os controlos de carga.", "presets: stopped-calibration reason in Portuguese")
    expect(AppText.WidgetCalibration.stoppedDetail == "A calibração parou antes de terminar. Verifique o adaptador de corrente, pare-a e tente novamente.", "calibration: stopped detail is translated")
    expect(ChargeActionAvailability.message(.noAdapter, for: .topUp) == "A carga completa só é possível com o adaptador de corrente ligado.", "actions: Top Up adapter reason in Portuguese")
    expect(ChargeActionAvailability.message(.target, for: .discharge) == "Introduza um objetivo abaixo do nível atual da bateria.", "actions: discharge target reason in Portuguese")
    expect(ChargeActionAvailability.message(.firmware, for: .stop) == "Este auxiliar não pode pausar o carregamento diretamente.", "actions: pause firmware reason in Portuguese")
    expect(AppText.ActionCopy.lowPowerUnavailable == "O modo de baixo consumo não está disponível neste Mac.", "actions: low-power menu reason in Portuguese")
    expect(ChargePresetAvailability.message(.gated, target: 50) == "Ative primeiro os limites de carga abaixo de 80% no Controlo de carga.", "presets: below-80 reason in Portuguese")
    expect(AppText.ReferenceLayout.fullAlwaysShowsPowerModeControlsCompact == "Completo mostra sempre os controlos do modo de energia; Compacto oculta o widget até que o modo de baixo ou alto consumo de energia esteja ativo.",
           "settings: the power-mode widget description uses the translated option names")
    expect(AppText.ReferenceLayout.chargeControlModeText("legacy") == "controlo direto" && AppText.ReferenceLayout.chargeControlModeText("firmware") == "controlo por firmware" && AppText.ReferenceLayout.chargeControlModeText("unknown") == "não comunicado",
           "diagnostics: Portuguese hardware backend values are localised, never raw protocol identifiers")
    expect(AppText.Guidance.setupProgress == "Progresso da configuração" && AppText.Guidance.setupStep(step: 3, count: 6) == "Passo 3 de 6", "onboarding: progress is announced in Portuguese")
    expect(CalibrationAvailability.unavailableReason(ready: false, supported: true) == "Instale ou atualize primeiro o auxiliar de carregamento."
           && CalibrationAvailability.unavailableReason(ready: true, supported: false) == "A calibração está indisponível neste hardware.",
           "calibration: the helper and hardware reasons are distinguished in Portuguese")
    expect(AppText.ActionCopy.settingsFileInvalid == "Esse ficheiro não é uma cópia de segurança das definições do ChargeGarden.", "settings restore: an invalid file is explained in Portuguese")
    expect(AppText.Popover.addsWidget == "Adiciona este widget ao popover.", "popover: the add-widget hint is Portuguese")
    expect(MenuBarLayout.moving("b", in: ["a", "b", "c"], offset: -1) == ["b", "a", "c"], "menu bar: an item moves up one place")
    expect(MenuBarLayout.moving("b", in: ["a", "b", "c"], offset: 1) == ["a", "c", "b"], "menu bar: an item moves down one place")
    expect(MenuBarLayout.moving("a", in: ["a", "b", "c"], offset: -1) == ["a", "b", "c"], "menu bar: the first item cannot move up")
    expect(MenuBarLayout.moving("c", in: ["a", "b", "c"], offset: 1) == ["a", "b", "c"], "menu bar: the last item cannot move down")
    expect(MenuBarLayout.moving("x", in: ["a", "b", "c"], offset: 1) == ["a", "b", "c"], "menu bar: a missing item is a no-op")
    expect(AppText.WidgetCalibration.progressValue(step: 2, count: 4, stage: "10%") == "Passo 2 de 4: 10%", "calibration: progress value in Portuguese")
    expect(AppText.FeatureDirectory.openFeature("Painel") == "Abrir Painel" && AppText.ReferenceLayout.useStyle("Minimalista") == "Utilizar Minimalista", "accessibility: repeated Open/Use buttons name their target in Portuguese")
    expect(AppText.SettingsViews.editTask("Carga da manhã") == "Editar Carga da manhã", "accessibility: the schedule Edit names the task in Portuguese")
    expect(AppText.ReferenceLayout.applySailingRange == "Aplicar intervalo de oscilação" && AppText.ReferenceLayout.applyMaximumTemperature == "Aplicar temperatura máxima" && AppText.WidgetCharge.applyChargeLimit == "Aplicar limite de carga",
           "accessibility: the three Apply buttons are distinguishable in Portuguese")
    CopyText.setPreference("system")

    let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("NativeApp")
    let calibration = (try? String(contentsOf: directory.appendingPathComponent("WidgetCalibration.swift"), encoding: .utf8)) ?? ""
    expect(calibration.contains(".accessibilityLabel(AppText.WidgetCalibration.progressLabel)"),
           "calibration: the progress row has one explicit accessibility label")
    expect(calibration.contains(".accessibilityValue(AppText.WidgetCalibration.progressValue("),
           "calibration: the progress row speaks the current step and stage")
    expect(calibration.contains("Contrast.readable(Contrast.RGB(model.accentColor), on: card, minimum: Contrast.graphic"),
           "calibration: step capsules use the contrast-checked fill, not the raw accent")
    let presets = (try? String(contentsOf: directory.appendingPathComponent("EnhancementsPresets.swift"), encoding: .utf8)) ?? ""
    expect(presets.contains(".accessibilityHint(presetHelp(preset, gated: gated))") && presets.contains("calibrationStopped: model.calibrationStopped"),
           "presets: VoiceOver gets the same disabled reason as the tooltip and the stopped-calibration state is wired in")
    let menu = (try? String(contentsOf: directory.appendingPathComponent("StatusBarActions.swift"), encoding: .utf8)) ?? ""
    expect(menu.contains("action.isEnabled = topUpBlocker == .none") && menu.contains("action.isEnabled = chargeBlocker == .none") && menu.contains("action.isEnabled = lowPowerReason == nil") && menu.contains("menu.autoenablesItems = false"),
           "menu bar: Top Up, charging and Low Power items are enabled only when the action can run, and auto-enabling cannot override it")
    let features = (try? String(contentsOf: directory.appendingPathComponent("FeatureDirectory.swift"), encoding: .utf8)) ?? ""
    expect(features.contains(".accessibilityLabel(AppText.FeatureDirectory.openFeature(feature.title))"), "accessibility: Feature Finder rows label their Open button with the feature")
    let scheduleRows = (try? String(contentsOf: directory.appendingPathComponent("SettingsViews.swift"), encoding: .utf8)) ?? ""
    let insightsSource = (try? String(contentsOf: directory.appendingPathComponent("Insights.swift"), encoding: .utf8)) ?? ""
    expect(insightsSource.contains(".dsFont(style: .callout)\n                        .accessibilityElement(children: .combine)"),
           "accessibility: a session's time, gain and watts read as one element")
    expect(scheduleRows.contains(".accessibilityLabel(AppText.SettingsViews.editTask(task.name))"), "accessibility: schedule rows label their Edit button with the task")
    let general = (try? String(contentsOf: directory.appendingPathComponent("SettingsGeneral.swift"), encoding: .utf8)) ?? ""
    expect(general.contains(".accessibilityLabel(AppText.ReferenceLayout.useStyle(preset.title))"), "accessibility: popover style rows label their Use button with the style")
    expect(general.contains("AppText.WidgetSpecifications.unavailable") && !general.contains("metric?.title ?? id"), "menu bar: an unknown persisted item falls back to localised Unavailable, never a raw id")
    let chargeSettings = (try? String(contentsOf: directory.appendingPathComponent("SettingsCharge.swift"), encoding: .utf8)) ?? ""
    let chargeWidget = (try? String(contentsOf: directory.appendingPathComponent("WidgetCharge.swift"), encoding: .utf8)) ?? ""
    expect(chargeSettings.contains(".accessibilityLabel(AppText.ReferenceLayout.applySailingRange)") && chargeSettings.contains(".accessibilityLabel(AppText.ReferenceLayout.applyMaximumTemperature)") && chargeWidget.contains(".accessibilityLabel(AppText.WidgetCharge.applyChargeLimit)"),
           "accessibility: every generic Apply button has a specific label")
    let popoverEditing = (try? String(contentsOf: directory.appendingPathComponent("PopoverEditing.swift"), encoding: .utf8)) ?? ""
    expect(popoverEditing.contains(".accessibilityHint(AppText.Popover.addsWidget)"), "popover: every add chip explains that it adds a widget")
    let menuSettings = (try? String(contentsOf: directory.appendingPathComponent("SettingsGeneral.swift"), encoding: .utf8)) ?? ""
    expect(menuSettings.contains("MenuBarLayout.moving(id, in: $0.menuItems, offset: -1)") && menuSettings.contains("MenuBarLayout.moving(id, in: $0.menuItems, offset: 1)"),
           "menu bar: the selected list has keyboard up/down reorder buttons")
    let appSource = (try? String(contentsOf: directory.appendingPathComponent("App.swift"), encoding: .utf8)) ?? ""
    expect(appSource.contains("@ObservedObject private var copyModel = BatteryModel.shared"), "app menu: the scene observes the model so command titles follow a live language switch")
    let primitives = (try? String(contentsOf: directory.appendingPathComponent("LayoutPrimitives.swift"), encoding: .utf8)) ?? ""
    expect(primitives.contains(".accessibilityElement(children: .combine)"), "accessibility: each spec row reads its label and value as one element")
    let featureSource = (try? String(contentsOf: directory.appendingPathComponent("FeatureDirectory.swift"), encoding: .utf8)) ?? ""
    expect(featureSource.contains(".accessibilityHint(status)"), "accessibility: a disabled Feature Finder Open button says why through its status")
    let scheduleEditor = (try? String(contentsOf: directory.appendingPathComponent("SettingsViews.swift"), encoding: .utf8)) ?? ""
    expect(scheduleEditor.contains(".formStyle(.grouped)\n                .dsFont(style: .body)") && scheduleEditor.contains("Text(AppText.SettingsViews.saveTask).dsFont(style: .body)"),
           "accessibility: the schedule editor form and footer scale with large text")
    let styles = (try? String(contentsOf: directory.appendingPathComponent("ControlStyles.swift"), encoding: .utf8)) ?? ""
    expect(styles.contains("configuration.label\n                .dsFont(size: DS.Font.pageSubtitleSize)"), "accessibility: every settings switch label scales with large text")
    let layout = (try? String(contentsOf: directory.appendingPathComponent("ReferenceLayout.swift"), encoding: .utf8)) ?? ""
    expect(layout.contains("settingsPage(tab).dsFont(size: DS.Font.pageSubtitleSize)"), "accessibility: settings pages scale their native control labels")
    let reference = (try? String(contentsOf: directory.appendingPathComponent("ReferenceLayout.swift"), encoding: .utf8)) ?? ""
    expect(reference.contains("dynamicTypeSize.isAccessibilitySize ? 280 : 220") && reference.contains(".dsFont(size: DS.Font.sidebarRowSize"),
           "accessibility: sidebar labels scale and the sidebar widens at accessibility sizes")
    let primitivesHeader = (try? String(contentsOf: directory.appendingPathComponent("LayoutPrimitives.swift"), encoding: .utf8)) ?? ""
    expect(primitivesHeader.contains("AdaptiveRow(")
           && AdaptiveRow.fitsInRow(widths: [300, 200], spacing: 36, available: 536) && !AdaptiveRow.fitsInRow(widths: [300, 200], spacing: 36, available: 535) && primitivesHeader.contains(".dsFont(size: DS.Font.pageTitleSize"),
           "accessibility: a page header reflows below the title and scales the title")
    let search = (try? String(contentsOf: directory.appendingPathComponent("SettingsSearch.swift"), encoding: .utf8)) ?? ""
    expect(search.contains(".dsFont(size: DS.Font.pageSubtitleSize)"), "accessibility: the settings search field scales")
    let primitivesSource = (try? String(contentsOf: directory.appendingPathComponent("LayoutPrimitives.swift"), encoding: .utf8)) ?? ""
    expect(primitivesSource.contains(".dsFont(size: DS.Font.statLabelSize, weight: .medium)") && primitivesSource.contains(".dsFont(size: DS.Font.statValueSize, weight: .bold, design: .rounded)"),
           "accessibility: stat tile label and value scale with large text")
    let heroSource = (try? String(contentsOf: directory.appendingPathComponent("WidgetCharge.swift"), encoding: .utf8)) ?? ""
    let heroLabels = (try? String(contentsOf: directory.appendingPathComponent("WidgetHero.swift"), encoding: .utf8)) ?? ""
    expect(heroSource.contains(".dsFont(size: DS.Font.heroStatusSize, weight: .bold, design: .rounded)") && heroLabels.contains(".dsFont(size: DS.Font.sectionLabelSize, weight: .semibold)"),
           "accessibility: the hero status and section labels scale with large text")
    let insightsLayout = (try? String(contentsOf: directory.appendingPathComponent("Insights.swift"), encoding: .utf8)) ?? ""
    expect(insightsLayout.contains("AdaptiveColumns(")
           && AdaptiveColumns.columns(natural: [100, 100, 100], options: [3, 1], minColumnWidth: 0, spacing: 8, available: 316) == 3
           && AdaptiveColumns.columns(natural: [100, 100, 100], options: [3, 1], minColumnWidth: 0, spacing: 8, available: 315) == 1 && insightsLayout.contains(".dsFont(size: DS.Font.popoverValueSize, weight: .bold, design: .rounded)"),
           "accessibility: health-window tiles stack and their delta scales at large text")
    let tabsSource = (try? String(contentsOf: directory.appendingPathComponent("ReferenceLayout.swift"), encoding: .utf8)) ?? ""
    expect(tabsSource.contains("PageTabs(tabs: section.tabs") && tabsSource.contains(".accessibilityAddTraits(tab.id == selection ? .isSelected : [])") && tabsSource.contains("FlowLayout(spacing: DS.Space.xs, lineSpacing: DS.Space.xs)"),
           "accessibility: settings page tabs are scalable, wrapping pills with a selected trait")
    let exportCard = (try? String(contentsOf: directory.appendingPathComponent("InsightsExportCard.swift"), encoding: .utf8)) ?? ""
    expect(exportCard.contains("ForEach(TelemetryExportRange.allCases)") && exportCard.contains(".accessibilityAddTraits(range == option ? .isSelected : [])") && !exportCard.contains(".pickerStyle(.segmented)"),
           "accessibility: telemetry range is a scalable pill group, not a fixed segmented control")
    let chartSource = (try? String(contentsOf: directory.appendingPathComponent("WidgetsChartsTelemetryChart.swift"), encoding: .utf8)) ?? ""
    expect(chartSource.contains(".dsFont(size: DS.Font.caption2Size)") && chartSource.contains("typeSize.isAccessibilitySize ? 160 : 95"),
           "accessibility: chart axis labels scale and the plot grows with large text")
    let onboarding = (try? String(contentsOf: directory.appendingPathComponent("GuidanceViews.swift"), encoding: .utf8)) ?? ""
    expect(onboarding.range(of: #"}\s*\n\s*\.id\(step\)"#, options: .regularExpression) != nil,
           "onboarding: the ScrollView is recreated per step so each step opens at the top")
    expect(onboarding.contains("ScrollView {") && onboarding.contains("dynamicTypeSize.isAccessibilitySize ? 640 : 470") && onboarding.contains(".fixedSize(horizontal: false, vertical: true)") && onboarding.components(separatedBy: "footerButton(").count >= 6,
           "accessibility: onboarding scrolls, grows at large text, wraps its bullets and uses the scaled footer at every action")
    let onboardingSource = (try? String(contentsOf: directory.appendingPathComponent("GuidanceViews.swift"), encoding: .utf8)) ?? ""
    expect(onboardingSource.contains(".accessibilityAddTraits(selection.wrappedValue == item.0 ? .isSelected : [])") && onboardingSource.contains(".accessibilityValue(AppText.Guidance.setupStep(step: step + 1, count: last + 1))"),
           "onboarding: the chosen option and the current step are exposed to VoiceOver")
    expect(onboardingSource.contains(".keyboardShortcut(.defaultAction)"),
           "onboarding: the primary next action is reachable with the keyboard default-action shortcut")
    let addEditor = (try? String(contentsOf: directory.appendingPathComponent("PopoverEditing.swift"), encoding: .utf8)) ?? ""
    expect(addEditor.contains(".buttonStyle(.plain)") && addEditor.contains(".background(Color.primary.opacity(0.06), in: Capsule())"),
           "accessibility: popover add chips use scaled labels in a plain capsule instead of a native button font")
    let modelStatus = (try? String(contentsOf: directory.appendingPathComponent("ModelStatus.swift"), encoding: .utf8)) ?? ""
    expect(modelStatus.contains("return AppText.ActionCopy.careStatus(care.status)"), "helper status: the raw care status is mapped through copy")
    let calibrationSource = (try? String(contentsOf: directory.appendingPathComponent("WidgetCalibration.swift"), encoding: .utf8)) ?? ""
    expect(calibrationSource.contains("CalibrationAvailability.unavailableReason(ready: model.ready"), "calibration: the helper vs hardware reason is wired into the card")
    let barActions = (try? String(contentsOf: directory.appendingPathComponent("StatusBarActions.swift"), encoding: .utf8)) ?? ""
    let widgetActions = ((try? String(contentsOf: directory.appendingPathComponent("WidgetCharge.swift"), encoding: .utf8)) ?? "")
        + ((try? String(contentsOf: directory.appendingPathComponent("WidgetChargeActions.swift"), encoding: .utf8)) ?? "")
    expect(barActions.contains("ChargeActionAvailability.resumeBlocker(") && widgetActions.contains("ChargeActionAvailability.resumeBlocker("),
           "charge actions: resume uses the resume blocker, not the stop rule")
    let renderer = rendererSource()
    let modes = (try? NSRegularExpression(pattern: #"if only == \["([a-z0-9]+)"\]"#))?.matches(in: renderer, range: NSRange(renderer.startIndex..., in: renderer)).compactMap {
        Range($0.range(at: 1), in: renderer).map { String(renderer[$0]) }
    } ?? []
    expect(!modes.isEmpty && Set(modes).count == modes.count, "renderer: every named mode is unique (a duplicate shadows the later block) — \(modes)")
    let pagesA11yAnchor = renderer.range(of: "func renderPagesA11y")
    let pagesA11yTail = pagesA11yAnchor.map { String(renderer[$0.upperBound...]) } ?? ""
    let pagesA11y = pagesA11yTail.range(of: #"for page in \[([^\]]+)\]"#, options: .regularExpression).map { String(pagesA11yTail[$0]) } ?? ""
    let pageLiteralRegex = try? NSRegularExpression(pattern: #"\"([a-z]+)\""#)
    let renderedPages = Set(pageLiteralRegex?.matches(in: pagesA11y, range: NSRange(pagesA11y.startIndex..., in: pagesA11y)).compactMap {
        Range($0.range(at: 1), in: pagesA11y).map { String(pagesA11y[$0]) }
    } ?? [])
    let settingsTabs = Set(NavSection.all.flatMap(\.tabs).map(\.id)).subtracting(["dashboard", "insights"])
    expect(settingsTabs.isSubset(of: renderedPages), "renderer: the accessibility sweep covers every settings tab — missing \(settingsTabs.subtracting(renderedPages))")
    let ring = (try? String(contentsOf: directory.appendingPathComponent("EnhancementsChargeRing.swift"), encoding: .utf8)) ?? ""
    expect(ring.contains("Contrast.readable(Contrast.RGB(rawColor), on: card, minimum: Contrast.graphic"),
           "charge ring: the arc uses the contrast-checked colour, not the raw accent")
    let gauge = (try? String(contentsOf: directory.appendingPathComponent("EnhancementsHealth.swift"), encoding: .utf8)) ?? ""
    expect(gauge.contains("Contrast.readable(Contrast.RGB(grade.color), on: ringCard, minimum: Contrast.graphic"),
           "health gauge: the arc uses the contrast-checked grade colour")
    expect(gauge.contains("dash: [2, 6]"),
           "health gauge: the no-reading placeholder is a dashed ring, not a solid donut")
    // Adaptive dashboard stats: the fixed five-column row truncated Portuguese at the minimum
    // window width. Adaptive minimums still permit five columns on wide windows, while narrow and
    // accessibility-width rows wrap instead of ellipsizing meaningful detail copy.
    expect(DashboardStats.minimumTileWidth(for: .large) == 150 && DashboardStats.minimumTileWidth(for: .xxxLarge) == 150,
           "dashboard stats: normal text sizes use the adaptive 150 pt tile minimum")
    expect(DashboardStats.minimumTileWidth(for: .accessibility1) == 220 && DashboardStats.minimumTileWidth(for: .accessibility5) == 220,
           "dashboard stats: accessibility sizes use the adaptive 220 pt tile minimum")
    // Calibration error state: the daemon's canPause/canCancel flags win, and an error hides Pause.
    let failed = CalibrationControlState.resolve(active: true, failed: true, canPause: false, canStop: true)
    expect(!failed.showsPause && failed.showsStop && failed.showsStoppedDetail, "calibration: the error phase has no Pause, keeps Stop and explains itself")
    let failedLegacy = CalibrationControlState.resolve(active: true, failed: true, canPause: nil, canStop: nil)
    expect(!failedLegacy.showsPause && failedLegacy.showsStop && failedLegacy.showsStoppedDetail, "calibration: older helpers still hide Pause on error")
    let running = CalibrationControlState.resolve(active: true, failed: false, canPause: true, canStop: true)
    expect(running.showsPause && running.showsStop && !running.showsStoppedDetail, "calibration: a running phase keeps Pause and Stop")
    let restoring = CalibrationControlState.resolve(active: true, failed: false, canPause: false, canStop: true)
    expect(!restoring.showsPause && restoring.showsStop && !restoring.showsStoppedDetail, "calibration: Restore cannot pause, as the daemon reports")
}

func chartAccessibilitySummaryChecks() {
    let t0 = Date(timeIntervalSinceReferenceDate: 786_000_000)
    let empty = TelemetryChart.accessibilitySummary(segments: [], title: "Battery Level")
    expect(empty == "Battery Level: no measured samples.", "chart accessibility summary names an empty chart")
    let enUS = Locale(identifier: "en_US")
    let one = TelemetryChart.accessibilitySummary(segments: [[ChartSample(time: t0, value: 75), ChartSample(time: t0.addingTimeInterval(60), value: 80)]], title: "Battery Level", valueText: { DisplayFormat.decimal($0, digits: 1, locale: enUS) })
    expect(one.contains("2 measured samples"), "chart accessibility summary counts samples")
    expect(one.contains("75.0 to 80.0"), "chart accessibility summary gives the measured value range")
    expect(one.contains("one continuous run"), "chart accessibility summary describes continuous data")
    expect(one.contains("Trend: rising from 75.0 to 80.0"), "chart accessibility summary describes the overall rising trend — \(one)")
    let steadySamples = [ChartSample(time: t0, value: 75), ChartSample(time: t0.addingTimeInterval(60), value: 80), ChartSample(time: t0.addingTimeInterval(120), value: 75.2)]
    let steady = TelemetryChart.accessibilitySummary(segments: [steadySamples], title: "Battery Level", valueText: { DisplayFormat.decimal($0, digits: 1, locale: enUS) })
    expect(steady.contains("Trend: roughly steady around"), "chart accessibility summary does not turn endpoint noise into a direction — \(steady)")
    let falling = TelemetryChart.accessibilitySummary(segments: [[ChartSample(time: t0, value: 80), ChartSample(time: t0.addingTimeInterval(60), value: 75)]], title: "Battery Level", valueText: { DisplayFormat.decimal($0, digits: 1, locale: enUS) })
    expect(falling.contains("Trend: falling from 80.0 to 75.0"), "chart accessibility summary describes the overall falling trend — \(falling)")
    let german = TelemetryChart.accessibilitySummary(segments: [[ChartSample(time: t0, value: 75.5)]], title: "Battery Temperature", valueText: { DisplayFormat.temperature($0, fahrenheit: false, locale: Locale(identifier: "de_DE")) })
    expect(german.contains("75,5\u{00A0}°C"), "chart accessibility summary carries localized units")
    let split = TelemetryChart.accessibilitySummary(segments: [[ChartSample(time: t0, value: 75)], [ChartSample(time: t0.addingTimeInterval(600), value: 80)]], title: "Battery Level")
    expect(split.contains("2 separated runs"), "chart accessibility summary exposes a visible gap")
}
