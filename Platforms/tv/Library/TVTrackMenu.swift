import FlaccyCore
import FlaccyEngine
import UIKit

/// What holding the remote's select button on a song or an album offers.
@MainActor
enum TVTrackMenu {

    /// `leavesOut` drops the lines that lead to the page the person is on.
    static func menu(for track: Track, leavesOutAlbum: Bool = false, leavesOutArtist: Bool = false) -> UIMenu {
        let isLoved = LovedTracksService.shared.isLoved(track: track)
        var lines: [UIMenuElement] = queueing([track])
        lines.append(UIAction(
            title: isLoved ? String(localized: "Unlove") : String(localized: "Love"), image: UIImage(systemName: isLoved ? "heart.slash" : "heart")
        ) { _ in love(track) })
        lines.append(UIAction(title: String(localized: "Start Station"), image: UIImage(systemName: "dot.radiowaves.left.and.right")) { _ in
            TVPlay.station(seedTrack: track)
        })
        var places: [UIMenuElement] = []
        if !leavesOutAlbum, let album = AlbumLookup.album(holding: track, in: Library.shared.albums) {
            places.append(UIAction(title: HomeCopy.goToAlbum, image: UIImage(systemName: "square.stack")) { _ in TVRouter.shared.open(album) })
        }
        if !leavesOutArtist {
            places.append(UIAction(title: String(localized: "Go to Artist"), image: UIImage(systemName: "music.microphone")) { _ in
                TVRouter.shared.openArtist(artist(of: track))
            })
        }
        if !places.isEmpty { lines.append(UIMenu(options: .displayInline, children: places)) }
        return UIMenu(title: track.title, children: lines)
    }

    static func menu(for album: Album, leavesOutArtist: Bool = false) -> UIMenu {
        var lines: [UIMenuElement] = [
            UIAction(title: HomeCopy.play, image: UIImage(systemName: "play")) { _ in TVPlay.album(album) },
            UIAction(title: HomeCopy.shuffle, image: UIImage(systemName: "shuffle")) { _ in TVPlay.album(album, shuffled: true) },
        ]
        lines += queueing(album.tracks)
        if !leavesOutArtist {
            lines.append(UIMenu(options: .displayInline, children: [
                UIAction(title: String(localized: "Go to Artist"), image: UIImage(systemName: "music.microphone")) { _ in
                    TVRouter.shared.openArtist(album.artist)
                },
            ]))
        }
        return UIMenu(title: album.title, children: lines)
    }

    static func menu(forArtist name: String) -> UIMenu {
        let songs = { ArtistPageLibrary(artist: name, among: Library.shared.albums).owned }
        let context = PlaybackContext(kind: .mix, id: "artist:\(ArtistNames.key(name))", title: name, subtitle: "")
        return UIMenu(title: name, children: [
            UIAction(title: HomeCopy.play, image: UIImage(systemName: "play")) { _ in TVPlay.start(songs(), context: context) },
            UIAction(title: HomeCopy.shuffle, image: UIImage(systemName: "shuffle")) { _ in TVPlay.start(songs(), context: context, shuffled: true) },
            UIAction(title: String(localized: "Start Station"), image: UIImage(systemName: "dot.radiowaves.left.and.right")) { _ in
                TVPlay.station(seedArtist: name)
            },
        ])
    }

    /// The artist whose page a song leads to: the first of those its credit names.
    static func artist(of track: Track) -> String {
        Library.shared.artistRoster.name(for: track.artist)
    }

    private static func queueing(_ tracks: [Track]) -> [UIMenuElement] {
        [
            UIAction(title: String(localized: "Play Next"), image: UIImage(systemName: "text.line.first.and.arrowtriangle.forward")) { _ in
                queue(tracks, next: true)
            },
            UIAction(title: String(localized: "Add to Queue"), image: UIImage(systemName: "text.append")) { _ in queue(tracks, next: false) },
        ]
    }

    private static func queue(_ tracks: [Track], next: Bool) {
        guard !tracks.isEmpty else { return }
        let player = AudioPlayer.shared
        if next { tracks.reversed().forEach(player.insertNext) } else { tracks.forEach(player.addToQueue) }
        TVRouter.shared.toast(next ? HomeCopy.playingNext : String(localized: "Added to queue"), style: .success)
    }

    static func love(_ track: Track) {
        Task {
            let isLoved = await LovedTracksService.shared.toggleLove(track: track)
            TVRouter.shared.toast(isLoved ? String(localized: "Loved") : String(localized: "Not loved"), style: .success)
        }
    }
}
