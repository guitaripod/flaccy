import AppKit

extension NSView {

    /// Makes the view one control called `name` for VoiceOver, so that the words and pictures drawn inside it are not read
    /// out one after another. What a press does is the view's own `accessibilityPerformPress()`: a view that only watches the
    /// mouse has none, and neither VoiceOver nor Voice Control can use it then.
    func speak(as role: NSAccessibility.Role, _ name: String) {
        setAccessibilityElement(true)
        setAccessibilityRole(role)
        setAccessibilityLabel(name)
        setAccessibilityChildren([])
    }

    /// Runs `action` for an assistive press and answers that it was taken. A menu or a sheet keeps every event to itself
    /// until it closes, so it opens only after the press has had its answer.
    func press(_ action: @escaping () -> Void) -> Bool {
        DispatchQueue.main.async(execute: action)
        return true
    }

    /// Offers `action` beside the press, in VoiceOver's list of actions, or offers nothing more.
    func offer(_ name: String, _ action: (() -> Void)?) {
        guard let action else { return setAccessibilityCustomActions(nil) }
        setAccessibilityCustomActions([NSAccessibilityCustomAction(name: name) {
            DispatchQueue.main.async(execute: action)
            return true
        }])
    }
}

/// A view whose clicks its owner catches, and which VoiceOver presses through `onPress`.
final class MacPressView: NSView {

    var onPress: (() -> Void)?

    override func accessibilityPerformPress() -> Bool {
        guard let onPress else { return false }
        return press(onPress)
    }
}
