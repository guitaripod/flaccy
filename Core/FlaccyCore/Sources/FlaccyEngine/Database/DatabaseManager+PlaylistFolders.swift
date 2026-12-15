import Foundation
import FlaccyCore
import GRDB

public enum PlaylistFolderError: Error, Equatable, Sendable {
    case emptyName
    case folderNotFound
    case playlistNotFound
}

extension DatabaseManager {

    /// Every playlist folder in the order the clients show them: position,
    /// then creation time, then id.
    public func fetchAllFolders() throws -> [PlaylistFolderRecord] {
        try dbQueue.read { db in
            try PlaylistFolderRecord
                .order(Column("position").asc, Column("createdAt").asc, Column("id").asc)
                .fetchAll(db)
        }
    }

    /// Creates a folder at the end of the folder order.
    @discardableResult
    public func createFolder(name: String) throws -> PlaylistFolderRecord {
        let cleaned = try Self.cleanedFolderName(name)
        return try dbQueue.write { db in
            let position = (try Int.fetchOne(db, sql: "SELECT COALESCE(MAX(position), -1) FROM playlistFolders") ?? -1) + 1
            return try PlaylistFolderRecord(name: cleaned, position: position, createdAt: Date())
                .insertAndFetch(db, as: PlaylistFolderRecord.self)
        }
    }

    public func renameFolder(id: Int64, name: String) throws {
        let cleaned = try Self.cleanedFolderName(name)
        try dbQueue.write { db in
            guard try PlaylistFolderRecord.fetchOne(db, id: id) != nil else {
                throw PlaylistFolderError.folderNotFound
            }
            try db.execute(sql: "UPDATE playlistFolders SET name = ? WHERE id = ?", arguments: [cleaned, id])
        }
    }

    /// Removes a folder and leaves every playlist it held alive and unfiled.
    public func deleteFolder(id: Int64) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE playlists SET folderId = NULL WHERE folderId = ?", arguments: [id])
            _ = try PlaylistFolderRecord.deleteOne(db, id: id)
        }
    }

    /// Files a playlist in a folder, or returns it to the root group for nil.
    public func movePlaylist(id: Int64, toFolder folderId: Int64?) throws {
        try dbQueue.write { db in
            guard try PlaylistRecord.fetchOne(db, id: id) != nil else {
                throw PlaylistFolderError.playlistNotFound
            }
            if let folderId, try PlaylistFolderRecord.fetchOne(db, id: folderId) == nil {
                throw PlaylistFolderError.folderNotFound
            }
            try db.execute(sql: "UPDATE playlists SET folderId = ? WHERE id = ?", arguments: [folderId, id])
        }
    }

    static func requireFolder(id: Int64, in db: Database) throws {
        guard try PlaylistFolderRecord.fetchOne(db, id: id) != nil else {
            throw PlaylistFolderError.folderNotFound
        }
    }

    private static func cleanedFolderName(_ name: String) throws -> String {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { throw PlaylistFolderError.emptyName }
        return cleaned
    }
}
