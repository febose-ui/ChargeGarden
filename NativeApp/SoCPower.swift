import Foundation

/// Rate-limit policy for the IOReport sampler.
enum SoCPowerSampling {
    /// IOReport entries cost real work even when the delta is too small to use. The Power Flow
    /// card is a trend display, not a control loop, so it samples at most every four seconds even
    /// when the user picked the fastest battery-read interval; slower preferences keep their rate.
    static func due(lastUptime: TimeInterval?, now: TimeInterval, requestedInterval: TimeInterval) -> Bool {
        guard let lastUptime else { return true }
        return now - lastUptime >= max(4, requestedInterval)
    }
}

/// Average power drawn by parts of the Apple silicon chip between two samples.
struct SoCPower: Equatable {
    var cpu = 0.0
    var gpu = 0.0
    var neuralEngine = 0.0
    var memory = 0.0
    var display = 0.0
    var media = 0.0
    var other = 0.0
    var total: Double { cpu + gpu + neuralEngine + memory + display + media + other }
    /// Display-pipeline channels; on these Macs this is the display engine, not panel backlight.
    var rows: [(String, Double)] {
        [("CPU", cpu), ("GPU", gpu), ("Neural Engine", neuralEngine), ("Memory", memory), ("Display engine", display), ("Media engines", media), ("Other chip", other)]
    }
}

/// Reads the per-block "Energy Model" counters macOS exposes through IOReport (no administrator
/// rights needed). IOReport is a private, version-dependent framework: every symbol is resolved at
/// run time and the sampler reports itself unavailable instead of failing.
final class SoCPowerSampler: @unchecked Sendable {
    private typealias CopyChannels = @convention(c) (CFString?, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFDictionary>?
    private typealias CreateSubscription = @convention(c) (UnsafeMutableRawPointer?, CFMutableDictionary, UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>, UInt64, CFTypeRef?) -> OpaquePointer?
    private typealias CreateSamples = @convention(c) (OpaquePointer, CFMutableDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias CreateDelta = @convention(c) (CFDictionary, CFDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias StringGetter = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
    private typealias IntegerGetter = @convention(c) (CFDictionary, Int32) -> Int64

    private struct API {
        let createSamples: CreateSamples, createDelta: CreateDelta
        let channelName: StringGetter, unitLabel: StringGetter, integerValue: IntegerGetter
        let subscription: OpaquePointer, channels: CFMutableDictionary
    }
    private var api: API?
    private var attempted = false
    private var previous: (sample: CFDictionary, time: Date)?
    private let lock = NSLock()

    private func load() -> API? {
        if attempted { return api }
        attempted = true
        guard let handle = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW) else { return nil }
        func symbol<T>(_ name: String) -> T? { dlsym(handle, name).map { unsafeBitCast($0, to: T.self) } }
        guard let copy: CopyChannels = symbol("IOReportCopyChannelsInGroup"),
              let subscribe: CreateSubscription = symbol("IOReportCreateSubscription"),
              let createSamples: CreateSamples = symbol("IOReportCreateSamples"),
              let createDelta: CreateDelta = symbol("IOReportCreateSamplesDelta"),
              let channelName: StringGetter = symbol("IOReportChannelGetChannelName"),
              let unitLabel: StringGetter = symbol("IOReportChannelGetUnitLabel"),
              let integerValue: IntegerGetter = symbol("IOReportSimpleGetIntegerValue"),
              let group = copy("Energy Model" as CFString, nil, 0, 0, 0)?.takeRetainedValue(),
              let mutable = CFDictionaryCreateMutableCopy(nil, 0, group) else { return nil }
        var subscribed: Unmanaged<CFMutableDictionary>?
        guard let subscription = subscribe(nil, mutable, &subscribed, 0, nil), let channels = subscribed?.takeRetainedValue() else { return nil }
        api = API(createSamples: createSamples, createDelta: createDelta, channelName: channelName, unitLabel: unitLabel, integerValue: integerValue, subscription: subscription, channels: channels)
        return api
    }

    /// Loads IOReport if needed (~95 ms the first time); call off the main thread.
    var available: Bool { lock.lock(); defer { lock.unlock() }; return load() != nil }
    /// True only once loading has been tried and failed; never loads, so views can call it.
    var knownUnavailable: Bool { lock.lock(); defer { lock.unlock() }; return attempted && api == nil }

    /// Takes a sample and returns average power since the previous one, or nil on the first call,
    /// after a long gap, or when IOReport is unavailable.
    func sample(now: Date = Date()) -> SoCPower? {
        lock.lock(); defer { lock.unlock() }
        guard let api = load(), let current = api.createSamples(api.subscription, api.channels, nil)?.takeRetainedValue() else { return nil }
        let last = previous
        previous = (current, now)
        guard let last else { return nil }
        let seconds = now.timeIntervalSince(last.time)
        guard seconds >= 0.5, seconds <= 120,
              let delta = api.createDelta(last.sample, current, nil)?.takeRetainedValue(),
              let items = (delta as NSDictionary)["IOReportChannels"] as? [NSDictionary] else { return nil }
        var power = SoCPower()
        for item in items {
            let channel = item as CFDictionary
            guard let name = api.channelName(channel)?.takeUnretainedValue() as String? else { continue }
            let unit = (api.unitLabel(channel)?.takeUnretainedValue() as String?) ?? "mJ"
            let scale: Double
            switch unit { case "nJ": scale = 1e-9; case "uJ", "µJ": scale = 1e-6; case "mJ": scale = 1e-3; case "J": scale = 1; default: continue }
            let watts = max(0, Double(api.integerValue(channel, 0)) * scale / seconds)
            Self.add(name: name, watts: watts, to: &power)
        }
        return power
    }

    /// Uses only the top-level block channels so hierarchical sub-channels (per-core, SRAM, DTL,
    /// duplicate "GPU Energy") are not counted twice.
    static func add(name: String, watts: Double, to power: inout SoCPower) {
        switch name {
        case "CPU Energy": power.cpu += watts
        case "GPU": power.gpu += watts
        case "ANE": power.neuralEngine += watts
        case "DRAM": power.memory += watts
        case "DISP", "DISPEXT": power.display += watts
        case "AVE", "VDEC", "VENC", "ISP", "PRORES", "JPG": power.media += watts
        case "AMCC", "DCS", "MSR", "SOC_AON", "SOC_REST": power.other += watts
        default: break
        }
    }
}
