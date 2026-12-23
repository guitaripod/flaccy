import Foundation
import FlaccyCore
import GRDB

extension DatabaseManager {

    /// A song's listening history, ranked among the artist's songs and every song played. Reads the artist's plays
    /// through `scrobbles_on_artistKey` and folds each title the way the artist page does, so the song's plays and its
    /// place among the artist's songs agree with that page; one grouped pass over the plays index ranks it among every
    /// song. Mirrors `Db::song_listening` in `linux/library/src/db/listens.rs`.
    public func songListening(title: String, artist: String, now: Date = Date(), calendar: Calendar = .listening) throws -> SongListening {
        let titleKey = ListenHistory.titleKey(title)
        let artistKey = ListenHistory.artistKey(artist)
        guard !titleKey.isEmpty, !artistKey.isEmpty else { return SongListening() }
        return try dbQueue.read { db in
            let rows = try Row.fetchCursor(
                db,
                sql: """
                    SELECT CAST(strftime('%s', timestamp) AS INTEGER) AS ts, trackTitle, duration FROM scrobbles
                    WHERE artistKey = ? AND suppressed = 0
                    """,
                arguments: [artistKey]
            )
            var plays: [SongPlay] = []
            var songs: [String: Int] = [:]
            while let row = try rows.next() {
                let key = ListenHistory.titleKey(TrackTitle.display(row["trackTitle"], trackNumber: 0))
                guard !key.isEmpty else { continue }
                songs[key, default: 0] += 1
                guard key == titleKey else { continue }
                plays.append(SongPlay(timestamp: row["ts"] ?? 0, duration: Int64(row["duration"] as Int? ?? 0)))
            }
            var listening = SongListening.tally(plays, throughYear: calendar.component(.year, from: now), calendar: calendar)
            guard listening.plays > 0 else { return listening }
            listening.artistSongsPlayed = songs.count
            listening.rankInArtist = songs.values.filter { $0 > listening.plays }.count + 1
            let above = try Int.fetchOne(
                db,
                sql: """
                    SELECT COUNT(*) FROM (
                        SELECT 1 FROM scrobbles WHERE suppressed = 0 AND titleKey <> '' AND artistKey <> ''
                        GROUP BY titleKey, artistKey HAVING COUNT(*) > ?
                    )
                    """,
                arguments: [listening.plays]
            ) ?? 0
            listening.rank = above + 1
            return listening
        }
    }
}
