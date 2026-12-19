import Foundation

/// Turns a raw incoming URL into a decision the AppDelegate can act on. Kept free of AppKit
/// and model state so the gating rules can be unit-tested in `Checks.swift`.
enum URLActionGate {
    enum Decision: Equatable {
        case popover(state: String?)                     // UI-only, handled by AppDelegate, never gated
        case confirm(AutomationRequest)                  // show the in-app alert first
        case invalid(String)                             // reject; carry a message to show the user
    }

    static func popoverTarget(_ state: String?, shown: Bool) -> Bool {
        switch state {
        case "open": return true
        case "closed": return false
        case nil: return !shown
        default: return shown
        }
    }

    static func decide(_ url: URL) -> Decision {
        if url.scheme == "chargegarden", url.host == "popover" {
            let state = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value
            return .popover(state: state)
        }
        do {
            return .confirm(try AutomationRequest(url: url))
        } catch {
            return .invalid(error.localizedDescription)
        }
    }
}
