import Foundation
import AppKit

extension BatteryModel {
    /// Stops and removes ChargeGarden's charging helper, after the caller has confirmed in the UI.
    ///
    /// This wires the helper's own `uninstall` command: it unloads and removes the launch daemon and
    /// restores normal charging, then this method removes the installed binary. ChargeGarden's config
    /// is kept by default so reinstalling restores the user's settings; it is deleted only when the
    /// caller explicitly opts in. A launch daemon that belongs to another app is left untouched.
    func removeHelper(alsoDeleteSettings: Bool = false) async {
        guard !busy else { return }
        let installed = LiveBackend.installed
        // Use the bundled v4 helper to run `uninstall`: it always understands --also-remove-config,
        // even when the installed binary is an older helper. Uninstall targets the hardcoded daemon
        // plist and resets charging regardless of which copy of the CLI invokes it.
        guard let helper = Bundle.main.path(forResource: "batt", ofType: nil) else {
            message = "The bundled helper is missing. Rebuild the app."
            return
        }
        let plist = "/Library/LaunchDaemons/cc.chlc.batt.plist"

        // Safety: never touch a batt installation that belongs to another app.
        if FileManager.default.fileExists(atPath: plist) {
            let data = (try? Data(contentsOf: URL(fileURLWithPath: plist))) ?? Data()
            let object = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
            let arguments = object?["ProgramArguments"] as? [String] ?? []
            guard arguments.first == installed else {
                message = "The installed charging helper belongs to another app. It was left untouched; remove it from that app before using ChargeGarden's removal."
                return
            }
        }

        busy = true
        defer { busy = false }
        func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        var script = "set -e\n"
        script += "if [ -f \(quote(plist)) ]; then\n"
        script += "  \(quote(helper)) uninstall\(alsoDeleteSettings ? " --also-remove-config" : "")\n"
        script += "fi\n"
        script += "if [ -e \(quote(installed)) ]; then /bin/rm -f \(quote(installed)); fi\n"
        let escaped = script.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n")
        let result = await execute("/usr/bin/osascript", ["-e", "do shell script \"\(escaped)\" with administrator privileges"], timeout: 180)

        if result.code == 0 {
            // Report disconnected immediately; the next poll will confirm the socket is gone.
            ready = false
            gardenReady = false
            helperCurrent = false
            care = nil
            config = [:]
            calibration = [:]
            careValues = [:]
            message = "Charging helper removed. Charging is back under macOS control; reinstall the helper to manage your limit again."
            Notifier.post("Charging Helper Removed", "ChargeGarden no longer controls charging. Reinstall the helper to manage your charge limit again.", id: "helper-removed")
        } else {
            message = "The helper could not be removed: " + String(result.output.suffix(900))
        }
    }
}
