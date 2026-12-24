import Foundation

/// The extension's side of the player intents. They are audio playback intents, so the system runs them in the app,
/// whose `PlayerRemote` drives the player; the extension never performs them itself.
enum PlayerRemote {
    static func togglePlayPause() async throws {}
    static func setPlaying(_ playing: Bool) async throws {}
    static func next() async throws {}
    static func previous() async throws {}
    static func startLibraryRadio() async throws {}
    static func playHere() async throws {}
}
