import Foundation

/// Charging actions the user has explicitly agreed to let `chargegarden://action` URLs run
/// without another confirmation. Stored by `CareAction.rawValue` so it survives restarts and
/// the defaults-merging performed by `StateStore.load()`. macOS does not hand the opening
/// app's identity to `application(_:open:)`, so the grant is deliberately scoped to the
/// action rather than a guessed "source"; the user opts in per action with "Don't ask again".
struct URLActionAllowlist: Codable, Equatable {
    var alwaysAllowedActions: Set<String> = []

    func allows(_ action: CareAction) -> Bool { alwaysAllowedActions.contains(action.rawValue) }
    mutating func allow(_ action: CareAction) { alwaysAllowedActions.insert(action.rawValue) }
    mutating func revoke(_ action: CareAction) { alwaysAllowedActions.remove(action.rawValue) }
}

/// Pure policy for `chargegarden://action?name=…` URLs.
///
/// Any web page can open a custom-scheme URL, so every action that mutates charging, sleep /
/// power mode or the MagSafe LED is treated as state-changing and must be confirmed in-app
/// (or explicitly allowlisted) before `BatteryModel.run` is called. Read-only queries and
/// Shortcuts / App Intents never enter this policy — they call the model directly and stay
/// prompt-free.
enum URLActionPolicy {
    /// Every action in the current `CareAction` set changes hardware or app state. The switch
    /// is exhaustive on purpose: a future read-only action must be added here explicitly and
    /// will then bypass confirmation.
    static func isStateChanging(_ action: CareAction) -> Bool {
        switch action {
        case .setLimit, .topUp, .pause, .resume, .discharge, .calibration,
             .lowPowerOn, .lowPowerOff, .highPowerOn, .highPowerOff, .stopCharging,
             .ledGreen, .ledOrange, .ledBlink, .ledOff, .ledAutomatic:
            return true
        }
    }

    /// True when the URL action must not auto-run: it changes state and the user has not
    /// allowlisted it. Non-state-changing actions are never gated.
    static func needsConfirmation(for action: CareAction, allowlist: URLActionAllowlist) -> Bool {
        guard isStateChanging(action) else { return false }
        return !allowlist.allows(action)
    }
}

/// Turns a raw incoming URL into a decision the AppDelegate can act on. Kept free of AppKit
/// and model state so the gating rules can be unit-tested in `Checks.swift`.
enum URLActionGate {
    enum Decision: Equatable {
        case popover(state: String?)                     // UI-only, handled by AppDelegate, never gated
        case run(AutomationRequest)                      // safe to run immediately
        case confirm(AutomationRequest)                  // show the in-app alert first
        case invalid(String)                             // reject; carry a message to show the user
    }

    static func decide(_ url: URL, allowlist: URLActionAllowlist) -> Decision {
        if url.scheme == "chargegarden", url.host == "popover" {
            let state = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value
            return .popover(state: state)
        }
        do {
            let request = try AutomationRequest(url: url)
            return URLActionPolicy.needsConfirmation(for: request.action, allowlist: allowlist)
                ? .confirm(request)
                : .run(request)
        } catch {
            return .invalid(error.localizedDescription)
        }
    }
}
