import Foundation
import AppKit
import CoreAudio
import IOKit
import SwiftUI

/// The "advanced" Sleep Behavior options that apply while ChargeGarden keeps the Mac awake
/// (Disable Sleep until Charge Limit, Sleep Control, Discharge with the lid closed, Calibration):
/// keep the display on ("Never"), mute while the display is off, lock when the lid closes.
/// Lid and display changes arrive as notifications, so nothing is polled for them.
@MainActor final class SleepExtras {
    private var muteSnapshot: (AudioObjectID, UInt32)?
    private var previousLidClosed = SleepExtras.lidClosed()
    private var clamshell: ClamshellMonitor?
    private var screenObservers: [NSObjectProtocol] = []
    /// Registers the lid and display observers only while one of the options is on.
    func configure(model: BatteryModel) {
        let p = model.state.preferences
        let wanted = p.muteDuringDisplaySleep || p.lockWhenLidClosed
        if wanted && clamshell == nil {
            clamshell = ClamshellMonitor { [weak model, weak self] in Task { @MainActor in if let model { self?.synchronize(model: model) } } }
            let workspace = NSWorkspace.shared.notificationCenter
            for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification] {
                screenObservers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak model, weak self] _ in Task { @MainActor in if let model { self?.synchronize(model: model) } } })
            }
        } else if !wanted && clamshell != nil {
            clamshell = nil
            screenObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver); screenObservers = []
        }
    }
    func synchronize(model: BatteryModel) {
        let p = model.state.preferences
        guard p.muteDuringDisplaySleep || p.lockWhenLidClosed || muteSnapshot != nil else { return }
        let prevented = model.sleepPreventedByChargeGarden
        let displayAsleep = CGDisplayIsAsleep(CGMainDisplayID()) != 0 || Self.lidClosed() && !Self.externalDisplayConnected()
        if p.muteDuringDisplaySleep && prevented && displayAsleep { muteIfNeeded() } else { restoreMute() }
        let closed = Self.lidClosed()
        if SleepPolicy.shouldLock(lidJustClosed: closed && !previousLidClosed, enabled: p.lockWhenLidClosed, sleepPrevented: prevented, pluggedIn: model.battery.physicalAdapter, externalDisplay: Self.externalDisplayConnected()) {
            if let library = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_LAZY) {
                defer { dlclose(library) }
                if let pointer = dlsym(library, "SACLockScreenImmediate") {
                    typealias LockScreen = @convention(c) () -> Int32
                    _ = unsafeBitCast(pointer, to: LockScreen.self)()
                    model.log("Lock Screen", "Locked because the lid closed while ChargeGarden kept the Mac awake.", success: true)
                } else { model.message = AppText.ActionCopy.screenLockUnavailableVersion }
            } else { model.message = AppText.ActionCopy.screenLockFrameworkUnavailable }
        }
        previousLidClosed = closed
    }
    static func lidClosed() -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain")); guard service != 0 else { return false }; defer { IOObjectRelease(service) }
        return (IORegistryEntryCreateCFProperty(service, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool) ?? false
    }
    /// Any online display that isn't the built-in panel (clamshell mode needs one).
    static func externalDisplayConnected() -> Bool {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return false }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { return false }
        return displays.prefix(Int(count)).contains { CGDisplayIsBuiltin($0) == 0 }
    }
    private func muteIfNeeded() {
        guard muteSnapshot == nil else { return }
        var device = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return }
        address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        var previous = UInt32(0); size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &previous) == noErr else { return }
        var muted = UInt32(1)
        if AudioObjectSetPropertyData(device, &address, 0, nil, size, &muted) == noErr { muteSnapshot = (device, previous) }
    }
    func restoreMute() {
        guard let (device, previous) = muteSnapshot else { return }
        var value = previous
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        if AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr { muteSnapshot = nil }
    }
}

enum SleepPolicy {
    /// Spec: lock when the lid closes while plugged in, sleep is disabled by ChargeGarden and no
    /// external display is connected.
    static func shouldLock(lidJustClosed: Bool, enabled: Bool, sleepPrevented: Bool, pluggedIn: Bool, externalDisplay: Bool) -> Bool {
        lidJustClosed && enabled && sleepPrevented && pluggedIn && !externalDisplay
    }
    /// "Allow Display Sleep and Screen Saver": Follow macOS lets the display sleep; Never holds it on
    /// while ChargeGarden keeps the system awake.
    static func holdDisplay(neverSleepDisplay: Bool, sleepPrevented: Bool) -> Bool { neverSleepDisplay && sleepPrevented }
}

/// Fires on lid open/close (IOPMrootDomain clamshell interest message) without polling.
final class ClamshellMonitor {
    private var port: IONotificationPortRef?
    private var notifier: io_object_t = 0
    private let handler: () -> Void
    init(handler: @escaping () -> Void) {
        self.handler = handler
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        defer { IOObjectRelease(root) }
        self.port = port
        IONotificationPortSetDispatchQueue(port, .main)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOServiceAddInterestNotification(port, root, kIOGeneralInterest, { context, _, messageType, _ in
            // kIOPMMessageClamshellStateChange
            guard messageType == 0xE003_4100, let context else { return }
            Unmanaged<ClamshellMonitor>.fromOpaque(context).takeUnretainedValue().handler()
        }, context, &notifier)
    }
    deinit {
        if notifier != 0 { IOObjectRelease(notifier) }
        if let port { IONotificationPortDestroy(port) }
    }
}
