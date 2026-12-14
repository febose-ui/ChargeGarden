import OSLog

/// Shared os_log categories. These are diagnostics for failures the interface cannot fix; user-facing
/// state remains localized copy in the app rather than a raw log message.
enum AppLog {
    static let persistence = Logger(subsystem: "local.chargegarden.app", category: "persistence")
    static let helper = Logger(subsystem: "local.chargegarden.app", category: "helper")
    static let snapshots = Logger(subsystem: "local.chargegarden.app", category: "snapshots")
}
