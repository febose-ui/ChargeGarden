#if SELF_TEST
import Foundation
import AppKit
import SwiftUI

/// Shared counter for the split parity sections. The check call keeps the original autoclosure
/// behaviour while allowing large independent sections to live outside the runner file.
@MainActor final class ParityCheckContext {
    private(set) var count = 0
    func check(_ predicate: @autoclosure () -> Bool, _ message: String) {
        precondition(predicate(), "Parity check failed: " + message)
        count += 1
    }
}
#endif
