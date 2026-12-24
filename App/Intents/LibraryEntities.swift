#if !LEGACY_MAC_HANDOFF
import AppIntents
import Foundation

/// An album as Shortcuts and Siri name it, keyed by the `title|artist` id Home and Search already key albums by.
nonisolated struct AlbumEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Album")
    static let defaultQuery = AlbumEntityQuery()

    let id: String
    let title: String
    let artist: String

    /// `id` stays the one a shortcut was saved with, so an album saved under an older name keeps its place in it.
    init(album: Album, id: String? = nil) {
        self.id = id ?? album.id
        title = album.title
        artist = album.artist
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(artist)", image: .init(systemName: "square.stack"))
    }
}

nonisolated struct AlbumEntityQuery: EntityStringQuery {
    static let limit = 50

    func entities(for identifiers: [String]) async throws -> [AlbumEntity] {
        let albums = await IntentLibrary.albums()
        return await IntentLibrary.offMain {
            identifiers.compactMap { id in AlbumLookup.album(identifiedBy: id, in: albums).map { AlbumEntity(album: $0, id: id) } }
        }
    }

    func entities(matching string: String) async throws -> [AlbumEntity] {
        let albums = await Self.all()
        return await IntentLibrary.offMain { Array(Self.found(string, in: albums).prefix(Self.limit)) }
    }

    /// The albums a spoken or typed name finds, the best answers first.
    static func found(_ name: String, in albums: [AlbumEntity]) -> [AlbumEntity] {
        let query = LibrarySearch.Query(name)
        return LibrarySearch.bestFirst(albums) { query.rank(name: $0.title, other: [$0.artist]) }
    }

    func suggestedEntities() async throws -> [AlbumEntity] {
        Array(await Self.all().prefix(Self.limit))
    }

    private static func all() async -> [AlbumEntity] {
        let albums = await IntentLibrary.albums()
        return await IntentLibrary.offMain {
            albums.map { AlbumEntity(album: $0) }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }
}

/// An artist under the name the library lists them by, keyed by that name folded as Home's stations fold it.
nonisolated struct ArtistEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Artist")
    static let defaultQuery = ArtistEntityQuery()

    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: .init(systemName: "music.mic"))
    }

    /// The songs credited to the artist or performed by them, guests or not.
    static func tracks(by id: String, in pool: [Track]) -> [Track] {
        let key = ArtistNames.key(id)
        return pool.filter { ArtistNames.key($0.artist) == key || ArtistNames.key($0.credit) == key }
    }

    /// Every artist a song is credited to, each once.
    static func all(in pool: [Track], roster: ArtistRoster) -> [ArtistEntity] {
        let names = Set(Set(pool.map(\.credit)).map(roster.name(for:)))
        return names
            .map { ArtistEntity(id: HomeKeys.fold($0), name: $0) }
            .filter { !$0.id.isEmpty }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

nonisolated struct ArtistEntityQuery: EntityStringQuery {
    static let limit = 50

    func entities(for identifiers: [String]) async throws -> [ArtistEntity] {
        let roster = await IntentLibrary.roster()
        return identifiers.compactMap { id in roster.listedName(for: id).map { ArtistEntity(id: id, name: $0) } }
    }

    func entities(matching string: String) async throws -> [ArtistEntity] {
        let artists = await Self.all()
        return await IntentLibrary.offMain { Array(Self.found(string, in: artists).prefix(Self.limit)) }
    }

    /// The artists a spoken or typed name finds, the best answers first: Siri
    /// hears "AC DC" and "Simon and Garfunkel".
    static func found(_ name: String, in artists: [ArtistEntity]) -> [ArtistEntity] {
        let query = LibrarySearch.Query(name)
        return LibrarySearch.bestFirst(artists) { query.rank(name: $0.name) }
    }

    func suggestedEntities() async throws -> [ArtistEntity] {
        Array(await Self.all().prefix(Self.limit))
    }

    private static func all() async -> [ArtistEntity] {
        let (pool, roster) = (await IntentLibrary.tracks(), await IntentLibrary.roster())
        return await IntentLibrary.offMain { ArtistEntity.all(in: pool, roster: roster) }
    }
}

/// One of the person's playlists, keyed by its database row.
nonisolated struct PlaylistEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Playlist")
    static let defaultQuery = PlaylistEntityQuery()

    let id: Int
    let name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: .init(systemName: "music.note.list"))
    }

    var context: PlaybackContext {
        PlaybackContext(kind: .playlist, id: String(id), title: name, subtitle: "")
    }
}

nonisolated struct PlaylistEntityQuery: EntityStringQuery {

    func entities(for identifiers: [Int]) async throws -> [PlaylistEntity] {
        let byID = Dictionary(await Self.all().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return identifiers.compactMap { byID[$0] }
    }

    func entities(matching string: String) async throws -> [PlaylistEntity] {
        let query = LibrarySearch.Query(string)
        return LibrarySearch.bestFirst(await Self.all()) { query.rank(name: $0.name) }
    }

    func suggestedEntities() async throws -> [PlaylistEntity] {
        await Self.all()
    }

    static func all() async -> [PlaylistEntity] {
        guard await LibraryGate.shared.open() else { return [] }
        let records = (try? DatabaseManager.shared.fetchAllPlaylists()) ?? []
        return records.compactMap { record in
            record.id.map { PlaylistEntity(id: Int($0), name: record.name) }
        }
    }
}

/// The mixes Home builds from the person's own listening, by the ids Home gives them.
nonisolated enum FlaccyMix: String, AppEnum, CaseIterable {
    case heavyRotation = "heavy-rotation"
    case crateDig = "crate-dig"
    case onRepeat = "on-repeat"
    case rediscover
    case tonightsSpin = "tonights-spin"
    case libraryRadio = "library-radio"

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Mix")

    static let caseDisplayRepresentations: [FlaccyMix: DisplayRepresentation] = [
        .heavyRotation: DisplayRepresentation(title: "Heavy Rotation", image: .init(systemName: "flame.fill")),
        .crateDig: DisplayRepresentation(title: "Crate Dig", image: .init(systemName: "opticaldisc.fill")),
        .onRepeat: DisplayRepresentation(title: "On Repeat", image: .init(systemName: "repeat")),
        .rediscover: DisplayRepresentation(title: "Rediscover", image: .init(systemName: "clock.arrow.circlepath")),
        .tonightsSpin: DisplayRepresentation(title: "Tonight's Spin", image: .init(systemName: "record.circle")),
        .libraryRadio: DisplayRepresentation(title: "Library Radio", image: .init(systemName: "dot.radiowaves.left.and.right")),
    ]
}

/// The sleep timer lengths the Now Playing menu offers, plus turning it off.
nonisolated enum SleepTimerLength: String, AppEnum {
    case fifteen
    case thirty
    case fortyFive
    case sixty
    case endOfTrack
    case off

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Sleep Timer")

    static let caseDisplayRepresentations: [SleepTimerLength: DisplayRepresentation] = [
        .fifteen: "15 minutes",
        .thirty: "30 minutes",
        .fortyFive: "45 minutes",
        .sixty: "60 minutes",
        .endOfTrack: "End of Track",
        .off: "Off",
    ]

    var minutes: Int? {
        switch self {
        case .fifteen: 15
        case .thirty: 30
        case .fortyFive: 45
        case .sixty: 60
        case .endOfTrack, .off: nil
        }
    }
}
#endif
