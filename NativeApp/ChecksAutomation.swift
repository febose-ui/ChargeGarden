#if SELF_TEST
import Foundation
import AppKit
import SwiftUI

extension NativeCheckContext {
    func runAutomationAndSchedulingChecks() async throws {
        count = 0
        live = BatterySnapshot.read()
        check(live.available && (0...100).contains(live.percent), "Live battery percentage")
        check(live.temperature.map { (0...60).contains($0) } ?? false, "Live temperature must be physically plausible")
        check(abs((BatterySnapshot.temperatureCelsius(raw: 3002) ?? 0) - 27.05) < 0.01, "SmartBattery decikelvin conversion")
        check(BatterySnapshot.temperatureCelsius(raw: 0) == nil, "Missing temperature must not appear as 0 °C")
        fixture = BatterySnapshot.parse(["CurrentCapacity": 72, "AppleRawCurrentCapacity": 3500, "AppleRawMaxCapacity": 5000, "DesignCapacity": 6000, "NominalChargeCapacity": 5400, "Temperature": 3032, "Amperage": NSNumber(value: Int64(-1000)), "Voltage": 12000])
        check(fixture.hardwarePercent == 70 && fixture.percent == 72, "Hardware and macOS percent remain distinct")
        check(fixture.watts == -12 && fixture.health == 90, "Signed discharge power and health")
        let disabledAdapter = BatterySnapshot.parse(["AppleRawExternalConnected": false, "ExternalConnected": false, "AdapterDetails": ["Watts": 35]])
        check(disabledAdapter.physicalAdapter && !disabledAdapter.plugged, "Negotiated adapter remains physically attached during software discharge")
        command = await execute("/usr/bin/printf", ["battery transport"])
        check(command.code == 0 && command.output == "battery transport", "Capture command output")
        missing = await execute("/no/such/chargegarden-tool", [])
        check(missing.code != 0 && !missing.output.isEmpty, "Missing executable error")
        let timeout = await execute("/bin/sleep", ["3"], timeout: 0.1)
        check(timeout.code != 0, "Bounded command execution")
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "UTC")!
        task = ScheduledTask(); task.start = date("2028-01-31T09:00:00Z"); task.repeatRule = .monthly
        check(task.next(after: task.start, calendar: calendar) == date("2028-02-29T09:00:00Z"), "Monthly end-of-month clamping")
        check(task.next(after: date("2028-02-29T09:00:00Z"), calendar: calendar) == date("2028-03-31T09:00:00Z"), "Monthly anchor survives short months")
        task.repeatRule = .yearly; task.start = date("2028-02-29T09:00:00Z")
        check(task.next(after: task.start, calendar: calendar) == date("2029-02-28T09:00:00Z"), "Leap-year schedule")
        task.repeatRule = .weekdays; task.start = date("2026-11-06T09:00:00Z")
        check(task.next(after: task.start, calendar: calendar) == date("2026-11-09T09:00:00Z"), "Weekdays skip weekends")
        task.repeatRule = .weekly; task.weekdays = [2, 4]
        check(task.next(after: task.start, calendar: calendar) == date("2026-11-09T09:00:00Z"), "Multiple weekly days")
        task.repeatRule = .fortnightly; task.start = date("2026-11-01T09:00:00Z")
        check(task.next(after: date("2026-11-30T10:00:00Z"), calendar: calendar) == date("2026-12-13T09:00:00Z"), "Fortnightly schedule catches up in one step")
        task.repeatRule = .once; check(task.next(after: Date(), calendar: calendar) == nil, "One-shot schedule ends")
        request = AutomationRequest(action: .setLimit, target: 65)
        let parsedRequest = try AutomationRequest(url: request.url)
        check(parsedRequest == request, "URL action round-trip")
        do { _ = try AutomationRequest(url: URL(string: "chargegarden://action?name=setLimit&target=999")!); preconditionFailure("invalid target accepted") } catch { count += 1 }
        do { _ = try AutomationRequest(url: URL(string: "https://action?name=topUp")!); preconditionFailure("invalid scheme accepted") } catch { count += 1 }
        // External action links always require individual approval.
        check(CareAction.allCases.allSatisfy { action in
            if case .confirm = URLActionGate.decide(AutomationRequest(action: action).url) { return true }
            return false
        }, "Every state-changing URL action requires confirmation")
        for shown in [false, true] {
            check(URLActionGate.popoverTarget("open", shown: shown), "Open is idempotent")
            check(!URLActionGate.popoverTarget("closed", shown: shown), "Closed is idempotent")
            check(URLActionGate.popoverTarget(nil, shown: shown) != shown, "An unspecified state toggles")
            check(URLActionGate.popoverTarget("invalid", shown: shown) == shown, "Unknown states leave the popover alone")
        }
        if case .popover(let wantedState) = URLActionGate.decide(URL(string: "chargegarden://popover?state=open")!), wantedState == "open" { count += 1 }
        else { preconditionFailure("popover URL must stay ungated and keep its state query") }
        if case .confirm(let request) = URLActionGate.decide(URL(string: "chargegarden://action?name=setLimit&target=80")!), request.action == .setLimit, request.target == 80 { count += 1 }
        else { preconditionFailure("confirmation must carry the requested target") }
        if case .invalid = URLActionGate.decide(URL(string: "chargegarden://action?name=setLimit&target=999")!) { count += 1 }
        else { preconditionFailure("malformed target URL must still be rejected") }
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("ChargeGardenChecks-" + UUID().uuidString)
        store = StateStore(url: temp.appendingPathComponent("state.json"))
    }
}
#endif
