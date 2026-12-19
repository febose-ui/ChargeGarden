#if SELF_TEST
import Foundation
import AppKit
import SwiftUI

/// Shared counter for the split parity sections. The check call keeps the original autoclosure
/// behaviour while allowing large independent sections to live outside the runner file.
@MainActor final class ParityCheckContext {
    private(set) var count = 0
    private(set) var failures = 0
    func check(_ predicate: @autoclosure () -> Bool, _ message: String) {
        if !predicate() {
            failures += 1
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
        }
        count += 1
    }
}
#endif
