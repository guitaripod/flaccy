import Foundation
import MidgarCore
import FlaccyCore
import GRDB

extension DatabaseManager {

    public static func migrator() -> DatabaseMigrator {
        var migrator = DatabaseMigrator()

        migrator.registerMigration("v1") { db in
            try db.create(table: "tracks") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("fileURL", .text).notNull().unique()
                t.column("title", .text).notNull()
                t.column("artist", .text).notNull()
                t.column("albumTitle", .text).notNull()
                t.column("trackNumber", .integer).notNull()
                t.column("duration", .double).notNull()
                t.column("artworkData", .blob)
                t.column("lastFMArtworkURL", .text)
                t.column("musicBrainzID", .text)
                t.column("albumMusicBrainzID", .text)
                t.column("dateAdded", .datetime).notNull()
                t.column("lastPlayed", .datetime)
                t.column("playCount", .integer).notNull().defaults(to: 0)
            }
            try db.create(index: "tracks_on_artist", on: "tracks", columns: ["artist"])
            try db.create(index: "tracks_on_albumTitle_artist", on: "tracks", columns: ["albumTitle", "artist"])

            try db.create(table: "artists") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("name", .text).notNull().unique()
                t.column("bio", .text)
                t.column("imageURL", .text)
                t.column("musicBrainzID", .text)
                t.column("lastFetched", .datetime)
            }

