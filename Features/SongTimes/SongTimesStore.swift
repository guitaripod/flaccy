import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// Each song's start and stop times as the app uses them: read from the library database once, kept by song key,
/// written back through `DatabaseManager.setSongTimes` (which queues them for Flaccy Server) and handed to the player
/// so the playing and the waiting song follow at once.
@MainActor
final class SongTimesStore {

    static let shared = SongTimesStore()

    /// Posted after any song's times change here, so what carries them elsewhere (the watch's catalog) follows.
    static let didChange = Notification.Name("com.midgarcorp.flaccy.SongTimesDidChange")

    private var times: [String: SongTimes] = [:]
    private var hasLoaded = false

    private init() {}

    /// Where `track` starts and stops; empty when the person never set either.
    func times(for track: Track) -> SongTimes {
        loadIfNeeded()
        guard !times.isEmpty, let key = SongVolumeStore.shared.key(for: track) else { return SongTimes() }
        return times[key] ?? SongTimes()
    }

    /// Saves where a song starts and stops: the library keeps it, the player follows at once and every Flaccy that
    /// syncs with the same Flaccy Server follows too.
    func set(_ new: SongTimes, for track: Track) throws {
        loadIfNeeded()
        guard let key = SongVolumeStore.shared.key(for: track), new.isValid else { return }
        try DatabaseManager.shared.setSongTimes(title: track.title, artist: track.artist, times: new)
        times[key] = new.isEmpty ? nil : new
        MidgarLog.info(
            "Song times \(new.startMs)–\(new.stopMs.map(String.init) ?? "end") ms for \(track.title) — \(track.artist)", category: .playback
        )
        AudioPlayer.shared.songTimesDidChange()
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    /// Reads every song's times again, after Flaccy Server brought new ones or an edit moved them to a new title.
    func reload() {
        do {
            times = try DatabaseManager.shared.songTimes()
            hasLoaded = true
        } catch {
            MidgarLog.error("Song times could not be read: \(error.localizedDescription)", category: .database)
        }
        AudioPlayer.shared.songTimesDidChange()
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    private func loadIfNeeded() {
        guard !hasLoaded else { return }
        hasLoaded = true
        do {
            times = try DatabaseManager.shared.songTimes()
        } catch {
            MidgarLog.error("Song times could not be read: \(error.localizedDescription)", category: .database)
        }
    }
}
