import FlaccyCore
import FlaccyEngine
import MidgarCore
import UIKit

/// The one place a screen of the TV starts music from: it plays, opens the player on it, and says why when it cannot.
enum TVPlay {

    static func start(_ tracks: [Track], at index: Int = 0, context: PlaybackContext?, shuffled: Bool = false) {
        guard !tracks.isEmpty else {
            if let context { TVRouter.shared.toast(String(localized: "No songs in \(context.title) yet")) }
            return
        }
        guard tracks.contains(where: { !$0.isUnavailableOffline }) else {
            TVRouter.shared.sayServerIsAway()
            return
        }
        guard PurchaseManager.shared.allowsPlayback || tracks.allSatisfy({ SampleMusicService.isSample($0.fileURL) }) else {
            TVRouter.shared.openPaywall()
            return
        }
        if shuffled {
            AudioPlayer.shared.play(tracks.shuffled(), startingAt: 0, context: context)
        } else {
            AudioPlayer.shared.play(tracks, startingAt: index, context: context)
        }
        TVRouter.shared.openPlayer()
    }

    static func album(_ album: Album, at index: Int = 0, shuffled: Bool = false) {
        start(album.tracks, at: index, context: HomeFeedBuilder.albumContext(album), shuffled: shuffled)
    }

    /// Everything in the library, each recording once.
    static func shuffleLibrary() {
        start(CleanLibrarySetting.uniquePool(Library.shared.allTracks), context: nil, shuffled: true)
    }

    static func libraryRadio() {
        station { AudioPlayer.shared.playLibraryRadio() }
    }

    static func station(seedArtist artist: String) {
        station { AudioPlayer.shared.startStation(seedArtist: artist) }
    }

    static func station(seedTrack track: Track) {
        station { AudioPlayer.shared.startStation(seedTrack: track) }
    }

    /// Plays the thing a card on Home names.
    static func context(_ item: HomeFeed.Item, mixes: [SuggestedPlaylist]) {
        let context = item.context
        switch context.kind {
        case .radio: station { AudioPlayer.shared.startRadio(context: context.id) }
        case .mix:
            if context.id == "crate-dig" {
                station { AudioPlayer.shared.playCrateDig() }
            } else if let mix = mixes.first(where: { $0.id == context.id }) {
                self.mix(mix)
            }
        case .album:
            guard let album = item.coverAlbums.first else { return }
            start(album.tracks, context: context)
        case .playlist:
            if let smart = context.id.split(separator: ":").last.flatMap({ Int64($0) }), context.id.hasPrefix("smart:") {
                Task { start(await SmartPlaylistLibrary.load(id: smart)?.tracks ?? [], context: context) }
            } else if let id = Int64(context.id) {
                start(HomeFeedBuilder.playlistTracks(id: id, library: Library.shared.allTracks, database: .shared), context: context)
            }
        case .queue: resume()
        }
    }

    static func mix(_ mix: SuggestedPlaylist, shuffled: Bool = false) {
        start(mix.tracks, context: PlaybackContext(kind: .mix, id: mix.id, title: mix.title, subtitle: mix.subtitle), shuffled: shuffled)
    }

    /// Goes on with the saved queue, where it was left.
    static func resume() {
        let player = AudioPlayer.shared
        guard !player.queue.isEmpty else { return }
        if player.currentTrack?.isUnavailableOffline == true {
            TVRouter.shared.sayServerIsAway()
            return
        }
        if !player.isPlaying { player.togglePlayPause() }
        if PurchaseManager.shared.allowsPlayback || player.isPlaying { TVRouter.shared.openPlayer() }
    }

    private static func station(_ begin: () -> Void) {
        guard !Library.shared.allTracks.isEmpty else { return }
        guard Library.shared.allTracks.contains(where: { !$0.isUnavailableOffline }) else {
            TVRouter.shared.sayServerIsAway()
            return
        }
        guard PurchaseManager.shared.allowsPlayback else {
            TVRouter.shared.openPaywall()
            return
        }
        begin()
        TVRouter.shared.openPlayer()
    }
}

/// The remote's Play/Pause button, wherever the focus is. With nothing to go on with it starts the library, shuffled.
enum TVPlayPause {

    static func press() {
        let player = AudioPlayer.shared
        guard !player.queue.isEmpty else {
            if !player.isRestoringQueue { TVPlay.shuffleLibrary() }
            return
        }
        if !player.isPlaying, player.currentTrack?.isUnavailableOffline == true {
            TVRouter.shared.sayServerIsAway()
            return
        }
        player.togglePlayPause()
    }
}
