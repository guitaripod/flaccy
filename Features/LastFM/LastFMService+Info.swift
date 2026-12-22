import AuthenticationServices
import MidgarCore
import Foundation
import os
import Security

nonisolated extension LastFMService {

    nonisolated func fetchAlbumInfo(artist: String, album: String) async -> AlbumInfo? {
        do {
            return try await classifiedAlbumInfo(artist: artist, album: album)
        } catch {
            MidgarLog.error("Fetch album info failed: \(error.rawValue)", category: .content)
            return nil
        }
    }

    nonisolated func fetchArtistInfo(artist: String) async -> ArtistInfo? {
        do {
            return try await classifiedArtistInfo(artist: artist)
        } catch {
            MidgarLog.error("Fetch artist info failed: \(error.rawValue)", category: .content)
            return nil
        }
    }

    /// `album.getInfo` with the outcome classified for `EnrichmentPolicy`: nil
    /// is Last.fm answering that it has no such album, which may cost the album
    /// an attempt, while a failure never does. A job waits in a `line` of its own.
    nonisolated func classifiedAlbumInfo(
        artist: String, album: String, in line: any RequestLine = RequestPacing.lastFM
    ) async throws(EnrichmentFailure) -> AlbumInfo? {
        var params: [String: String] = [
            "method": "album.getInfo",
            "api_key": Self.apiKey,
            "artist": artist,
            "album": album,
            "autocorrect": "1",
        ]
        if let user = username { params["username"] = user }

        return try await classifiedRead(params: params, in: line) { json in
            guard let albumDict = json["album"] as? [String: Any] else { return nil }
            return AlbumInfo(
                title: albumDict["name"] as? String ?? album,
                artist: albumDict["artist"] as? String ?? artist,
                imageURL: Self.extractLargestImage(from: albumDict["image"]),
                summary: (albumDict["wiki"] as? [String: Any])?["summary"] as? String,
                musicBrainzID: Self.identifier(albumDict["mbid"]),
                userPlayCount: Self.intValue(albumDict["userplaycount"])
            )
        }
    }

    /// The artist twin of `classifiedAlbumInfo`.
    nonisolated func classifiedArtistInfo(
        artist: String, in line: any RequestLine = RequestPacing.lastFM
    ) async throws(EnrichmentFailure) -> ArtistInfo? {
        let params: [String: String] = [
            "method": "artist.getInfo",
            "api_key": Self.apiKey,
            "artist": artist,
            "autocorrect": "1",
        ]

        return try await classifiedRead(params: params, in: line) { json in
            guard let artistDict = json["artist"] as? [String: Any] else { return nil }
            return ArtistInfo(
                name: artistDict["name"] as? String ?? artist,
                bio: (artistDict["bio"] as? [String: Any])?["summary"] as? String,
                imageURL: Self.extractLargestImage(from: artistDict["image"]),
                musicBrainzID: Self.identifier(artistDict["mbid"]),
                listeners: Self.intValue((artistDict["stats"] as? [String: Any])?["listeners"]),
                playCount: Self.intValue((artistDict["stats"] as? [String: Any])?["playcount"])
            )
        }
    }

    /// A MusicBrainz id, which Last.fm answers as empty text when it has none.
    private nonisolated static func identifier(_ value: Any?) -> String? {
        (value as? String).flatMap { $0.isEmpty ? nil : $0 }
    }
}
