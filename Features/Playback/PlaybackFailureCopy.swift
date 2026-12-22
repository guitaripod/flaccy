import FlaccyCore
import Foundation

/// What a person reads when songs could not play: which, why, and what gets them playing.
enum PlaybackFailureCopy {

    /// `title` is the last of `count` songs in a row that could not play.
    static func message(title: String, count: Int, failure: PlaybackFailure) -> String {
        let lead = count == 1
            ? String(localized: "Couldn't play \u{201C}\(title)\u{201D}.")
            : String(localized: "Couldn't play \(count) songs.")
        return "\(lead)\n\(remedy(for: failure))"
    }

    private static func remedy(for failure: PlaybackFailure) -> String {
        switch failure {
        case .missing:
            #if os(macOS)
            String(localized: "This music isn't where it was. Connect the drive it is on, or add it again.")
            #else
            String(localized: "This music is no longer on this device. Add it again to hear it.")
            #endif
        case .unreadable:
            String(localized: "This music is damaged or in a format this device can't play. Try another copy of it.")
        case .unsent:
            String(localized: "The server didn't answer. Check that it is running and that this device is on the same network or Tailscale.")
        }
    }
}
