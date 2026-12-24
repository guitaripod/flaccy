import AppKit

extension NSEvent {

    /// Whether the key is Return, or Enter on the number pad.
    var isReturn: Bool {
        type == .keyDown && (keyCode == 36 || keyCode == 76)
    }
}
