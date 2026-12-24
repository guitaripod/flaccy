import CryptoKit
import FlaccyCore
import Foundation

/// The bytes of a song a request asks for: `start` up to but not including `end`, or to the end of the file.
nonisolated struct RemoteStreamRange: Sendable, Equatable {
    let start: Int64
    let end: Int64?

    var headerValue: String {
        end.map { "bytes=\(start)-\($0 - 1)" } ?? "bytes=\(start)-"
    }
}

/// What a stream response says about the file behind it, read off its headers.
nonisolated struct RemoteStreamHead: Sendable, Equatable {
    let statusCode: Int
    let contentLength: Int64?
    let rangeStart: Int64?
    let totalBytes: Int64?
    let validator: String?
    /// The server sent words, its reason for refusing or a web page, and not the bytes of a song.
    let isMessage: Bool

    init(
        statusCode: Int, contentLength: Int64?, rangeStart: Int64?, totalBytes: Int64?, validator: String?, isMessage: Bool = false
    ) {
        self.statusCode = statusCode
        self.contentLength = contentLength
        self.rangeStart = rangeStart
        self.totalBytes = totalBytes
        self.validator = validator
        self.isMessage = isMessage
    }

    /// Reads `Content-Range`, `Content-Length` and the validator (a strong `ETag`, else `Last-Modified`).
    init(response: HTTPURLResponse) {
        let length = response.value(forHTTPHeaderField: "Content-Length").flatMap { Int64($0) }
        var rangeStart: Int64?
        var total: Int64?
        if let contentRange = response.value(forHTTPHeaderField: "Content-Range") {
            (rangeStart, total) = Self.parse(contentRange: contentRange)
        } else if response.statusCode == 200 {
            rangeStart = 0
            total = length
        }
        let etag = response.value(forHTTPHeaderField: "ETag").flatMap { $0.hasPrefix("W/") ? nil : $0 }
        self.init(
            statusCode: response.statusCode,
            contentLength: length,
            rangeStart: rangeStart,
            totalBytes: total,
            validator: etag ?? response.value(forHTTPHeaderField: "Last-Modified"),
            isMessage: Self.isMessage(mediaType: response.mimeType)
        )
    }

    /// Servers refuse a song with status 200 and their reason in JSON or XML, and the sign-in page of a network answers
    /// in HTML. Either would be saved as the song.
    static func isMessage(mediaType: String?) -> Bool {
        guard let type = mediaType?.lowercased() else { return false }
        return ["application/json", "text/json", "text/html", "application/xhtml+xml"].contains(type) || type.hasSuffix("/xml")
    }

    /// `bytes 0-99/313276` gives a start of 0 and a total of 313276; a `*` total is unknown.
    static func parse(contentRange: String) -> (start: Int64?, total: Int64?) {
        let parts = contentRange.split(separator: " ", maxSplits: 1)
        guard parts.count == 2 else { return (nil, nil) }
        let spans = parts[1].split(separator: "/", maxSplits: 1)
        guard spans.count == 2 else { return (nil, nil) }
        let start = spans[0].split(separator: "-").first.flatMap { Int64($0) }
        return (start, Int64(spans[1]))
    }
}

/// An open stream response: its head, the body as it arrives, and a way to stop it.
nonisolated struct RemoteByteStream: Sendable {
    let head: RemoteStreamHead
    let chunks: AsyncThrowingStream<Data, Error>
    let cancel: @Sendable () -> Void
}

/// The part of a Flaccy Server's `hello` the library reads.
nonisolated struct FlaccyServerHello: Decodable, Sendable {
    let features: [String]

    /// The feature of a server that looks up covers, years, genres and lyrics for every device.
    static let lookups = "lookups"
}

/// A Flaccy Server's answer to `GET /flaccy/v1/library/lyrics`: `found`, `missing`, `pending` or `off`.
nonisolated struct FlaccyServerLyrics: Decodable, Sendable, Equatable {
    let status: String
    var synced: String?
    var plain: String?
    var lyricsfile: String?
    var instrumental = false

    /// Whether the server settled the question: it has the words, or knows there are none.
    var isSettled: Bool { status == "found" || status == "missing" }
}

