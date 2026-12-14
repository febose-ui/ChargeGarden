import Foundation
// Central copy for view surfaces. These values deliberately preserve the exact wording that
// used to live at each call site; dynamic sentences are typed functions beside these constants.
// Keeping copy in AppText makes terminology consistent and gives future translation extraction
// one complete inventory instead of hundreds of anonymous literals.

extension AppText.Popover {
    static var choose: String { CopyText.tr("Choose…") }
    static var startFromAStyle: String { CopyText.tr("Start from a style") }
    static var allAdded: String { CopyText.tr("All added") }
    static var addsWidget: String { CopyText.tr("Adds this widget to the popover.") }
    static var rowsShown: String { CopyText.tr("Rows shown") }
    static var readInProgress: String { CopyText.tr("Read in progress") }
    static var latestRefreshFailed: String { CopyText.tr("Latest refresh failed") }
    static var status: String { CopyText.tr("Status") }
}
