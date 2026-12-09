import Foundation
import AppKit
import IOKit
import SwiftUI

@MainActor final class AwakeController {
    private var systemID: IOPMAssertionID = 0
    private var displayID: IOPMAssertionID = 0
    func update(system: Bool, display: Bool) {
        updateAssertion(&systemID, enabled: system, type: kIOPMAssertionTypePreventUserIdleSystemSleep)
        updateAssertion(&displayID, enabled: display, type: kIOPMAssertionTypePreventUserIdleDisplaySleep)
    }
    private func updateAssertion(_ id: inout IOPMAssertionID, enabled: Bool, type: String) {
        if enabled && id == 0 { IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "ChargeGarden Sleep Control" as CFString, &id) }
        if !enabled && id != 0 { IOPMAssertionRelease(id); id = 0 }
    }
}

/// Delivers IOKit power-source change notifications (percentage, plug, charging state) on the main
/// run loop, so the app does not need to poll for them.
final class PowerSourceMonitor {
    private var source: CFRunLoopSource?
    private let handler: () -> Void
    init(handler: @escaping () -> Void) {
        self.handler = handler
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let created = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            Unmanaged<PowerSourceMonitor>.fromOpaque(context).takeUnretainedValue().handler()
        }, context)?.takeRetainedValue() else { return }
        source = created
        CFRunLoopAddSource(CFRunLoopGetMain(), created, .defaultMode)
    }
    deinit { if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode) } }
}

/// Whether any process's executable path contains `fragment`, read from the kernel process table
/// without involving LaunchServices.
func processRunning(executableContaining fragment: String) -> Bool {
    let estimate = proc_listallpids(nil, 0)
    guard estimate > 0 else { return false }
    var pids = [pid_t](repeating: 0, count: Int(estimate) + 64)
    let filled = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
    guard filled > 0 else { return false }
    var buffer = [CChar](repeating: 0, count: 4096)
    // Match directly against the C path buffer to avoid ~500 Swift String heap allocations per scan.
    return fragment.withCString { needle in
        for pid in pids.prefix(Int(filled)) where pid > 0 {
            if proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0, strstr(&buffer, needle) != nil {
                return true
            }
        }
        return false
    }
}
