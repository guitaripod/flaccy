import Foundation
import MidgarCore
import FlaccyCore

extension AudioPlaying {

    /// Starts the radio a context names: an artist's station, or Library Radio.
    func startRadio(context id: String) {
        guard let artist = AudioPlayer.radioArtist(ofContext: id) else { return playLibraryRadio() }
        startStation(seedArtist: artist)
    }
}

extension AudioPlayer {

    /// Builds a station of the seed artist's tracks plus similar-in-library artists
    /// (weighted by match) off the main thread, then plays from the top.
    func startStation(seedArtist: String) {
        guard !isBuildingStation else { return }
        isBuildingStation = true
        let seedArtist = Library.shared.artistName(for: seedArtist)
        let pool = Library.shared.allTracks
        MidgarLog.info("Building artist station for \(seedArtist) from \(pool.count) library tracks", category: .playback)
        Task.detached { [weak self] in
            let pool = CleanLibrarySetting.uniquePool(pool)
            let tracks = await StationBuilder.artistStation(
                seedArtist: seedArtist, pool: pool, excluding: [], limit: StationBuilder.stationSize
            )
            guard let self else { return }
            await MainActor.run {
                self.startBuiltStation(tracks, seedArtist: seedArtist, context: Self.artistRadioContext(seedArtist))
            }
        }
    }

    /// Builds a station seeded by the track's artist, biased to place the seed track
    /// first; falls back to a plain artist station when similar data is unavailable.
    func startStation(seedTrack: Track) {
        guard !isBuildingStation else { return }
        isBuildingStation = true
        let artist = Library.shared.artistName(for: seedTrack.artist)
        let pool = Library.shared.allTracks
        MidgarLog.info("Building track station for \(seedTrack.title) - \(seedTrack.artist)", category: .playback)
        Task.detached { [weak self] in
            let pool = CleanLibrarySetting.uniquePool(pool, preferring: [seedTrack])
            let tracks = await StationBuilder.trackStation(
                seedTrack: seedTrack, pool: pool, excluding: [], limit: StationBuilder.stationSize
            )
            guard let self else { return }
            await MainActor.run {
                self.startBuiltStation(tracks, seedArtist: artist, context: Self.artistRadioContext(artist))
            }
        }
    }

    /// Builds a station from the user's most-played tracks (weighted by scrobble
    /// count) shuffled with variety.
    func playLibraryRadio() {
        guard !isBuildingStation else { return }
        isBuildingStation = true
        let pool = Library.shared.allTracks
        MidgarLog.info("Building library radio from \(pool.count) library tracks", category: .playback)
        Task.detached { [weak self] in
            let pool = CleanLibrarySetting.uniquePool(pool)
            let counts = (try? DatabaseManager.shared.playCountByTrack()) ?? []
            let tracks = StationBuilder.libraryRadio(
                pool: pool, playCounts: counts, excluding: [], limit: StationBuilder.stationSize
            )
            guard let self else { return }
            await MainActor.run { self.startBuiltStation(tracks, seedArtist: nil, context: Self.libraryRadioContext) }
        }
    }

    /// Crate Dig: underplayed tracks from albums the user already loves —
    /// the deep cuts streaming can't surface because you own the full albums.
    func playCrateDig() {
        guard !isBuildingStation else { return }
        isBuildingStation = true
        let pool = Library.shared.allTracks
        MidgarLog.info("Building crate dig from \(pool.count) library tracks", category: .playback)
        Task.detached { [weak self] in
            let pool = CleanLibrarySetting.uniquePool(pool)
            let counts = (try? DatabaseManager.shared.playCountByTrack()) ?? []
            let tracks = StationBuilder.crateDig(
                pool: pool, playCounts: counts, excluding: [], limit: StationBuilder.stationSize
            )
            guard let self else { return }
            await MainActor.run { self.startBuiltStation(tracks, seedArtist: nil, context: Self.crateDigContext) }
        }
    }

    static var libraryRadioContext: PlaybackContext {
        PlaybackContext(kind: .radio, id: "library", title: String(localized: "Library Radio"), subtitle: "")
    }

    static var crateDigContext: PlaybackContext {
        PlaybackContext(kind: .mix, id: "crate-dig", title: String(localized: "Crate Dig"), subtitle: "")
    }

    nonisolated private static let artistRadioPrefix = "artist:"

    nonisolated static func artistRadioContext(_ artist: String) -> PlaybackContext {
        PlaybackContext(
            kind: .radio, id: artistRadioPrefix + HomeKeys.fold(artist), title: String(localized: "\(artist) Radio"), subtitle: ""
        )
    }

    /// The artist whose radio a context `id` names, folded as the id keeps it, or nil for Library Radio.
    nonisolated static func radioArtist(ofContext id: String) -> String? {
        id.hasPrefix(artistRadioPrefix) ? String(id.dropFirst(artistRadioPrefix.count)) : nil
    }

    func startBuiltStation(_ tracks: [Track], seedArtist: String?, context: PlaybackContext? = nil) {
        isBuildingStation = false
        guard !tracks.isEmpty else {
            MidgarLog.notice("Station build produced no tracks (seed \(seedArtist ?? "library"))", category: .playback)
            return
        }
        MidgarLog.info("Starting station with \(tracks.count) tracks (seed \(seedArtist ?? "library"))", category: .playback)
        if PlayOnService.shared.playsElsewhere(tracks, startingAt: 0, offset: 0, context: context) {
            if let context { RecentContextStore.shared.record(context) }
            return
        }
        engine.play(tracks, startingAt: 0, stationSeed: seedArtist, context: context)
        if let context { RecentContextStore.shared.record(context) }
    }

    nonisolated static func continuationBatch(_ request: ContinuationRequest) async -> [Track] {
        let pool = CleanLibrarySetting.uniquePool(request.pool, preferring: request.queued)
        if let seedArtist = request.seedArtist {
            return await StationBuilder.artistStation(
                seedArtist: seedArtist, pool: pool, excluding: request.existing, limit: StationBuilder.continuationBatchSize
            )
        }
        if let seedTrack = request.seedTrack {
            return await StationBuilder.trackStation(
                seedTrack: seedTrack, pool: pool, excluding: request.existing, limit: StationBuilder.continuationBatchSize
            )
        }
        let counts = (try? DatabaseManager.shared.playCountByTrack()) ?? []
        return StationBuilder.libraryRadio(
            pool: pool, playCounts: counts, excluding: request.existing, limit: StationBuilder.continuationBatchSize
        )
    }
}
