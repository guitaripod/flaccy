import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// What the library, its plays and the Wantlist say of the person, held against the catalogue off the main thread. None of
/// it leaves the device.
nonisolated struct DiscoverListening: Sendable {

    /// How far back a play counts as one of late, in seconds.
    private static let ofLate: TimeInterval = 90 * 24 * 60 * 60

    let albums: [DiscoverLibrary.Shelved]
    let dismissed: Set<String>

    /// The library as it stands now, without the free sample album: that says nothing of the person.
    @MainActor
    init(library: LibraryProviding, dismissed: Set<String>) {
        let sampleNames = SampleMusicService.sampleFileNames
        albums = library.albums.compactMap { album in
            guard let first = album.tracks.first, !SampleMusicService.isSample(first.fileURL, among: sampleNames) else { return nil }
            return DiscoverLibrary.Shelved(title: album.title, artist: album.artist, year: album.year, songs: album.tracks.count)
        }
        self.dismissed = dismissed
    }

    @concurrent
    func person(in world: Discover.World, database: DatabaseManager = .shared, now: Date = Date()) async -> Discover.Person {
        let plays = (try? database.playsByCredit(since: now.addingTimeInterval(-Self.ofLate))) ?? []
        let known = DiscoverLibrary.known(albums: albums, plays: plays, wanted: wanted(in: world, database), held: held(in: world, database), dismissed: dismissed)
        return Discover.Person(world, known)
    }

    /// The albums the person put on the Wantlist themselves. What Flaccy suggests there stays free to be offered here.
    private func wanted(in world: Discover.World, _ database: DatabaseManager) -> Set<String> {
        let rows = (try? database.fetchWantlist(states: [WantlistState.wanted.rawValue])) ?? []
        return ids(of: rows.filter { $0.kind == WantlistKind.album.rawValue && $0.source == WantlistSource.manual.rawValue }, in: world)
    }

    /// The albums they said they own elsewhere.
    private func held(in world: Discover.World, _ database: DatabaseManager) -> Set<String> {
        ids(of: (try? database.fetchHeldAlbums()) ?? [], in: world)
    }

    private func ids(of rows: [WantlistRecord], in world: Discover.World) -> Set<String> {
        Set(rows.compactMap { row in DiscoverLibrary.find(world, title: row.title, credit: row.artist).map { world.album($0).id } })
    }

    /// The library's own copy of the album at `place`, the fullest when it has several.
    @MainActor
    static func shelved(_ place: Int, in world: Discover.World, library: LibraryProviding) -> Album? {
        library.albums.filter { album in
            DiscoverLibrary.names(world, place, title: album.title, credit: album.artist, year: album.year.flatMap { Int($0.prefix(4)) } ?? 0)
        }.max { $0.tracks.count < $1.tracks.count }
    }
}
