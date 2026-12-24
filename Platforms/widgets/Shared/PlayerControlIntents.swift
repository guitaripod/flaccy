#if !LEGACY_MAC_HANDOFF
import AppIntents
import Foundation

/// Plays or pauses from a widget button. As an audio playback intent it runs in the app, which owns the player; the
/// widget extension only carries the type so its buttons can name it.
struct TogglePlaybackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play or Pause"
    static let description = IntentDescription("Plays or pauses the music in Flaccy.")
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        try await PlayerRemote.togglePlayPause()
        return .result()
    }
}

/// Sets playing on or off, which is what a Control Center toggle hands over.
struct SetPlaybackIntent: SetValueIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play or Pause"
    static let description = IntentDescription("Plays or pauses the music in Flaccy.")
    static let isDiscoverable = false

    @Parameter(title: "Playing")
    var value: Bool

    func perform() async throws -> some IntentResult {
        try await PlayerRemote.setPlaying(value)
        return .result()
    }
}

/// Skips to the next song in the queue.
struct NextSongIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Next Song"
    static let description = IntentDescription("Skips to the next song in Flaccy.")
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        try await PlayerRemote.next()
        return .result()
    }
}

/// Goes back to the start of the song, or to the one before it, the way the player's back button does.
struct PreviousSongIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Previous Song"
    static let description = IntentDescription("Goes back a song in Flaccy.")
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        try await PlayerRemote.previous()
        return .result()
    }
}

/// Brings the music another device plays to this one. Shortcuts has `PlayHereIntent`, which can name the device.
struct PlayHereControlIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play Here"
    static let description = IntentDescription("Brings the music on another device to this one, at the same place in the song.")
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        try await PlayerRemote.playHere()
        return .result()
    }
}

/// Starts Library Radio, the endless station Home's button starts.
struct LibraryRadioControlIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Library Radio"
    static let description = IntentDescription("Starts an endless station from your whole library.")
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        try await PlayerRemote.startLibraryRadio()
        return .result()
    }
}
#endif
