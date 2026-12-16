import FlaccyCore
import UIKit

/// Warms the covers of every tab's first screen once the library has loaded, so
/// switching between Albums, Songs, Artists, Genres and Playlists draws its rows
/// from the artwork cache instead of starting a decode for each visible cell.
extension LibraryViewController {

    func invalidateTabArtworkPrewarm() {
        prewarmedArtworkGeneration = -1
        artworkPrewarmTask?.cancel()
        artworkPrewarmTask = nil
    }

    func prewarmTabArtworkIfNeeded() {
        let generation = viewModel.prewarmGeneration
        guard prewarmedArtworkGeneration != generation, !viewModel.library.albums.isEmpty else { return }
        prewarmedArtworkGeneration = generation
        artworkPrewarmTask?.cancel()
        artworkPrewarmTask = Task { [weak self] in
            guard let self else { return }
            await self.waitForReadySegments()
            guard !Task.isCancelled, self.viewModel.prewarmGeneration == generation else { return }
            await self.preloadFirstScreenArtwork(generation: generation)
        }
    }

    private func waitForReadySegments() async {
        await viewModel.waitForPrewarming()
        for segment in [LibraryViewModel.Segment.songs, .artists, .genres, .playlists] {
            await viewModel.ensureWarm(segment)
        }
    }

    private func preloadFirstScreenArtwork(generation: Int) async {
        let cache = AlbumArtworkCache.shared
        for album in viewModel.sortedAlbums.prefix(24) {
            cache.preloadThumbnail(forAlbum: album.title, artist: album.artist)
        }
        for track in viewModel.sortedSongs.prefix(24) {
            cache.preloadThumbnail(forAlbum: track.albumTitle, artist: track.artist)
        }
        for artist in viewModel.sortedArtists.prefix(24) {
            guard let album = viewModel.firstAlbum(forArtist: artist.name) else { continue }
            cache.preloadThumbnail(forAlbum: album.title, artist: album.artist)
        }
        for genre in viewModel.sortedGenres.prefix(24) {
            guard let cover = genre.covers.first else { continue }
            cache.preloadThumbnail(forAlbum: cover.title, artist: cover.artist)
        }
        for smart in viewModel.smartPlaylists.prefix(12) {
            guard let cover = smart.covers.first else { continue }
            cache.preloadThumbnail(forAlbum: cover.title, artist: cover.artist)
        }

        let playlists = viewModel.playlists
        await playlistAlbumIndex.prewarm(
            playlistIds: playlists.map(\.id), tracks: viewModel.library.allTracks
        )
        guard !Task.isCancelled, viewModel.prewarmGeneration == generation else { return }
        for playlist in playlists.prefix(24) {
            guard let entry = playlistAlbumIndex.cachedEntry(forPlaylist: playlist.id) else { continue }
            if entry.hasCustomCover {
                cache.preloadThumbnail(
                    forAlbum: PlaylistCover.title(forPlaylist: playlist.id), artist: PlaylistCover.artist
                )
            } else if let album = entry.album {
                cache.preloadThumbnail(forAlbum: album.title, artist: album.artist)
            }
        }
    }
}
