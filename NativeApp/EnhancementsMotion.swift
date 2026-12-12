import SwiftUI
import AppKit

// MARK: - Motion

private struct AccessibilityReduceMotionOverrideKey: EnvironmentKey { static let defaultValue: Bool? = nil }
extension EnvironmentValues {
    /// Render/check seam: SwiftUI's `accessibilityReduceMotion` environment value is read-only,
    /// so offscreen evidence cannot inject it directly. Production never sets this override and
    /// therefore follows the system value exactly as before.
    var accessibilityReduceMotionOverride: Bool? {
        get { self[AccessibilityReduceMotionOverrideKey.self] }
        set { self[AccessibilityReduceMotionOverrideKey.self] = newValue }
    }
    var accessibilityReduceMotionEffective: Bool { accessibilityReduceMotionOverride ?? accessibilityReduceMotion }
}

/// One place for the app's animation vocabulary. Every preset is short and only runs in response
/// to a user action or a value changing, so an idle app still costs nothing. The presets are
/// computed so the system Reduce Motion setting is honoured even at call sites that do not inject
/// the SwiftUI environment value (for example static transition definitions).
extension ContentTransition {
    /// Numeric digit roll that collapses to identity when Reduce Motion is on.
    /// SwiftUI does not suppress content transitions automatically on macOS,
    /// so every numeric readout routes through this helper.
    static func numericTextUnlessReduced(_ reduce: Bool) -> ContentTransition {
        reduce ? .identity : .numericText()
    }
}

enum Motion {
    /// True when the user asked macOS to reduce motion. Read lazily so the current setting is used.
    static var reduced: Bool {
        #if SELF_TEST
        if let overrideReduceMotion { return overrideReduceMotion }
        #endif
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    #if SELF_TEST
    /// Test/render seam for static transitions and animation presets. Nil follows the real system.
    static var overrideReduceMotion: Bool? = nil
    #endif

    static var tab: Animation { reduced ? .linear(duration: 0) : .snappy(duration: 0.28) }
    static var gentle: Animation { reduced ? .linear(duration: 0) : .easeInOut(duration: 0.22) }
    static var gauge: Animation { reduced ? .linear(duration: 0) : .spring(response: 0.45, dampingFraction: 0.8) }
    static var banner: Animation { reduced ? .linear(duration: 0) : .snappy(duration: 0.3) }
    static var handle: Animation { reduced ? .linear(duration: 0) : .snappy(duration: 0.25) }
    static var press: Animation { reduced ? .linear(duration: 0) : .snappy(duration: 0.14) }

    enum Transition {
        static var banner: AnyTransition {
            reduced ? AnyTransition.opacity : AnyTransition.move(edge: .top).combined(with: .opacity)
        }
        static var page: AnyTransition {
            reduced
                ? AnyTransition.opacity
                : AnyTransition.asymmetric(
                    insertion: .opacity.combined(with: .offset(y: 8)).combined(with: .scale(scale: 0.992, anchor: .top)),
                    removal: .opacity
                )
        }
    }

    /// Respect the system Reduce Motion setting without spreading conditionals through the views.
    static func run(_ reduce: Bool, _ body: () -> Void) {
        if reduce || reduced { body() } else { withAnimation(tab, body) }
    }
}

/// Gives buttons a small springy press response. Plain style keeps the surrounding layout intact.
struct SpringButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotionEffective) private var reduce
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
            .scaleEffect(configuration.isPressed && !reduce ? 0.97 : 1)
            .animation(reduce ? nil : Motion.press, value: configuration.isPressed)
    }
}
