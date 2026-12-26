import Foundation
import SwiftUI
import AppKit

// Headless verification harness: links the app sources but never creates an
// NSApplication, window, status item or view host, and only writes to temp files.
// Run through scripts/check-headless.sh.
@main struct Harness {
    @MainActor static func main() async {
        if ProcessInfo.processInfo.environment["CHART_DESCRIPTOR_DUMP"] == "1" {
            swarmChartAccessibilityDescriptorDump()
            exit(0)
        }
        if let inventoryPath = ProcessInfo.processInfo.environment["COPY_INVENTORY_OUT"], !inventoryPath.isEmpty {
            do {
                try writeCopyInventoryReport(to: inventoryPath)
                exit(0)
            } catch {
                print("copy inventory write failed: \(error)")
                exit(1)
            }
        }
        if ProcessInfo.processInfo.environment["HARNESS_CHECK_FILTER"] == "l10n" {
            userFacingStringSourceAudit()
            rawCopySourceAudit()
            rawCopyBehaviourChecks()
            appIntentsLocalisationChecks()
            localisationContractChecks()
            dynamicCopyLocalisationChecks()
            settingsSearchChecks()
            swarmL10nQualityChecks()
            if failures == 0 { print("All harness checks passed (\(checks) checks).") } else { print("\(failures) of \(checks) harness check(s) failed."); exit(1) }
            exit(0)
        }
        await readoutCrossSurfaceRegression()
        chartInspectionHistoryRegression()
        dailyHistoryLostWriteRegression()
        samplerFuzz()
        chartInspectionFuzz()
        invariantFuzz()
        dailyRecordFuzz()
        scheduleDateFuzz()
        automationURLRoundTrip()
        scheduleListModel()
        widgetOrderProperties()
        readoutStateMachine()
        parserRobustness()
        metricFormattingProperties()
        userFacingStringSourceAudit()
        rawCopySourceAudit()
        rawCopyBehaviourChecks()
        daemonTypedErrorChecks()
        appIntentsLocalisationChecks()
        scaledSettingsControlChecks()
        flowLayoutProperties()
        spokenDurationChecks()
        copyLanguageEnvironmentChecks()
        accentTintAndFontChecks()
        translationEdgeWhitespaceChecks()
        copyCacheSwitchChecks()
        do { try settingsMigration() } catch { expect(false, "settings migration threw: \(error)") }
        insightsRegression()
        exportFailureChecks()
        masonryProperties()
        splitBarProperties()
        collectingProgressProperties()
        accessibleText()
        popoverLayoutProperties()
        designTokenSourceAudit()
        contentStateSelection()
        chartAccessibilitySummaryChecks()
        chartScaleChecks()
        quietSurfaceRegression()
        uiDeslopRegression()
        contrastProperties()
        enhancementContrastChecks()
        enhancementAccessibilityChecks()
        accessibilityPass4Checks()
        levelGapRegression()
        chartPeakSamplingRegression()
        chartSeriesCacheRegression()
        telemetryGraphEqualityRegression()
        telemetryEstimateEqualityRegression()
        telemetryPublicationCoalescingRegression()
        hardwareWidgetEqualityRegression()
        controlWidgetEqualityRegression()
        activeModesEqualityRegression()
        popoverControlScalingRegression()
        popoverKeyboardEditingRegression()
        popoverWarmReuseRegression()
        reorderVoiceOverRegression()
        powerFlowVoiceOverRegression()
        fullPageAuditMatrixRegression()
        await idleCostRegression()
        await publicationCostRegression()
        chartRunRegression()
        resolvedColourRegression()
        menuBarRedrawKeyChecks()
        visibilityInvalidationRegression()
        helperMissingRegression()
        await hardwareStateRegression()
        await helperOptionalFailureRegression()
        featureFinderAndDiagnosticsPrivacyChecks()
        deadPreferenceKeyAudit()
        deadCopyKeyAudit()
        localisationContractChecks()
        dynamicCopyLocalisationChecks()
        settingsSearchChecks()
        await swarmModelTimeChecks()
    await swarmModelExtremeChecks()
    await swarmModelPersistenceChecks()
        swarmUIAccessibilityChecks()
        swarmL10nQualityChecks()
        swarmURLActionHostileInputChecks()
        do { try swarmSettingsForwardCompatibilityChecks() } catch { expect(false, "settings forward compatibility threw: \(error)") }
        do { try swarmStateFormatCompatibilityChecks() } catch { expect(false, "state format compatibility threw: \(error)") }
        do { try swarmStateHistoricalMigrationChecks() } catch { expect(false, "state historical migration threw: \(error)") }
        swarmChartHonestyPropertyChecks()
        swarmNumberHonestyPropertyChecks()
        swarmChartAccessibilityDescriptorChecks()
        swarmChartKeyboardInspectionChecks()
        await swarmAppIntentBehaviourChecks()
        swarmSettingsDestructiveConfirmationChecks()
        swarmSettingsSearchCoverageChecks()
        swarmPopoverAX5ScannerChecks()
        if failures == 0 { print("All harness checks passed (\(checks) checks).") } else { print("\(failures) of \(checks) harness check(s) failed."); exit(1) }
    }
}
