import AppKit

extension NSStackView {
    /// Keeps a row of playback controls left to right in a language that mirrors the rest of the window: time runs
    /// the same way everywhere, so elapsed time stays left of the scrubber and next stays to the right of previous.
    func keepPlaybackOrder() {
        userInterfaceLayoutDirection = .leftToRight
    }
}