/// A Flaccy Server's answer to `GET /flaccy/v1/library/lookups`: how many covers, artist photos and lyrics it has found
/// for every device, and how many it still has to look up.
nonisolated struct FlaccyServerLookups: Decodable, Sendable, Equatable {

    nonisolated struct Tally: Decodable, Sendable, Equatable {
        var total = 0
        var found = 0
        var waiting = 0
    }

    var enabled = false
    var working = false
    var albums = Tally()
    var artists = Tally()
    var lyrics = Tally()

    /// Albums, artists and songs still to be asked about.
    var waiting: Int { albums.waiting + artists.waiting + lyrics.waiting }
}

/// One Subsonic or OpenSubsonic server: builds each signed URL, makes the call, and maps what
/// goes wrong to a `RemoteFailure` that names the host. The secret never leaves this actor in
/// a log line or an error; the URLs it builds carry it, so they are never logged.
actor SubsonicClient {

    nonisolated let serverID: String
    nonisolated let host: String
    private let base: URL
    private let credentials: SubsonicCredentials
    private let session: URLSession
    private let pinning: PinnedServerTrust?
    private let streams: SubsonicStreamSession

    private static let requestTimeout: TimeInterval = 30
    private static let conversionTimeout: TimeInterval = 180
    /// A reason from a server is a few hundred bytes; a web page is read no further than this.
    nonisolated private static let longestMessage = 65_536
    private static let subfinType = "subfin-plugin"
    private static let songPageParameters: [(String, String)] = [
        ("query", ""), ("artistCount", "0"), ("albumCount", "0"),
    ]

    /// A client for the server at `base`. A Flaccy Server on the local network passes the `pin` of its key, which every
    /// connection is checked against; any other server is trusted by the system's certificate authorities.
    init(serverID: String, base: URL, credentials: SubsonicCredentials, pin: String? = nil) {
        self.serverID = serverID
        self.base = base
        self.credentials = credentials
        host = base.host ?? base.absoluteString
        pinning = PinnedServerTrust.make(for: pin.map(ServerKeyTrust.pinned) ?? .system)
        streams = SubsonicStreamSession(pinning: pinning)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = Self.requestTimeout
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration, delegate: pinning, delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
        streams.invalidate()
    }

    func ping() async throws -> SubsonicResponse.Envelope {
        try await call("ping", [])
    }

    /// The names of the OpenSubsonic extensions the server lists; none for a plain Subsonic server.
    func extensions() async throws -> [String] {
        do {
            let envelope = try await call("getOpenSubsonicExtensions", [])
            return (envelope.openSubsonicExtensions ?? []).map(\.name)
        } catch RemoteFailure.server, RemoteFailure.httpStatus, RemoteFailure.notSubsonic {
            return []
        }
    }

    /// What `getScanStatus` says about the library: whether a scan runs, how many songs it holds and when it last changed.
    func scanStatus() async throws -> SubsonicResponse.ScanStatus {
        try await call("getScanStatus", []).scanStatus ?? SubsonicResponse.ScanStatus()
    }

    func songsPage(offset: Int, size: Int) async throws -> [SubsonicResponse.Child] {
        let parameters = Self.songPageParameters + [("songCount", String(size)), ("songOffset", String(offset))]
        return try await call("search3", parameters).searchResult3?.song ?? []
    }

    func albumsPage(offset: Int, size: Int) async throws -> [SubsonicResponse.AlbumID3] {
        let parameters = [("type", "alphabeticalByName"), ("size", String(size)), ("offset", String(offset))]
        return try await call("getAlbumList2", parameters).albumList2?.album ?? []
    }

    /// The number of songs the server holds, summed from its albums' song counts; nil when it cannot say.
    func songTotal() async -> Int? {
        var total = 0
        var offset = 0
        var previousFirst: String?
        while true {
            guard let page = try? await albumsPage(offset: offset, size: 500) else { return nil }
            guard let first = page.first, first.id != previousFirst else { break }
            previousFirst = first.id
            total += page.reduce(0) { $0 + ($1.songCount ?? 0) }
            offset += page.count
        }
        return total > 0 ? total : nil
    }

    func album(id: String) async throws -> SubsonicResponse.AlbumWithSongs {
        guard let album = try await call("getAlbum", [("id", id)]).album else { throw RemoteFailure.notSubsonic(host: host) }
        return album
    }

    func song(id: String) async throws -> SubsonicResponse.Child {
        guard let song = try await call("getSong", [("id", id)]).song else { throw RemoteFailure.notSubsonic(host: host) }
        return song
    }

    func playlists() async throws -> [SubsonicResponse.Playlist] {
        try await call("getPlaylists", []).playlists?.playlist ?? []
    }

    func playlist(id: String) async throws -> SubsonicResponse.PlaylistWithEntries {
        guard let playlist = try await call("getPlaylist", [("id", id)]).playlist else { throw RemoteFailure.notSubsonic(host: host) }
        return playlist
    }

    /// Tells the server a song started (`submission: false`) or was listened to (`submission: true`).
    func scrobble(id: String, at date: Date, submission: Bool) async throws {
        let milliseconds = Int64((date.timeIntervalSince1970 * 1000).rounded())
        _ = try await call("scrobble", [
            ("id", id), ("time", String(milliseconds)), ("submission", submission ? "true" : "false"),
        ])
    }

    func star(id: String) async throws {
        _ = try await call("star", [("id", id)])
    }

    func unstar(id: String) async throws {
        _ = try await call("unstar", [("id", id)])
    }

    nonisolated func coverArtURL(id: String, size: Int) -> URL {
        signedURL("getCoverArt", [("id", id), ("size", String(size))])
    }

    /// The features a Flaccy Server lists in `GET /flaccy/v1/hello`. Throws for a server that is not one.
    func flaccyFeatures() async throws -> [String] {
        let data = try await native("/hello", query: [])
        return (try? JSONDecoder().decode(FlaccyServerHello.self, from: data))?.features ?? []
    }

    /// The lyrics this Flaccy Server holds for the song `songID`, looked up by the server when it has not yet
    /// (PROTOCOL.md section 6.5). Throws for a server that is not a Flaccy Server or is too old to have them.
    func serverLyrics(songID: String) async throws -> FlaccyServerLyrics {
        let data = try await native("/library/lyrics", query: [URLQueryItem(name: "song", value: songID)])
        guard let answer = try? JSONDecoder().decode(FlaccyServerLyrics.self, from: data) else {
            throw RemoteFailure.notSubsonic(host: host)
        }
        return answer
    }

    /// How far this Flaccy Server's lookups have got. Throws `httpStatus(404)` for a server too old to look anything up.
    func lookups() async throws -> FlaccyServerLookups {
        let data = try await native("/library/lookups", query: [])
        guard let lookups = try? JSONDecoder().decode(FlaccyServerLookups.self, from: data) else {
            throw RemoteFailure.notSubsonic(host: host)
        }
        return lookups
    }

    /// `GET /flaccy/v1<path>` signed with the device token a Flaccy Server library signs in with.
    private func native(_ path: String, query: [URLQueryItem]) async throws -> Data {
        guard case .apiKey(let token) = credentials,
              var components = URLComponents(url: base.appending(path: "flaccy/v1" + path), resolvingAgainstBaseURL: false)
        else { throw RemoteFailure.notSubsonic(host: host) }
        components.queryItems = query.isEmpty ? nil : query
        guard let url = components.url else { throw RemoteFailure.notSubsonic(host: host) }
        var request = URLRequest(url: url)
        request.timeoutInterval = Self.requestTimeout
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await perform(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw RemoteFailure.httpStatus(status, host: host) }
        return data
    }

    /// The image bytes of a cover, or nil when the server has none under that id.
    func coverArt(id: String, size: Int) async throws -> Data? {
        var request = URLRequest(url: coverArtURL(id: id, size: size))
        request.timeoutInterval = Self.requestTimeout
        let (data, response) = try await perform(request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              response.mimeType?.hasPrefix("image/") == true
        else { return nil }
        return data
    }

    /// The request for a song's original bytes: `format=raw`, with `Range` for the part wanted
    /// and `If-Range` so a file that changed in between is sent whole instead of spliced.
    nonisolated func streamRequest(id: String, range: RemoteStreamRange, validator: String?) -> URLRequest {
        var request = URLRequest(url: signedURL("stream", [("id", id), ("format", "raw")]))
        request.setValue(range.headerValue, forHTTPHeaderField: "Range")
        if let validator { request.setValue(validator, forHTTPHeaderField: "If-Range") }
        return request
    }

    /// Opens a stream and waits for its head. The body follows through `chunks` as it arrives.
    func openStream(id: String, range: RemoteStreamRange, validator: String?) async throws -> RemoteByteStream {
        let request = streamRequest(id: id, range: range, validator: validator)
        do {
            let (response, chunks, cancel) = try await streams.open(request)
            let head = RemoteStreamHead(response: response)
            if head.isMessage, (200..<300).contains(head.statusCode) {
                defer { cancel() }
                throw Self.failure(in: try await Self.words(of: chunks), host: host)
            }
            return RemoteByteStream(head: head, chunks: chunks, cancel: cancel)
        } catch let failure as RemoteFailure {
            throw failure
        } catch let error as URLError where pinning?.refusedKey(explaining: error) == true {
            throw RemoteFailure.keyChanged(host: host)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw RemoteFailure.from(error, host: host)
        }
    }

    /// Downloads a song through the server's `download` call into a temporary file, for checking a cached copy byte for byte.
    func download(id: String) async throws -> URL {
        var request = URLRequest(url: signedURL("download", [("id", id)]))
        request.timeoutInterval = Self.requestTimeout
        do {
            let (location, response) = try await session.download(for: request)
            guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
                throw RemoteFailure.httpStatus((response as? HTTPURLResponse)?.statusCode ?? 0, host: host)
            }
            return location
        } catch let error as URLError where pinning?.refusedKey(explaining: error) == true {
            throw RemoteFailure.keyChanged(host: host)
        } catch let error as URLError {
            throw RemoteFailure(transport: error, host: host)
        }
    }

    /// Downloads a song converted by the server into a temporary file, with the media type the
    /// server sent it as. A conversion is written whole before its first byte on a Flaccy Server,
    /// so the wait for it is longer than for a call.
    func convertedDownload(id: String, parameters: [(String, String)]) async throws -> (file: URL, contentType: String?) {
        var request = URLRequest(url: signedURL("stream", [("id", id)] + parameters))
        request.timeoutInterval = Self.conversionTimeout
        do {
            let (location, response) = try await session.download(for: request)
            let http = response as? HTTPURLResponse
            guard let status = http?.statusCode, (200..<300).contains(status) else {
                try? FileManager.default.removeItem(at: location)
                throw RemoteFailure.httpStatus(http?.statusCode ?? 0, host: host)
            }
            if RemoteStreamHead.isMessage(mediaType: response.mimeType) {
                defer { try? FileManager.default.removeItem(at: location) }
                throw Self.failure(in: try Data(contentsOf: location), host: host)
            }
            return (location, http?.value(forHTTPHeaderField: "Content-Type"))
        } catch let error as URLError where error.code == .cancelled && Task.isCancelled {
            throw CancellationError()
        } catch let error as URLError where pinning?.refusedKey(explaining: error) == true {
            throw RemoteFailure.keyChanged(host: host)
        } catch let error as URLError {
            throw RemoteFailure(transport: error, host: host)
        }
    }

    /// Why a server sent a message in place of a song.
    nonisolated private static func failure(in message: Data, host: String) -> RemoteFailure {
        guard let envelope = try? SubsonicResponse.decode(message) else { return .notSubsonic(host: host) }
        return RemoteFailure(
            subsonic: envelope.failure ?? .other(0), code: envelope.error?.code, message: envelope.error?.message, host: host
        )
    }

    /// The start of a message, which is all of any reason a server gives.
    nonisolated private static func words(of chunks: AsyncThrowingStream<Data, Error>) async throws -> Data {
        var words = Data()
        for try await chunk in chunks {
            words.append(chunk)
            if words.count > longestMessage { break }
        }
        return words
    }

    private func call(_ method: String, _ parameters: [(String, String)]) async throws -> SubsonicResponse.Envelope {
        var request = URLRequest(url: signedURL(method, parameters))
        request.timeoutInterval = Self.requestTimeout
        let (data, response) = try await perform(request)
        let envelope: SubsonicResponse.Envelope
        do {
            envelope = try SubsonicResponse.decode(data)
        } catch {
            switch (response as? HTTPURLResponse)?.statusCode {
            case .some(let status) where !(200..<300).contains(status) && status != 404 && status != 405:
                throw RemoteFailure.httpStatus(status, host: host)
            default:
                throw RemoteFailure.notSubsonic(host: host)
            }
        }
        guard let failure = envelope.failure else { return envelope }
        if failure == .wrongCredentials, envelope.type == Self.subfinType {
            throw RemoteFailure.subfinSignIn(host: host, link: base.appending(path: "subfin/"))
        }
        throw RemoteFailure(subsonic: failure, code: envelope.error?.code, message: envelope.error?.message, host: host)
    }

    private func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch let error as URLError where pinning?.refusedKey(explaining: error) == true {
            throw RemoteFailure.keyChanged(host: host)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError {
            throw RemoteFailure(transport: error, host: host)
        }
    }

    nonisolated private func signedURL(_ method: String, _ parameters: [(String, String)]) -> URL {
        SubsonicRequest.url(
            base: base,
            method: method,
            parameters: parameters,
            credentials: credentials,
            salt: Self.makeSalt(),
            md5Hex: Self.md5Hex
        )
    }

    nonisolated private static func makeSalt() -> String {
        String(format: "%016llx", UInt64.random(in: UInt64.min...UInt64.max))
    }

    nonisolated private static func md5Hex(_ text: String) -> String {
        Insecure.MD5.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// A URL session that hands a response's head back first and its body chunk by chunk as it
/// arrives, which a file being cached for playback needs and a `data(for:)` call cannot give.
nonisolated final class SubsonicStreamSession: NSObject, URLSessionDataDelegate, @unchecked Sendable {

    private struct Pending {
        var head: CheckedContinuation<HTTPURLResponse, Error>?
        let chunks: AsyncThrowingStream<Data, Error>.Continuation
    }

    private let lock = NSLock()
    private var pending: [Int: Pending] = [:]
    private var session: URLSession!
    private let pinning: PinnedServerTrust?

    init(pinning: PinnedServerTrust? = nil) {
        self.pinning = pinning
        super.init()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 600
        configuration.waitsForConnectivity = false
        configuration.urlCache = nil
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
    }

    /// Cancels every stream and lets the session go. A URLSession holds its delegate, this object, until it is
    /// invalidated, so the client that owns this session calls it when it goes away.
    func invalidate() {
        session.invalidateAndCancel()
    }

    func open(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, Error>, @Sendable () -> Void) {
        let task = session.dataTask(with: request)
        var continuation: AsyncThrowingStream<Data, Error>.Continuation!
        let chunks = AsyncThrowingStream<Data, Error>(bufferingPolicy: .unbounded) { continuation = $0 }
        let chunkContinuation = continuation!
        chunkContinuation.onTermination = { _ in task.cancel() }
        let response: HTTPURLResponse = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { head in
                lock.withLock { pending[task.taskIdentifier] = Pending(head: head, chunks: chunkContinuation) }
                if Task.isCancelled {
                    task.cancel()
                } else {
                    task.resume()
                }
            }
        } onCancel: {
            task.cancel()
        }
        return (response, chunks, { task.cancel() })
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        let head = lock.withLock { () -> CheckedContinuation<HTTPURLResponse, Error>? in
            let continuation = pending[dataTask.taskIdentifier]?.head
            pending[dataTask.taskIdentifier]?.head = nil
            return continuation
        }
        if let http = response as? HTTPURLResponse {
            head?.resume(returning: http)
            completionHandler(.allow)
        } else {
            head?.resume(throwing: URLError(.badServerResponse))
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let chunks = lock.withLock { pending[dataTask.taskIdentifier]?.chunks }
        chunks?.yield(data)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge
    ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard let pinning else { return (.performDefaultHandling, nil) }
        return await pinning.urlSession(session, task: task, didReceive: challenge)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let entry = lock.withLock { pending.removeValue(forKey: task.taskIdentifier) }
        guard let entry else { return }
        if let error {
            entry.head?.resume(throwing: error)
            entry.chunks.finish(throwing: error)
        } else {
            entry.chunks.finish()
        }
    }
}
