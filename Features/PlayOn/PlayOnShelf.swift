import FlaccyCore
import FlaccyEngine
import Foundation

/// The tracks the screens show for another device's songs: the same song from this library, with its cover, when it is here,
/// and a stand-in carrying the other device's title, artist, album and length until it is found or when it is not.
@MainActor
final class PlayOnShelf {

    private static let capacity = 2_000

    private var found: [PlayOnSong: Track] = [:]
    private var absent: Set<PlayOnSong> = []
    private var asking: Set<PlayOnSong> = []

    /// Called when songs turned out to be in this library, so the screens can show them with their covers.
    var onFound: (() -> Void)?

    func track(for song: PlayOnSong) -> Track {
        if let track = found[song] { return track }
        look(for: [song])
        return Self.standIn(for: song)
    }

    func isInLibrary(_ song: PlayOnSong) -> Bool {
        found[song] != nil
    }

    func look(for songs: [PlayOnSong]) {
        let wanted = Array(Set(songs.filter { found[$0] == nil && !absent.contains($0) && !asking.contains($0) }))
        guard !wanted.isEmpty else { return }
        if found.count + absent.count > Self.capacity {
            found.removeAll()
            absent.removeAll()
        }
        asking.formUnion(wanted)
        Task { [weak self] in
            let records = await Task.detached { PlayOnLibrary.records(for: wanted, refreshingKeys: false) }.value
            self?.take(wanted, AudioPlayer.local.engine.tracks(from: records))
        }
    }

    private func take(_ songs: [PlayOnSong], _ tracks: [Track?]) {
        var anyFound = false
        for (song, track) in zip(songs, tracks) {
            asking.remove(song)
            if let track {
                found[song] = track
                anyFound = true
            } else {
                absent.insert(song)
            }
        }
        if anyFound { onFound?() }
    }

    /// A track for a song this library does not hold, addressed `playon://song/<song key>` so nothing mistakes it for a file.
    static func standIn(for song: PlayOnSong) -> Track {
        let key = song.songKey.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
        return Track(
            fileURL: URL(string: "playon://song/\(key)") ?? URL(fileURLWithPath: "/playon"),
            title: song.title, artist: song.artist, albumTitle: song.album, albumArtist: nil, trackNumber: 0,
            duration: TimeInterval(song.durationMs) / 1000, artwork: nil, dbID: nil
        )
    }

    static func isStandIn(_ track: Track) -> Bool {
        track.fileURL.scheme == "playon"
    }
}