            try db.create(table: "albumInfo") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("title", .text).notNull()
                t.column("artist", .text).notNull()
                t.column("coverArtURL", .text)
                t.column("coverArtData", .blob)
                t.column("musicBrainzID", .text)
                t.column("year", .text)
                t.column("genre", .text)
                t.column("lastFetched", .datetime)
                t.uniqueKey(["title", "artist"])
            }
            try db.create(index: "albumInfo_on_artist", on: "albumInfo", columns: ["artist"])

            try db.create(table: "scrobbles") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("trackTitle", .text).notNull()
                t.column("artist", .text).notNull()
                t.column("albumTitle", .text).notNull()
                t.column("timestamp", .datetime).notNull()
                t.column("duration", .integer).notNull()
                t.column("submitted", .boolean).notNull().defaults(to: false)
            }
            try db.create(index: "scrobbles_on_submitted", on: "scrobbles", columns: ["submitted"])
        }

        migrator.registerMigration("v2") { db in
            try db.alter(table: "tracks") { t in
                t.add(column: "aiAnalyzed", .boolean).notNull().defaults(to: false)
            }
        }

        migrator.registerMigration("v3") { db in
            try db.create(table: "playlists") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("name", .text).notNull()
                t.column("createdAt", .datetime).notNull()
            }

            try db.create(table: "playlistTracks") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("playlistId", .integer).notNull().references("playlists", onDelete: .cascade)
                t.column("trackFileURL", .text).notNull()
                t.column("position", .integer).notNull()
            }
            try db.create(index: "playlistTracks_on_playlistId", on: "playlistTracks", columns: ["playlistId"])
        }

        migrator.registerMigration("v4") { db in
            try db.create(table: "lyrics") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("trackTitle", .text).notNull()
                t.column("artist", .text).notNull()
                t.column("syncedLyrics", .text)
                t.column("plainLyrics", .text)
                t.column("instrumental", .boolean).notNull().defaults(to: false)
                t.uniqueKey(["trackTitle", "artist"])
            }
        }

        migrator.registerMigration("v5") { db in
            try db.alter(table: "tracks") { t in
                t.add(column: "analysisAttemptedAt", .datetime)
            }

            try db.execute(sql: """
                INSERT INTO albumInfo (title, artist, coverArtData)
                SELECT albumTitle, artist, artworkData FROM tracks
                WHERE artworkData IS NOT NULL AND albumTitle <> ''
                GROUP BY albumTitle, artist
                ON CONFLICT(title, artist) DO UPDATE SET coverArtData = excluded.coverArtData
                WHERE albumInfo.coverArtData IS NULL
            """)
            try db.execute(sql: "UPDATE tracks SET artworkData = NULL WHERE artworkData IS NOT NULL AND albumTitle <> ''")

            try db.execute(sql: "DELETE FROM playlistTracks WHERE trackFileURL NOT IN (SELECT fileURL FROM tracks)")
        }

        migrator.registerMigration("v6") { db in
            try db.alter(table: "tracks") { t in
                t.add(column: "codec", .text)
                t.add(column: "bitDepth", .integer)
                t.add(column: "sampleRate", .integer)
                t.add(column: "channels", .integer)
                t.add(column: "loved", .boolean).notNull().defaults(to: false)
                t.add(column: "lovedPendingOp", .text)
            }
            try db.create(index: "tracks_on_loved", on: "tracks", columns: ["loved"])

            try db.create(table: "weeklyChartCache") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("chartType", .text).notNull()
                t.column("fromUts", .integer).notNull()
                t.column("toUts", .integer).notNull()
                t.column("name", .text).notNull()
                t.column("artist", .text)
                t.column("playCount", .integer).notNull().defaults(to: 0)
                t.column("rank", .integer).notNull().defaults(to: 0)
            }
            try db.create(index: "weeklyChartCache_on_type_range", on: "weeklyChartCache", columns: ["chartType", "fromUts", "toUts"])

            try db.create(table: "similarArtistCache") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("artist", .text).notNull()
                t.column("similarName", .text).notNull()
                t.column("match", .double).notNull().defaults(to: 0)
                t.column("fetchedAt", .datetime).notNull()
                t.uniqueKey(["artist", "similarName"])
            }
        }

        migrator.registerMigration("v7") { db in
            try db.create(table: "wantlist") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("normKey", .text).notNull().unique()
                t.column("kind", .text).notNull()
                t.column("title", .text).notNull()
                t.column("artist", .text).notNull()
                t.column("imageURL", .text)
                t.column("state", .text).notNull()
                t.column("source", .text).notNull()
                t.column("score", .double).notNull().defaults(to: 0)
                t.column("reason", .text).notNull().defaults(to: "")
                t.column("playCount", .integer).notNull().defaults(to: 0)
                t.column("addedAt", .datetime).notNull()
                t.column("resolvedAt", .datetime)
                t.column("acknowledged", .boolean).notNull().defaults(to: false)
            }
            try db.create(index: "wantlist_on_state", on: "wantlist", columns: ["state"])

            try db.create(table: "newReleaseCache") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("artist", .text).notNull()
                t.column("albumTitle", .text).notNull()
                t.column("releaseDate", .datetime).notNull()
                t.column("imageURL", .text)
                t.column("storeURL", .text)
                t.column("fetchedAt", .datetime).notNull()
                t.uniqueKey(["artist", "albumTitle"])
            }
        }

        migrator.registerMigration("v8") { db in
            try db.drop(index: "scrobbles_on_submitted")
            try db.create(index: "scrobbles_on_submitted_timestamp", on: "scrobbles", columns: ["submitted", "timestamp"])
            try db.create(index: "scrobbles_on_timestamp", on: "scrobbles", columns: ["timestamp"])
        }

        migrator.registerMigration("v9") { db in
            try db.alter(table: "lyrics") { t in
                t.add(column: "fetchedAt", .datetime)
            }
        }

        migrator.registerMigration("v10") { db in
            try db.create(table: "enrichmentState", options: [.withoutRowID]) { t in
                t.column("scope", .text).notNull()
                t.column("key", .text).notNull()
                t.column("version", .integer).notNull().defaults(to: 0)
                t.column("status", .integer).notNull().defaults(to: 0)
                t.column("fields", .integer).notNull().defaults(to: 0)
                t.column("attempts", .integer).notNull().defaults(to: 0)
                t.column("lastAttemptAt", .datetime)
                t.column("nextEligibleAt", .datetime)
                t.column("lastFailure", .text)
                t.primaryKey(["scope", "key"])
            }
            try db.create(
                index: "enrichmentState_on_due", on: "enrichmentState",
                columns: ["scope", "status", "nextEligibleAt"]
            )

            try db.create(table: "libraryDebut") { t in
                t.column("id", .integer).primaryKey().check { $0 == 1 }
                t.column("completedAt", .datetime).notNull()
                t.column("summaryJSON", .text).notNull()
            }

            try db.execute(sql: """
                INSERT INTO albumInfo (title, artist, coverArtData)
                SELECT albumTitle, artist, artworkData FROM tracks
                WHERE artworkData IS NOT NULL AND albumTitle <> ''
                GROUP BY albumTitle, artist
                ON CONFLICT(title, artist) DO UPDATE SET coverArtData = excluded.coverArtData
                WHERE albumInfo.coverArtData IS NULL
                """)
            try db.execute(sql: """
                UPDATE tracks SET artworkData = NULL
                WHERE artworkData IS NOT NULL AND albumTitle <> ''
                """)

            try db.execute(sql: """
                INSERT OR IGNORE INTO enrichmentState
                    (scope, key, version, status, fields, attempts, lastAttemptAt, nextEligibleAt, lastFailure)
                SELECT 'album',
                       flaccy_norm(title) || char(31) || flaccy_norm(artist),
                       0,
                       CASE WHEN coverArtData IS NOT NULL AND year IS NOT NULL THEN 1 ELSE 0 END,
                         (CASE WHEN coverArtData  IS NOT NULL THEN 1  ELSE 0 END)
                       + (CASE WHEN year          IS NOT NULL THEN 2  ELSE 0 END)
                       + (CASE WHEN genre         IS NOT NULL THEN 4  ELSE 0 END)
                       + (CASE WHEN musicBrainzID IS NOT NULL THEN 8  ELSE 0 END),
                       0, lastFetched, NULL, NULL
                FROM albumInfo
                """)

            try db.execute(sql: """
                INSERT OR IGNORE INTO enrichmentState
                    (scope, key, version, status, fields, attempts)
                SELECT 'artist',
                       flaccy_norm(name),
                       0,
                       CASE WHEN imageURL IS NOT NULL THEN 1 ELSE 0 END,
                         (CASE WHEN bio      IS NOT NULL THEN 16 ELSE 0 END)
                       + (CASE WHEN imageURL IS NOT NULL THEN 32 ELSE 0 END),
                       0
                FROM artists
                """)

            try db.execute(sql: """
                INSERT OR IGNORE INTO enrichmentState
                    (scope, key, version, status, fields, attempts)
                SELECT 'aiBatch',
                       flaccy_norm(rtrim(rtrim(fileURL, replace(fileURL, '/', '')), '/')),
                       0, 1, 64, 0
                FROM tracks
                WHERE aiAnalyzed = 1
                GROUP BY 2
                """)
        }

        migrator.registerMigration("v11") { db in
            try db.alter(table: "tracks") { t in
                t.add(column: "albumArtist", .text)
            }
        }

        migrator.registerMigration("v12") { db in
            try db.alter(table: "albumInfo") { t in
                t.add(column: "customCoverData", .blob)
            }
        }

        migrator.registerMigration("v13") { db in
            try db.alter(table: "playlists") { t in
                t.add(column: "customCoverData", .blob)
            }
        }

        migrator.registerMigration("v14") { db in
            try db.alter(table: "lyrics") { t in
                t.add(column: "lyricsfile", .text)
                t.add(column: "offsetMs", .integer).notNull().defaults(to: 0)
                t.add(column: "revision", .integer).notNull().defaults(to: 0)
            }
        }

        migrator.registerMigration("v15") { db in
            try db.alter(table: "tracks") { t in
                t.add(column: "fileSize", .integer)
                t.add(column: "fileModifiedMs", .integer)
                t.add(column: "audioFingerprint", .text)
                t.add(column: "revision", .integer).notNull().defaults(to: 1)
                t.add(column: "revisedAt", .datetime)
            }
            try db.create(table: "previousVersions") { t in
                t.column("trackFileURL", .text).primaryKey()
                t.column("storedPath", .text).notNull()
                t.column("movedAt", .datetime).notNull()
            }
        }

        migrator.registerMigration("v16") { db in
            try db.create(table: "remoteServers") { t in
                t.column("id", .text).primaryKey()
                t.column("name", .text).notNull()
                t.column("baseURL", .text).notNull()
                t.column("username", .text).notNull().defaults(to: "")
                t.column("authKind", .text).notNull()
                t.column("serverType", .text)
                t.column("serverVersion", .text)
                t.column("extensions", .text).notNull().defaults(to: "[]")
                t.column("addedAt", .datetime).notNull()
                t.column("lastSyncedAt", .datetime)
            }
            try db.alter(table: "tracks") { t in
                t.add(column: "remoteServer", .text)
                t.add(column: "remoteSuffix", .text)
                t.add(column: "remoteSize", .integer)
                t.add(column: "remoteCoverArt", .text)
                t.add(column: "remoteAlbumId", .text)
                t.add(column: "pinned", .integer).notNull().defaults(to: 0)
            }
            try db.create(index: "tracks_on_remoteServer", on: "tracks", columns: ["remoteServer"])
        }

        migrator.registerMigration("v17") { db in
            try db.alter(table: "scrobbles") { t in
                t.add(column: "titleKey", .text).notNull().defaults(to: "")
                t.add(column: "artistKey", .text).notNull().defaults(to: "")
                t.add(column: "albumKey", .text).notNull().defaults(to: "")
            }
            try db.create(table: "listenSync") { t in
                t.column("account", .text).primaryKey()
                t.column("state", .text).notNull()
            }
        }

        migrator.registerMigration("v18") { db in
            try db.create(
                index: "albumInfo_on_title_artist_details",
                on: "albumInfo",
                columns: ["title", "artist", "coverArtURL", "musicBrainzID", "year", "genre", "lastFetched"]
            )
        }

        migrator.registerMigration("v19") { db in
            try ServerSyncSchema.create(db)
        }

        migrator.registerMigration("v20") { db in
            try ServerSyncSchema.refreshPlayIndexes(db)
            try ServerSyncSchema.createPendingKeys(db)
        }

        migrator.registerMigration("v21") { db in
            try db.create(table: "songGains", options: [.withoutRowID]) { t in
                t.column("songKey", .text).primaryKey()
                t.column("tenths", .integer).notNull()
            }
        }

        migrator.registerMigration("v22") { db in
            try db.create(table: "lyricMeanings", options: [.withoutRowID]) { t in
                t.column("trackTitle", .text).notNull()
                t.column("artist", .text).notNull()
                t.column("scope", .text).notNull()
                t.column("language", .text).notNull()
                t.column("body", .text).notNull()
                t.column("fetchedAt", .datetime).notNull()
                t.primaryKey(["trackTitle", "artist", "scope", "language"])
            }
        }

        migrator.registerMigration("v23") { db in
            try db.alter(table: "remoteServers") { t in
                t.add(column: "certificatePin", .text)
            }
        }

        migrator.registerMigration("v24") { db in
            try db.create(table: "serverMoves", options: [.withoutRowID]) { t in
                t.column("localPath", .text).primaryKey()
                t.column("remotePath", .text).notNull()
                t.column("keepOnDevice", .boolean).notNull()
                t.column("isPair", .boolean).notNull()
                t.column("done", .boolean).notNull().defaults(to: false)
                t.column("fileSize", .integer)
                t.column("movedAt", .datetime).notNull()
            }
            try db.create(index: "serverMoves_on_remotePath", on: "serverMoves", columns: ["remotePath"])
            try db.create(table: "hiddenRemoteState", options: [.withoutRowID]) { t in
                t.column("fileURL", .text).primaryKey()
                t.column("playCount", .integer).notNull()
                t.column("lastPlayed", .datetime)
                t.column("loved", .boolean).notNull()
                t.column("dateAdded", .datetime).notNull()
            }
        }

        migrator.registerMigration("v25") { db in
            try db.create(table: "playlistPlayheads", options: [.withoutRowID]) { t in
                t.column("playlistId", .integer).primaryKey()
                t.column("entryId", .text)
                t.column("songKey", .text).notNull()
                t.column("entryIndex", .integer).notNull()
                t.column("offsetMs", .integer).notNull()
                t.column("playing", .boolean).notNull()
                t.column("device", .text).notNull()
                t.column("updatedAt", .integer).notNull()
            }
        }

        migrator.registerMigration("v26") { db in
            try db.alter(table: "playlists") { t in
                t.add(column: "visibility", .text).notNull().defaults(to: "private")
            }
        }

        migrator.registerMigration("v27") { db in
            try db.alter(table: "tracks") { t in
                t.add(column: "discNumber", .integer)
            }
        }

        migrator.registerMigration("v28") { db in
            try SongTitleCleanup.run(db)
        }

        migrator.registerMigration("v29") { db in
            try db.create(table: "preferredSongVersions", options: [.withoutRowID]) { t in
                t.column("workKey", .text).primaryKey()
                t.column("fileURL", .text).notNull()
                t.column("chosenAt", .datetime).notNull()
            }
        }

        migrator.registerMigration("v30") { db in
            try MisreadTagReread.run(db)
        }

        migrator.registerMigration("v31") { db in
            try TrackEditsSchema.create(db)
        }

        migrator.registerMigration("v32") { db in
            try db.create(table: "smartPlaylists") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("name", .text).notNull()
                t.column("rules", .text).notNull()
                t.column("createdAt", .datetime).notNull()
            }
        }

        migrator.registerMigration("v33") { db in
            try db.create(table: "soundCheck", options: [.withoutRowID]) { t in
                t.column("fileKey", .text).primaryKey()
                t.column("sizeBytes", .integer).notNull()
                t.column("modifiedMs", .integer).notNull()
                t.column("lufs", .double)
                t.column("peak", .double).notNull()
            }
        }

        migrator.registerMigration("v34") { db in
            try db.alter(table: "smartPlaylists") { t in
                t.add(column: "syncId", .text)
            }
            try db.execute(sql: "UPDATE smartPlaylists SET syncId = lower(hex(randomblob(16)))")
            try db.create(index: "smartPlaylists_on_syncId", on: "smartPlaylists", columns: ["syncId"], unique: true)
        }

        migrator.registerMigration("v35") { db in
            try SongTimesTable.create(db)
        }

        migrator.registerMigration("v36") { db in
            try db.alter(table: "remoteServers") { t in
                t.add(column: "looksUp", .boolean).notNull().defaults(to: false)
            }
        }

        migrator.registerMigration("v37") { db in
            try db.create(table: "playlistFolders") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("name", .text).notNull()
                t.column("position", .integer).notNull()
                t.column("createdAt", .datetime).notNull()
            }
            try db.alter(table: "playlists") { t in
                t.add(column: "folderId", .integer).references("playlistFolders", onDelete: .setNull)
            }
        }

        migrator.registerMigration("v38") { db in
            try db.execute(sql: forgetAdoptedCoversSQL)
        }

        migrator.registerMigration("v39") { db in
            try keyAlbumsTitledInSigns(db)
            try keyWantlistAlbumsTitledInSigns(db)
        }

        migrator.registerMigration("v40") { db in
            try db.execute(sql: EnrichmentPolicy.doubtPortraitsSQL)
        }

        migrator.registerMigration("v41") { db in
            try handFactsToWholeNames(db)
        }

        migrator.registerMigration("v42") { db in
            try db.alter(table: "tracks") { t in
                t.add(column: "taggedYear", .text)
                t.add(column: "taggedGenre", .text)
            }
            try db.execute(sql: EnrichmentPolicy.markGenresAskedSQL)
        }

        migrator.registerMigration("v43") { db in
            try db.create(table: "downloadQueue") { t in
                t.autoIncrementedPrimaryKey("position")
                t.column("fileURL", .text).notNull().unique()
            }
        }

        migrator.registerMigration("v44") { db in
            try ServerSyncSchema.createCovers(db)
        }

        migrator.registerMigration("v45") { db in
            try PlayerBackdropTable.create(db)
        }

        migrator.registerMigration("v46") { db in
            try AlbumGainTable.create(db)
        }

        migrator.registerMigration("v47") { db in
            try HiddenSongTable.create(db)
        }

        return migrator
    }
}
