import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// What the About the Artist card says: the person's history with the artist, what the library holds of them, and
/// who they are, as far as MusicBrainz and Wikipedia have answered.
nonisolated struct BehindTheSongArtist: Sendable, Equatable {
    let name: String
    let plays: Int
    let rank: Int?
    let firstYear: Int?
    let songs: Int
    let albums: Int
    let eyebrow: String?
    let lifeLine: String?
    let story: String?
    let mbid: String?
}

/// The library as it stood when a song began, handed to the reading off the main actor: copying the arrays costs
/// nothing until the library changes them.
nonisolated struct LibraryShelf: Sendable {
    let albums: [Album]
    let tracks: [Track]
    let roster: ArtistRoster
}

/// Everything Behind the Song under the player shows for the song playing, gathered off the main actor.
nonisolated struct BehindTheSongSnapshot: Sendable {
    let trackKey: String
    let title: String
    let artist: String
    let cards: [BehindTheSongCard]
    let listening: SongListening
    let songSeconds: Int64
    let credits: [CreditLine]
    let artistNotes: BehindTheSongArtist?
    let upNext: [Track]
    let upNextCount: Int
    let lyrics: Lyrics?
    let isLoved: Bool

    static func placeholder(for track: Track, upNext: [Track], upNextCount: Int, loved: Bool) -> BehindTheSongSnapshot {
        BehindTheSongSnapshot(
            trackKey: BehindTheSongSource.key(of: track),
            title: track.title,
            artist: track.artist,
            cards: BehindTheSong.cards(BehindTheSongInputs(hasLyrics: false, hasSoundPath: true, artist: track.artist, upNextCount: upNextCount)),
            listening: SongListening(),
            songSeconds: 0,
            credits: BehindTheSong.credits(BehindTheSongSource.creditFacts(for: track, album: nil, bytes: nil, server: nil)),
            artistNotes: nil,
            upNext: upNext,
            upNextCount: upNextCount,
            lyrics: nil,
            isLoved: loved
        )
    }
}

/// Gathers Behind the Song for the song playing whenever it changes, and the parts that can change under a song
/// (the queue, a love, an edit, the lyrics arriving) when they do. Reading is local and cheap; the artist's profile is
/// asked of MusicBrainz only once the notes have been looked at, so a song played and never opened costs nothing.
@MainActor
final class BehindTheSongSource {

    static let upNextShown = 4

    var onChange: ((BehindTheSongSnapshot?) -> Void)?
    private(set) var snapshot: BehindTheSongSnapshot?
    private var loadTask: Task<Void, Never>?
    private var profileTask: Task<Void, Never>?
    private var lyricsTask: Task<Void, Never>?
    private var isActive = false
    private var isRunning = false
    private var profileAskedFor: String?

