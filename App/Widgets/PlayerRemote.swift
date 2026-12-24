#if !LEGACY_MAC_HANDOFF
import Foundation

/// What a widget button or Control Center control does once the system runs its intent in the app: the same player
/// calls the Now Playing screen makes, after the queue a previous launch saved is put back for a launch the widget
/// started. Each one writes the widget shelf at once, so the widget shows the change before the app is suspended.
enum PlayerRemote {

    static func togglePlayPause() async throws {
        try IntentLibrary.requireLibrary()
        await IntentLibrary.reachControlledDevice()
        try await setPlaying(!IntentLibrary.player.isPlaying)
    }

    static func setPlaying(_ playing: Bool) async throws {
        IntentLibrary.note(playing ? "Widget Play" : "Widget Pause")
        try IntentLibrary.requireLibrary()
        await IntentLibrary.reachControlledDevice()
        let player = IntentLibrary.player
        if playing {
            try IntentLibrary.requireListening()
            await IntentLibrary.restoreSavedQueue()
            guard !player.queue.isEmpty else { throw IntentLibrary.fail(.nothingToResume) }
        }
        if player.isPlaying != playing { player.togglePlayPause() }
        WidgetShelfPublisher.shared.publishNow()
    }

    static func next() async throws {
        IntentLibrary.note("Widget Next Song")
        let player = try await loadedPlayer()
        player.nextTrack()
        WidgetShelfPublisher.shared.publishNow()
    }

    static func previous() async throws {
        IntentLibrary.note("Widget Previous Song")
        let player = try await loadedPlayer()
        player.previousTrack()
        WidgetShelfPublisher.shared.publishNow()
    }

    static func startLibraryRadio() async throws {
        _ = try await PlayMixIntent(mix: .libraryRadio).perform()
        WidgetShelfPublisher.shared.publishNow()
    }

    static func playHere() async throws {
        try await PlayOnRemote.playHere(from: nil)
        WidgetShelfPublisher.shared.publishNow()
    }

    /// The player with a song loaded, putting back the saved queue first when nothing is.
    private static func loadedPlayer() async throws -> AudioPlaying {
        try IntentLibrary.requireListening()
        await IntentLibrary.restoreSavedQueue()
        let player = IntentLibrary.player
        guard player.currentTrack != nil else { throw IntentLibrary.fail(.nothingPlaying) }
        return player
    }
}
#endif
