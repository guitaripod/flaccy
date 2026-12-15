import FlaccyCore
import Foundation
import XCTest

final class PlaylistFoldersTests: XCTestCase {

    private func date(_ seconds: TimeInterval) -> Date {
        Date(timeIntervalSince1970: seconds)
    }

    private func folder(_ id: Int64, _ name: String, position: Int, createdAt: TimeInterval) -> PlaylistFolders.Folder {
        PlaylistFolders.Folder(id: id, name: name, position: position, createdAt: date(createdAt))
    }

    private func playlist(_ id: Int64, folder: Int64? = nil, createdAt: TimeInterval) -> PlaylistFolders.Playlist {
        PlaylistFolders.Playlist(id: id, folderId: folder, createdAt: date(createdAt))
    }

    func testFoldersOrderByPositionThenCreatedAtThenId() {
        let folders = [
            folder(4, "Late", position: 2, createdAt: 10),
            folder(3, "Same Position Later", position: 1, createdAt: 20),
            folder(2, "Same Position Earlier", position: 1, createdAt: 5),
            folder(1, "Tie", position: 1, createdAt: 5),
            folder(5, "First", position: 0, createdAt: 99),
        ]
        XCTAssertEqual(
            PlaylistFolders.orderedFolders(folders).map(\.id),
            [5, 1, 2, 3, 4]
        )
    }

    func testGroupsKeepNewestFirstAndUnknownFoldersInRoot() {
        let folders = [folder(10, "Road", position: 0, createdAt: 1), folder(20, "Gym", position: 1, createdAt: 2)]
        let playlists = [
            playlist(1, createdAt: 100),
            playlist(2, folder: 10, createdAt: 30),
            playlist(3, folder: 20, createdAt: 80),
            playlist(4, folder: 99, createdAt: 50),
            playlist(5, folder: 10, createdAt: 60),
            playlist(6, createdAt: 50),
        ]
        let groups = PlaylistFolders.groups(folders: folders, playlists: playlists)
        XCTAssertEqual(groups.map { $0.folder?.id }, [nil, 10, 20])
        XCTAssertEqual(groups[0].playlistIds, [1, 6, 4])
        XCTAssertEqual(groups[1].playlistIds, [5, 2])
        XCTAssertEqual(groups[2].playlistIds, [3])
    }

    func testSmartPlaylistsStayAboveUnfiledInRootOnly() {
        let folders = [folder(10, "Road", position: 0, createdAt: 1)]
        let playlists = [playlist(1, createdAt: 100), playlist(2, folder: 10, createdAt: 10)]
        let groups = PlaylistFolders.groups(folders: folders, playlists: playlists, smartPlaylistIds: [7, 8])
        XCTAssertEqual(groups[0].smartPlaylistIds, [7, 8])
        XCTAssertEqual(groups[0].playlistIds, [1])
        XCTAssertEqual(groups[1].smartPlaylistIds, [])
        XCTAssertEqual(groups[1].playlistIds, [2])
    }

    func testEmptyFoldersStillHaveAGroupWithNoPlaylists() {
        let folders = [folder(10, "Empty", position: 0, createdAt: 1)]
        let groups = PlaylistFolders.groups(folders: folders, playlists: [])
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].folder, nil)
        XCTAssertEqual(groups[0].playlistIds, [])
        XCTAssertEqual(groups[1].folder?.id, 10)
        XCTAssertEqual(groups[1].playlistIds, [])
    }

    func testEqualTimestampsBreakTiesByIdDescending() {
        let playlists = [playlist(1, createdAt: 5), playlist(3, createdAt: 5), playlist(2, createdAt: 5)]
        let groups = PlaylistFolders.groups(folders: [], playlists: playlists)
        XCTAssertEqual(groups[0].playlistIds, [3, 2, 1])
    }
}
