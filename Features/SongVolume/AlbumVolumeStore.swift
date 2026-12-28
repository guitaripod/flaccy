import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// Each album's own volume as the app uses it: read from the library database, laid over the files of the album's songs
/// for the equalizer's taps, and moved along when Get Info renames the album. It adds to each song's own volume. Mirrors
/// `linux/src/album_volume.rs`.
@MainActor
final class AlbumVolumeStore {

    static let shared = AlbumVolumeStore()

    typealias Adjusted = (album: Album, tenths: Int)

    /// An album with a volume of its own whose songs are about to change their details.
    struct Moving {
        let album: Album
        let tenths: Int
    }

    private var levels: [String: Int] = [:]
    private var adjusted: [Adjusted] = []
    private var tenthsByFile: [URL: Int] = [:]
    private var laying: Task<Void, Never>?
    private var hasLoaded = false

    private init() {
        NotificationCenter.default.addObserver(forName: Library.didUpdateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AlbumVolumeStore.shared.libraryChanged() }
        }
    }

    /// The album's own volume in tenths of a decibel; 0 when the person never set one.
    func level(for album: Album) -> Int {
        loadIfNeeded()
        guard !levels.isEmpty else { return 0 }
        return Self.key(of: album).flatMap { levels[$0] } ?? 0
    }

    /// The volume of the album `track` is on. While the albums are still being matched the song's own is looked up.
    func level(for track: Track) -> Int {
        loadIfNeeded()
        guard !levels.isEmpty else { return 0 }
        guard laying != nil else { return tenthsByFile[track.fileURL] ?? 0 }
        return Library.shared.album(holding: track).map(level(for:)) ?? 0
    }

    /// The albums of the library that have a volume of their own, by title.
    func adjustedAlbums() -> [Adjusted] {
        loadIfNeeded()
        return adjusted
    }

    /// Plays the album at `tenths` without saving it, while a control is still moving.
    func preview(_ tenths: Int, for album: Album) {
        let files = Set(album.tracks.map(\.fileURL))
        EqualizerEngine.shared.setAlbumGain { files.contains($0) ? SongGain.clamped(tenths) : nil }
    }

    /// Saves an album's own volume: the sound changes at once, the library keeps it and every Flaccy that syncs with the
    /// same Flaccy Server follows. Answers the level in force.
    @discardableResult
    func set(_ tenths: Int, for album: Album) throws -> Int {
        loadIfNeeded()
        guard let key = Self.key(of: album) else { return 0 }
        do {
            let level = try DatabaseManager.shared.setAlbumGain(title: album.title, artist: album.artist, tenths: tenths)
            levels[key] = level == 0 ? nil : level
            preview(level, for: album)
            place(level, on: album)
            MidgarLog.info("Album volume \(SongGain.label(level, locale: Locale(identifier: "en_US"))) for \(album.title) — \(album.artist)", category: .playback)
            NotificationCenter.default.post(name: SongVolumeStore.didChange, object: self)
            layOverSongs()
            return level
        } catch {
            preview(levels[key] ?? 0, for: album)
            MidgarLog.error("Album volume save failed for \(album.title): \(error.localizedDescription)", category: .database)
            throw error
        }
    }

    /// Reads every level again, after Flaccy Server brought new ones, and moves the songs already queued to them.
    func reload() {
        hasLoaded = true
        readLevels()
        layOverSongs()
    }

    /// The albums with a volume that hold any of `files`, taken before their songs' details change.
    func moving(files: Set<URL>) async -> [Moving] {
        loadIfNeeded()
        await laying?.value
        return adjusted
            .filter { $0.album.tracks.contains { files.contains($0.fileURL) } }
            .map { Moving(album: $0.album, tenths: $0.tenths) }
    }

    /// Gives an album that was renamed the volume it had, unless its new name already has one. An album that still
    /// answers to its old name keeps it.
    func carry(_ moving: [Moving]) async {
        guard !moving.isEmpty else { return }
        let albums = Library.shared.albums
        let standing = await Task.detached(priority: .userInitiated) { Set(albums.compactMap(Self.key(of:))) }.value
        for moved in moving {
            guard let old = Self.key(of: moved.album), !standing.contains(old),
                  let album = TrackInfoService.album(holdingMostOf: moved.album.tracks)
            else { continue }
            do {
                if level(for: album) == 0 { try set(moved.tenths, for: album) }
                try DatabaseManager.shared.setAlbumGain(title: moved.album.title, artist: moved.album.artist, tenths: 0)
                levels[old] = nil
            } catch {
                MidgarLog.error("Album volume could not follow \(moved.album.title) to its new name: \(error.localizedDescription)", category: .database)
            }
        }
        layOverSongs()
    }

    private nonisolated static func key(of album: Album) -> String? {
        try? ServerSongIdentity.albumGainKey(title: album.title, artist: album.artist)
    }

    private func loadIfNeeded() {
        guard !hasLoaded else { return }
        reload()
    }

    private func readLevels() {
        do {
            levels = try DatabaseManager.shared.albumGains()
        } catch {
            MidgarLog.error("Album volumes could not be read: \(error.localizedDescription)", category: .database)
        }
    }

    private func libraryChanged() {
        guard hasLoaded else { return loadIfNeeded() }
        guard !levels.isEmpty else { return }
        layOverSongs()
    }

    /// Puts one album's level in the lists at once, ahead of the pass over the whole library.
    private func place(_ tenths: Int, on album: Album) {
        adjusted.removeAll { $0.album.id == album.id }
        if tenths != 0 { adjusted = Self.sorted(adjusted + [(album, tenths)]) }
        for track in album.tracks { tenthsByFile[track.fileURL] = tenths == 0 ? nil : tenths }
    }

    /// Matches the levels to the library's albums away from the main thread, since every album's name has to be folded,
    /// then moves the songs already queued to them.
    private func layOverSongs() {
        laying?.cancel()
        let levels = levels
        let albums = levels.isEmpty ? [] : Library.shared.albums
        laying = Task {
            let found = await Task.detached(priority: .userInitiated) {
                Self.sorted(albums.compactMap { album in Self.key(of: album).flatMap { levels[$0] }.map { (album, $0) } })
            }.value
            guard !Task.isCancelled else { return }
            adjusted = found
            tenthsByFile = found.reduce(into: [:]) { files, entry in
                for track in entry.album.tracks { files[track.fileURL] = entry.tenths }
            }
            laying = nil
            EqualizerEngine.shared.setAlbumGain { [tenthsByFile] in tenthsByFile[$0] ?? 0 }
            NotificationCenter.default.post(name: SongVolumeStore.didChange, object: self)
        }
    }

    private nonisolated static func sorted(_ albums: [Adjusted]) -> [Adjusted] {
        albums.sorted { $0.album.title.localizedStandardCompare($1.album.title) == .orderedAscending }
    }
}
