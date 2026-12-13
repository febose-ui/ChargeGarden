import SwiftUI
import AppKit

/// AppKit-backed numeric charge-target field. SwiftUI's platform text field can apply a scaled
/// font after its native intrinsic height has been created; in the offscreen proof that left a
/// 21.45 pt font inside a stale 16 pt NSTextField frame in some event-loop orderings. Setting the
/// exact font on the NSTextField itself makes typography and layout one deterministic input.
struct ChargeTargetTextField: NSViewRepresentable {
    var placeholder: String
    @Binding var text: String
    var typeScale: CGFloat
    var accessibilityLabel: String
    @Binding var focused: Bool
    var onSubmit: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        var focused: Binding<Bool>
        var onSubmit: () -> Void

        init(text: Binding<String>, focused: Binding<Bool>, onSubmit: @escaping () -> Void) {
            self.text = text
            self.focused = focused
            self.onSubmit = onSubmit
        }

        func controlTextDidBeginEditing(_ notification: Notification) {
            focused.wrappedValue = true
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            if text.wrappedValue != field.stringValue { text.wrappedValue = field.stringValue }
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            if let field = notification.object as? NSTextField, text.wrappedValue != field.stringValue {
                text.wrappedValue = field.stringValue
            }
            focused.wrappedValue = false
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard commandSelector == #selector(NSResponder.insertNewline(_:)) else { return false }
            if let field = control as? NSTextField, text.wrappedValue != field.stringValue {
                text.wrappedValue = field.stringValue
            }
            onSubmit()
            return true
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, focused: $focused, onSubmit: onSubmit)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.delegate = context.coordinator
        configure(field, context: context)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.text = $text
        context.coordinator.focused = $focused
        context.coordinator.onSubmit = onSubmit
        configure(field, context: context)
    }

    private func configure(_ field: NSTextField, context: Context) {
        if field.stringValue != text { field.stringValue = text }
        field.placeholderString = placeholder
        field.font = ChargeTargetFieldLayout.font(typeScale: typeScale)
        field.alignment = .right
        field.isEditable = true
        field.isSelectable = true
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.lineBreakMode = .byClipping
        field.maximumNumberOfLines = 1
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.isEnabled = isEnabled
        field.setAccessibilityLabel(accessibilityLabel)
        field.invalidateIntrinsicContentSize()
    }
}