    init() {
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(trackChanged), name: AudioPlayer.trackDidChange, object: nil)
        center.addObserver(self, selector: #selector(queueChanged), name: AudioPlayer.queueDidChange, object: nil)
        center.addObserver(self, selector: #selector(trackChanged), name: Library.tracksRevised, object: nil)
        center.addObserver(self, selector: #selector(lovedChanged), name: LovedTracksService.didChange, object: nil)
    }

    /// Starts reading for the song playing now and following it; the callback runs at once with what is known
    /// without waiting, and again as the history, the lyrics and the artist arrive.
    func start() {
        guard !isRunning else { return }
        isRunning = true
        reload()
    }

    /// The notes have come into view: from now on the artist's profile may be asked for over the network.
    func activate() {
        guard !isActive else { return }
        isActive = true
        askForProfileIfNeeded()
    }

    /// Stops following the song while nothing shows the notes; the next `start` reads afresh.
    func stop() {
        isRunning = false
        loadTask?.cancel()
        profileTask?.cancel()
        lyricsTask?.cancel()
    }

    @objc private func trackChanged() {
        guard isRunning else { return }
        reload()
    }

    @objc private func queueChanged() {
        guard isRunning else { return }
        guard let current = snapshot, let track = AudioPlayer.shared.currentTrack, Self.key(of: track) == current.trackKey else {
            reload()
            return
        }
        let queue = Self.upNext()
        publish(current.with(upNext: queue.tracks, count: queue.count))
    }

    @objc private func lovedChanged() {
        guard isRunning, let current = snapshot, let track = AudioPlayer.shared.currentTrack else { return }
        publish(current.with(loved: LovedTracksService.shared.isLoved(track: track)))
    }

    private func reload() {
        loadTask?.cancel()
        lyricsTask?.cancel()
        profileTask?.cancel()
        profileAskedFor = nil
        guard let track = AudioPlayer.shared.currentTrack else {
            snapshot = nil
            onChange?(nil)
            return
        }
        let queue = Self.upNext()
        let loved = LovedTracksService.shared.isLoved(track: track)
        if snapshot?.trackKey != Self.key(of: track) {
            publish(.placeholder(for: track, upNext: queue.tracks, upNextCount: queue.count, loved: loved))
        }
        let library = Library.shared
        let album = library.album(holding: track)
        let shelf = LibraryShelf(albums: library.albums, tracks: library.allTracks, roster: library.artistRoster)
        loadTask = Task { [weak self] in
            let read = await Self.read(track: track, album: album, shelf: shelf, upNextCount: queue.count)
            guard let self, !Task.isCancelled, AudioPlayer.shared.currentTrack.map(Self.key) == read.trackKey else { return }
            let current = self.snapshot
            self.publish(BehindTheSongSnapshot(
                trackKey: read.trackKey,
                title: track.title,
                artist: track.artist,
                cards: read.cards,
                listening: read.listening,
                songSeconds: read.listening.seconds(length: Int64(track.duration.rounded())),
                credits: read.credits,
                artistNotes: read.artist,
                upNext: current?.upNext ?? queue.tracks,
                upNextCount: current?.upNextCount ?? queue.count,
                lyrics: read.lyrics,
                isLoved: current?.isLoved ?? loved
            ))
            self.fetchLyricsIfMissing(for: track, album: album)
            self.askForProfileIfNeeded()
        }
    }

    private func publish(_ next: BehindTheSongSnapshot) {
        snapshot = next
        onChange?(next)
    }

    /// Asks for lyrics the database does not hold yet, the way the lyrics panel does, and redraws the cards when they
    /// arrive.
    private func fetchLyricsIfMissing(for track: Track, album: Album?) {
        guard snapshot?.lyrics == nil else { return }
        let key = Self.key(of: track)
        lyricsTask = Task { [weak self] in
            let outcome = await LyricsService.shared.fetchLyrics(
                track: track.title, artist: track.artist, album: track.albumTitle,
                fileURL: track.fileURL, duration: track.duration
            )
            guard case .found(let lyrics) = outcome, !lyrics.document.isEmpty, !lyrics.document.instrumental,
                  let self, !Task.isCancelled, let current = self.snapshot, current.trackKey == key else { return }
            self.publish(current.with(lyrics: lyrics))
        }
    }

    private func askForProfileIfNeeded() {
        guard isActive, let current = snapshot, let notes = current.artistNotes, notes.story == nil, notes.eyebrow == nil,
              profileAskedFor != current.trackKey, let track = AudioPlayer.shared.currentTrack,
              Self.key(of: track) == current.trackKey else { return }
        profileAskedFor = current.trackKey
        let records = Self.records(of: notes.name, in: Library.shared.albums)
        let key = current.trackKey
        profileTask = Task { [weak self] in
            let record = await ArtistProfileService.shared.profile(artist: notes.name, mbid: nil, records: records)
            guard record.outcome == .found, let self, !Task.isCancelled, let current = self.snapshot,
                  current.trackKey == key, let notes = current.artistNotes else { return }
            self.publish(current.with(artist: notes.with(profile: record)))
        }
    }

    private struct Read: Sendable {
        let trackKey: String
        let cards: [BehindTheSongCard]
        let listening: SongListening
        let credits: [CreditLine]
        let artist: BehindTheSongArtist?
        let lyrics: Lyrics?
    }

    @concurrent
    private static func read(track: Track, album: Album?, shelf: LibraryShelf, upNextCount: Int) async -> Read {
        let listening = (try? DatabaseManager.shared.songListening(title: track.title, artist: track.artist)) ?? SongListening()
        let artistListening = (try? DatabaseManager.shared.artistListening(artist: track.artist)) ?? ArtistListening()
        let lyrics = LyricsService.shared.cachedLyrics(track: track.title, artist: track.artist)
        let bytes = track.remoteSong == nil
            ? (try? FileManager.default.attributesOfItem(atPath: track.fileURL.path)[.size] as? NSNumber)?.int64Value
            : nil
        let server = track.remoteSong.flatMap { song in
            (try? DatabaseManager.shared.fetchRemoteServers())?.first { $0.id == song.serverID }?.name
        }
        let credits = BehindTheSong.credits(creditFacts(for: track, album: album, bytes: bytes, server: server))
        let artist = artistNotes(for: track.artist, listening: artistListening, shelf: shelf)
        let cards = BehindTheSong.cards(BehindTheSongInputs(
            hasLyrics: lyrics != nil, hasSoundPath: true, artist: track.artist, upNextCount: upNextCount
        ))
        return Read(trackKey: key(of: track), cards: cards, listening: listening, credits: credits, artist: artist, lyrics: lyrics)
    }

    nonisolated static func creditFacts(for track: Track, album: Album?, bytes: Int64?, server: String?) -> SongCreditFacts {
        let discs = album.map { Set($0.tracks.compactMap(\.discNumber)) } ?? []
        return SongCreditFacts(
            artist: track.artist,
            album: track.albumTitle,
            albumArtist: track.albumArtist,
            trackNumber: track.trackNumber,
            trackCount: album.map { album in album.tracks.count { ($0.discNumber ?? 1) == (track.discNumber ?? 1) } },
            discNumber: track.discNumber,
            discCount: discs.count > 1 ? discs.max() : nil,
            year: album?.year.flatMap { Int($0.prefix(4)) },
            genre: album?.genre,
            codec: track.codec,
            bitDepth: track.bitDepth,
            sampleRate: track.sampleRate,
            channels: track.channels,
            bytes: bytes,
            seconds: Int(track.duration.rounded()),
            server: server
        )
    }

    /// The artist card's facts from the library and the history; the profile on disk fills who they are without
    /// asking anyone.
    nonisolated private static func artistNotes(for name: String, listening: ArtistListening, shelf: LibraryShelf) -> BehindTheSongArtist? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let shown = shelf.roster.name(for: trimmed)
        let key = ArtistNames.key(trimmed)
        let albums = shelf.albums.filter { ArtistNames.key($0.artist) == key }
        let songs = shelf.tracks.count { ArtistNames.key($0.artist) == key }
        let first = listening.first.map { ArtistListening.localYear($0.timestamp, calendar: .current) }
        let notes = BehindTheSongArtist(
            name: shown, plays: listening.plays, rank: listening.rank, firstYear: first,
            songs: songs, albums: albums.count, eyebrow: nil, lifeLine: nil, story: nil, mbid: nil
        )
        guard let stored = ArtistProfileService.shared.stored(artist: shown, mbid: nil), stored.outcome == .found else {
            return notes
        }
        return notes.with(profile: stored)
    }

    nonisolated private static func records(of artist: String, in albums: [Album]) -> [String] {
        let key = ArtistNames.key(artist)
        return albums
            .filter { ArtistNames.key($0.artist) == key }
            .sorted { $0.tracks.count > $1.tracks.count }
            .map(\.title)
    }

    private static func upNext() -> (tracks: [Track], count: Int) {
        let player = AudioPlayer.shared
        let queue = player.queue
        let start = player.currentIndex + 1
        guard start < queue.count, start > 0 else { return ([], 0) }
        let rest = queue[start...]
        return (Array(rest.prefix(upNextShown)), rest.count)
    }

    nonisolated static func key(of track: Track) -> String {
        "\(track.fileURL.absoluteString)\u{0}\(track.title)\u{0}\(track.artist)"
    }
}

nonisolated extension BehindTheSongArtist {

    func with(profile record: ArtistProfileRecord) -> BehindTheSongArtist {
        BehindTheSongArtist(
            name: name, plays: plays, rank: rank, firstYear: firstYear, songs: songs, albums: albums,
            eyebrow: ArtistPageCopy.eyebrow(record.profile),
            lifeLine: ArtistPageCopy.lifeLine(record.profile),
            story: record.story?.text,
            mbid: record.profile?.mbid
        )
    }
}

nonisolated extension BehindTheSongSnapshot {

    func with(upNext: [Track], count: Int) -> BehindTheSongSnapshot {
        BehindTheSongSnapshot(
            trackKey: trackKey, title: title, artist: artist,
            cards: BehindTheSong.cards(BehindTheSongInputs(hasLyrics: lyrics != nil, hasSoundPath: true, artist: artist, upNextCount: count)),
            listening: listening, songSeconds: songSeconds, credits: credits, artistNotes: artistNotes,
            upNext: upNext, upNextCount: count, lyrics: lyrics, isLoved: isLoved
        )
    }

    func with(lyrics: Lyrics) -> BehindTheSongSnapshot {
        BehindTheSongSnapshot(
            trackKey: trackKey, title: title, artist: artist,
            cards: BehindTheSong.cards(BehindTheSongInputs(hasLyrics: true, hasSoundPath: true, artist: artist, upNextCount: upNextCount)),
            listening: listening, songSeconds: songSeconds, credits: credits, artistNotes: artistNotes,
            upNext: upNext, upNextCount: upNextCount, lyrics: lyrics, isLoved: isLoved
        )
    }

    func with(artist notes: BehindTheSongArtist) -> BehindTheSongSnapshot {
        BehindTheSongSnapshot(
            trackKey: trackKey, title: title, artist: artist, cards: cards, listening: listening,
            songSeconds: songSeconds, credits: credits, artistNotes: notes, upNext: upNext,
            upNextCount: upNextCount, lyrics: lyrics, isLoved: isLoved
        )
    }

    func with(loved: Bool) -> BehindTheSongSnapshot {
        BehindTheSongSnapshot(
            trackKey: trackKey, title: title, artist: artist, cards: cards, listening: listening,
            songSeconds: songSeconds, credits: credits, artistNotes: artistNotes, upNext: upNext,
            upNextCount: upNextCount, lyrics: lyrics, isLoved: loved
        )
    }
}
