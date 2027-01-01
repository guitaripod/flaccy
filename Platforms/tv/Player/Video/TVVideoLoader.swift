#if FLACCY_MUSIC_VIDEO
import AVFoundation
import FlaccyCore
import MidgarCore
import UniformTypeIdentifiers

/// Hands AVFoundation the bytes of a video on the server. AVFoundation's own network calls know neither the token nor the key a
/// server at home is trusted by, so the parts are fetched here, a piece at a time.
nonisolated final class TVVideoLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {

    private static let scheme = "flaccy-video"
    private static let piece: Int64 = 1 << 20
    /// What one request gets as fast as the network brings it. AVFoundation asks for everything to the end and only later says
    /// that it has enough, so the rest comes at a pace that leaves the songs their share.
    private static let atOnce: Int64 = 12 << 20
    private static let pause: Duration = .milliseconds(250)

    private let client: FlaccyServerClient
    private let queue = DispatchQueue(label: "cc.midgarcorp.flaccy.video-loader", qos: .userInitiated)
    private let lock = NSLock()
    private var running: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var fetched: Int64 = 0

    init(client: FlaccyServerClient) {
        self.client = client
    }

    /// How many bytes were fetched so far.
    var fetchedBytes: Int64 { lock.withLock { fetched } }

    func asset(_ id: String) -> AVURLAsset? {
        guard let url = URL(string: "\(Self.scheme)://server/\(id).mp4") else { return nil }
        let asset = AVURLAsset(url: url)
        asset.resourceLoader.setDelegate(self, queue: queue)
        return asset
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        guard let url = loadingRequest.request.url, url.scheme == Self.scheme else { return false }
        let id = url.deletingPathExtension().lastPathComponent
        let box = Box(request: loadingRequest)
        let key = ObjectIdentifier(loadingRequest)
        lock.withLock {
            running[key] = Task { [weak self] in
                await self?.serve(box, id: id)
                self?.forget(key)
            }
        }
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        lock.withLock { running.removeValue(forKey: ObjectIdentifier(loadingRequest)) }?.cancel()
    }

    func stop() {
        let all = lock.withLock {
            defer { running = [:] }
            return running.values.map { $0 }
        }
        all.forEach { $0.cancel() }
    }

    private func forget(_ key: ObjectIdentifier) {
        lock.withLock { running[key] = nil }
    }

    private func serve(_ box: Box, id: String) async {
        let request = box.request
        do {
            guard let wanted = request.dataRequest else { return request.finishLoading() }
            var offset = wanted.requestedOffset
            var end = wanted.requestsAllDataToEndOfResource ? Int64.max : offset + Int64(wanted.requestedLength)
            while offset < end {
                let (data, total) = try await client.videoBytes(id, offset..<min(end, offset + Self.piece))
                try Task.checkCancellation()
                if let information = request.contentInformationRequest, information.contentLength == 0 {
                    information.contentType = UTType.mpeg4Movie.identifier
                    information.contentLength = total
                    information.isByteRangeAccessSupported = true
                }
                guard !data.isEmpty else { break }
                end = min(end, total)
                wanted.respond(with: data)
                offset += Int64(data.count)
                lock.withLock { fetched += Int64(data.count) }
                if offset - wanted.requestedOffset > Self.atOnce { try await Task.sleep(for: Self.pause) }
            }
            request.finishLoading()
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            MidgarLog.error("A part of the video \(id) did not come: \(error.localizedDescription)", category: .playback)
            request.finishLoading(with: error)
        }
    }

    /// Carries a loading request into the task that serves it; nothing else touches it meanwhile.
    private struct Box: @unchecked Sendable {
        let request: AVAssetResourceLoadingRequest
    }
}
#endif
