import Foundation
import SwiftUI
import AppKit

// Headless verification harness: links the app sources but never creates an
// NSApplication, window, status item or view host, and only writes to temp files.
// Run through scripts/check-headless.sh.
@main struct Harness {
    @MainActor static func main() async {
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
        contrastProperties()
        enhancementContrastChecks()
        enhancementAccessibilityChecks()
        accessibilityPass4Checks()
        levelGapRegression()
        chartPeakSamplingRegression()
        chartSeriesCacheRegression()
        telemetryGraphEqualityRegression()
        telemetryPublicationCoalescingRegression()
        await idleCostRegression()
        menuBarRedrawKeyChecks()
        visibilityInvalidationRegression()
        helperMissingRegression()
        featureFinderAndDiagnosticsPrivacyChecks()
        deadPreferenceKeyAudit()
        deadCopyKeyAudit()
        localisationContractChecks()
        dynamicCopyLocalisationChecks()
        settingsSearchChecks()
        if failures == 0 { print("All harness checks passed (\(checks) checks).") } else { print("\(failures) of \(checks) harness check(s) failed."); exit(1) }
    }
}
