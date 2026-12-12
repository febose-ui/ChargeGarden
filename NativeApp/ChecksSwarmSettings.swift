// SW07 hostile-input and settings regressions. The harness compiles this file with SELF_TEST;
// production builds see no check code.
#if SELF_TEST
import Foundation

@MainActor func swarmURLActionHostileInputChecks() {
    func rejected(_ raw: String) -> Bool {
        guard let url = URL(string: raw) else { return true }
        guard (try? AutomationRequest(url: url)) == nil else { return false }
        if case .invalid = URLActionGate.decide(url) { return true }
        return false
    }

    // Query-item order is not semantic, and generated URLs for every action remain accepted.
    for action in CareAction.allCases {
        let target = action.needsTarget ? 20 : 80
        let request = AutomationRequest(action: action, target: target)
        expect((try? AutomationRequest(url: request.url)) == request, "URL hostile-input contract: generated \(action.rawValue) URL stays valid")
        if case .confirm = URLActionGate.decide(request.url) { expect(true, "URL hostile-input contract: \(action.rawValue) remains confirmation-gated") }
        else { expect(false, "URL hostile-input contract: \(action.rawValue) remains confirmation-gated") }
    }
    if let reordered = URL(string: "chargegarden://action?target=100&name=setLimit"),
       let decoded = try? AutomationRequest(url: reordered) {
        expect(decoded == AutomationRequest(action: .setLimit, target: 100), "URL hostile-input contract: query order is not semantic")
    } else { expect(false, "URL hostile-input contract: query order is not semantic") }

    let hostile = [
        "chargegarden://action/name?name=topUp",
        "chargegarden://action/?name=topUp",
        "chargegarden://user@action?name=topUp",
        "chargegarden://user:pass@action?name=topUp",
        "chargegarden://action:443?name=topUp",
        "chargegarden://action?name=topUp#fragment",
        "chargegarden://action?name=topUp&target=80",
        "chargegarden://action?name=pause&target=20",
        "chargegarden://action?name=setLimit",
        "chargegarden://action?name=setLimit&target=",
        "chargegarden://action?name=setLimit&target=abc",
        "chargegarden://action?name=setLimit&target=19",
        "chargegarden://action?name=setLimit&target=101",
        "chargegarden://action?name=setLimit&target=-80",
        "chargegarden://action?name=setLimit&target=80.0",
        "chargegarden://action?name=setLimit&target=80&target=81",
        "chargegarden://action?name=topUp&name=pause",
        "chargegarden://action?name=topUp&admin=1",
        "chargegarden://action?name=topUp&confirm=yes",
        "chargegarden://action?name=%74opUp",
        "chargegarden://action?name=topUp%00",
        "chargegarden://action?name=setLimit&target=%38%30&admin=1",
        "chargegarden://action?name=setLimit&target=80;admin=1",
        "https://action?name=setLimit&target=80",
        "chargegarden://evil?name=setLimit&target=80"
    ]
    for raw in hostile {
        expect(rejected(raw), "URL hostile-input contract: rejects \(raw)")
    }

    // Hostile popover links must not become actions merely because they carry action-like query keys.
    if let popover = URL(string: "chargegarden://popover?state=open&name=setLimit&target=20") {
        if case .popover(let state) = URLActionGate.decide(popover) {
            expect(state == "open", "URL hostile-input contract: popover host ignores action-shaped extra keys")
        } else { expect(false, "URL hostile-input contract: popover host ignores action-shaped extra keys") }
    }
}
#endif
