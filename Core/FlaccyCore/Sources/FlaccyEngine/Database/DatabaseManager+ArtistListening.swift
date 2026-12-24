import Foundation
import FlaccyCore
import GRDB

extension DatabaseManager {

    /// `artist`'s listening history, ranked among every artist played. Reads the artist's plays through the
    /// `scrobbles_on_artistKey` index, so a page costs the artist's plays plus one grouped pass for the rank. Mirrors
    /// `Db::artist_listening` in `linux/library/src/db/listens.rs`.
    public func artistListening(artist: String, now: Date = Date(), calendar: Calendar = .listening) throws -> ArtistListening {
        let key = ListenHistory.artistKey(artist)
        guard !key.isEmpty else { return ArtistListening() }
        return try dbQueue.read { db in
            let rows = try Row.fetchCursor(
                db,
                sql: """
                    SELECT CAST(strftime('%s', timestamp) AS INTEGER) AS ts, trackTitle, duration FROM scrobbles
                    WHERE artistKey = ? AND suppressed = 0
                    """,
                arguments: [key]
            )
            var plays: [ArtistPlay] = []
            while let row = try rows.next() {
                let title = TrackTitle.display(row["trackTitle"], trackNumber: 0)
                plays.append(ArtistPlay(
                    timestamp: row["ts"] ?? 0,
                    titleKey: ListenHistory.titleKey(title),
                    title: title,
                    duration: Int64(row["duration"] as Int? ?? 0)
                ))
            }
            var listening = ArtistListening.tally(plays, throughYear: calendar.component(.year, from: now), calendar: calendar)
            if listening.plays > 0 {
                let above = try Int.fetchOne(
                    db,
                    sql: """
                        SELECT COUNT(*) FROM (
                            SELECT artistKey FROM scrobbles WHERE suppressed = 0 AND artistKey <> ''
                            GROUP BY artistKey HAVING COUNT(*) > ?
                        )
                        """,
                    arguments: [listening.plays]
                ) ?? 0
                listening.rank = above + 1
            }
            return listening
        }
    }

    /// How often each credit was played, in all and since `recent`. Discover learns from it, on this device, what suits
    /// the person. Mirrors `Db::plays_by_credit` in `linux/library/src/db/discover.rs`.
    public func playsByCredit(since recent: Date) throws -> [DiscoverLibrary.Plays] {
        try dbQueue.read { db in
            try Row.fetchAll(
                db,
                sql: """
                    SELECT artist, COUNT(*) AS plays, SUM(timestamp >= ?) AS recent FROM scrobbles
                    WHERE suppressed = 0 AND artist <> '' GROUP BY artist
                    """,
                arguments: [recent]
            ).map { DiscoverLibrary.Plays(credit: $0["artist"], all: $0["plays"], recent: $0["recent"]) }
        }
    }
}
