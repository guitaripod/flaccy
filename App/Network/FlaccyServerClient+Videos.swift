#if FLACCY_MUSIC_VIDEO
import FlaccyCore
import Foundation

/// What a song's music video has come to on a Flaccy Server (PROTOCOL.md section 6.6).
nonisolated struct ServerVideoAnswer: Decodable, Sendable, Equatable {

    enum Status: String, Decodable, Sendable {
        case finding, ready, none, failed
    }

    struct Video: Decodable, Sendable, Equatable {
        let id: String
        let title: String
        let segments: [VideoTimeline.Segment]

        var timeline: VideoTimeline { VideoTimeline(segments) }
    }

    let status: Status
    let revision: UInt64
    let settled: Bool
    let reason: String?
    let video: Video?
}

extension FlaccyServerClient {

    /// Answers once there is something newer to say than `revision`, or after about twenty seconds.
    func video(ofSong song: String, after revision: UInt64?) async throws -> ServerVideoAnswer {
        var query = [URLQueryItem(name: "song", value: song)]
        if let revision { query.append(URLQueryItem(name: "have", value: String(revision))) }
        return try await decode(ServerVideoAnswer.self, from: request("GET", "/library/video", query: query))
    }

    /// Has the server make the video of the song that plays next ready, and waits for nothing.
    func prepareVideo(ofSong song: String) async throws {
        let query = [URLQueryItem(name: "song", value: song), URLQueryItem(name: "ahead", value: "true")]
        _ = try await send(request("GET", "/library/video", query: query))
    }

    /// A part of a video's file, and how long the whole of it is.
    func videoBytes(_ id: String, _ range: Range<Int64>) async throws -> (data: Data, total: Int64) {
        var call = try request("GET", "/library/videos/\(Self.escaped(id))")
        call.setValue("video/mp4", forHTTPHeaderField: "Accept")
        call.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        call.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
        let (data, head) = try await answer(to: call)
        guard let total = head.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last.flatMap({ Int64($0) }) else {
            throw ServerSyncError.malformed("a part of a video")
        }
        return (data, total)
    }
}
#endif
