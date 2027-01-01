#if FLACCY_MUSIC_VIDEO
import AVFoundation
import FlaccyCore
import FlaccyEngine
import MidgarCore
import UIKit

/// The music video of the song that plays, silent, on the music's clock. The server finds it and says how it lines up; the
/// picture is fetched and decoded only while a player screen is up, and the next song's is made ready on the server meanwhile.
final class TVMusicVideo {

    static let shared = TVMusicVideo()
    private static let key = "flaccy.tv.musicVideo"

    /// How often the picture is held against the music.
    private static let looks: Duration = .milliseconds(200)
    /// How long the stage stays set for the next song's video before the cover comes back.
    private static let holds: Duration = .milliseconds(2500)
    private static let asksAgain: Duration = .seconds(65)
    /// What a jump leaves itself to be decoded in.
    private static let lead: TimeInterval = 0.35
    private static let fuse: TimeInterval = 0.08
    private static let betweenStarts: TimeInterval = 1
    /// The music's own clock takes a moment to run evenly after a start, so the picture is set on it again until it does.
    private static let settles: TimeInterval = 3
    private static let settled: TimeInterval = 0.08
    private static let forwardBuffer: TimeInterval = 20

    /// Called when the player has to make room for a video or take the room back.
    var onStage: (() -> Void)?

    /// Whether the player is laid out for a video.
    private(set) var isOnStage = false {
        didSet { if isOnStage != oldValue { onStage?() } }
    }

    /// Whether the switch means something: the server has shown that it knows music videos, or they were switched off and nothing
    /// asks it any more.
    var isOffered: Bool { hasAnswered || !isOn }
    private var hasAnswered = false {
        didSet { if hasAnswered != oldValue { onStage?() } }
    }

    var isOn: Bool {
        get { UserDefaults.standard.object(forKey: Self.key) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.key)
            reconsider()
            onStage?()
        }
    }

    /// How far the picture is ahead of the music, in seconds; nil while there is none.
    private(set) var drift: TimeInterval?
    private(set) var isPictureUp = false
    var fetchedBytes: Int64 { loader?.fetchedBytes ?? 0 }

    private let player = AVPlayer()
    private weak var view: TVVideoView?
    private var observers: [NSObjectProtocol] = []
    private var readiness: NSKeyValueObservation?
    private var asking: Task<Void, Never>?
    private var looking: Task<Void, Never>?
    private var holding: Task<Void, Never>?
    private var preparing: Task<Void, Never>?
    private var client: FlaccyServerClient?
    private var clientKey: String?
    private var loader: TVVideoLoader?
    private var song: String?
    private var prepared: String?
    private var videoID: String?
    private var timeline: VideoTimeline?
    private var governor = VideoGovernor()
    private var isJumping = false
    private var jumps = 0
    private var startedAt: TimeInterval = -.infinity
    private var heard: (time: TimeInterval, at: TimeInterval) = (-1, 0)
    private var movedAt: TimeInterval = 0
    private var wantedAt = ContinuousClock.now

    private init() {
        player.isMuted = true
        player.allowsExternalPlayback = false
        player.automaticallyWaitsToMinimizeStalling = false
        player.actionAtItemEnd = .pause
        player.preventsDisplaySleepDuringVideoPlayback = false
    }

    /// Plays into `view` from now on.
    func attach(to view: TVVideoView) {
        guard self.view !== view else { return }
        self.view?.playerLayer.player = nil
        self.view = view
        view.playerLayer.player = player
        readiness = view.playerLayer.observe(\.isReadyForDisplay) { [weak self] _, _ in
            Task { @MainActor in self?.look() }
        }
        observe()
        reconsider()
    }

    /// Lets go of everything once the screen that showed `view` is gone.
    func detach(_ view: TVVideoView) {
        guard self.view === view else { return }
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        readiness = nil
        leave()
        view.playerLayer.player = nil
        self.view = nil
    }

    private func observe() {
        guard observers.isEmpty else { return }
        let names = [
            AudioPlayer.trackDidChange, AudioPlayer.queueDidChange, AudioPlayer.playbackStateDidChange, PlayOnService.didChange,
            UIApplication.didEnterBackgroundNotification, UIApplication.willEnterForegroundNotification,
        ]
        for name in names {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reconsider() }
            })
        }
    }

    /// The song whose video should be up: one of the server's that plays on this very Apple TV, while somebody can see it.
    private var wanted: String? {
        guard isOn, view != nil, UIApplication.shared.applicationState != .background, PlayOnService.shared.target == nil else { return nil }
        return AudioPlayer.shared.currentTrack.flatMap(Self.serverSong)
    }

    private static func serverSong(_ track: Track) -> String? {
        RemoteTrackPath(assetURL: track.fileURL)?.songID
    }

    private func reconsider() {
        let next = wanted
        guard next != song else {
            look()
            return prepareNext()
        }
        guard let next, let client = currentClient() else { return leave() }
        song = next
        wantedAt = .now
        takeDown()
        hold()
        ask(client, about: next)
        startLooking()
    }

    /// The client of the server this Apple TV belongs to, made again when its address or token changed.
    private func currentClient() -> FlaccyServerClient? {
        guard let server = ServerSyncService.engine.connectedServer, let token = ServerSyncService.deviceToken(for: server.url) else { return nil }
        let key = "\(server.url.absoluteString) \(token.hashValue)"
        if let client, clientKey == key { return client }
        let made = FlaccyServerClient(baseURL: server.url, token: token, trust: server.trust)
        client = made
        clientKey = key
        loader = TVVideoLoader(client: FlaccyServerClient(baseURL: server.url, token: token, trust: server.trust))
        return made
    }

    private func ask(_ client: FlaccyServerClient, about song: String) {
        asking?.cancel()
        asking = Task { [weak self] in
            var revision: UInt64?
            while !Task.isCancelled {
                do {
                    let answer = try await client.video(ofSong: song, after: revision)
                    guard let self, !Task.isCancelled, self.song == song else { return }
                    revision = answer.revision
                    self.hasAnswered = true
                    self.take(answer)
                    guard answer.settled else { continue }
                    self.prepareNext()
                    guard answer.status == .failed else { return }
                } catch is CancellationError {
                    return
                } catch ServerSyncError.refused(let status, _) where status == 404 {
                    self?.haveNone()
                    return
                } catch {
                    MidgarLog.info("The server did not say whether the song has a video: \(error.localizedDescription)", category: .playback)
                    self?.haveNone()
                }
                try? await Task.sleep(for: Self.asksAgain)
                revision = nil
            }
        }
    }

    private func take(_ answer: ServerVideoAnswer) {
        switch answer.status {
        case .finding: break
        case .none, .failed: haveNone()
        case .ready:
            guard let video = answer.video else { return }
            timeline = video.timeline
            governor.followAtOnce()
            if videoID != video.id { load(video.id) }
            look()
        }
    }

    private func load(_ id: String) {
        guard let asset = loader?.asset(id) else { return }
        videoID = id
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = Self.forwardBuffer
        player.replaceCurrentItem(with: item)
        startedAt = -.infinity
    }

    /// Names the song after this one to the server, so its video is there when its turn comes.
    private func prepareNext() {
        guard asking != nil, AudioPlayer.shared.repeatMode != .one, let client,
              let next = AudioPlayer.shared.upNext.first.flatMap(Self.serverSong), next != prepared, next != song
        else { return }
        prepared = next
        preparing?.cancel()
        preparing = Task { try? await client.prepareVideo(ofSong: next) }
    }

    private func haveNone() {
        takeDown()
        holding?.cancel()
        isOnStage = false
    }

    private func leave() {
        guard song != nil || isOnStage else { return }
        for task in [asking, looking, holding, preparing] { task?.cancel() }
        asking = nil
        song = nil
        prepared = nil
        takeDown()
        isOnStage = false
    }

    /// Takes the picture away and lets its player go. The room it had may stay for the next one.
    private func takeDown() {
        showPicture(false)
        jumps += 1
        isJumping = false
        timeline = nil
        videoID = nil
        drift = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        loader?.stop()
    }

    private func hold() {
        holding?.cancel()
        guard isOnStage else { return }
        holding = Task { [weak self] in
            try? await Task.sleep(for: Self.holds)
            guard let self, !Task.isCancelled, !self.isPictureUp else { return }
            self.isOnStage = false
        }
    }

    private func showPicture(_ shows: Bool) {
        guard shows != isPictureUp else { return }
        isPictureUp = shows
        if shows {
            holding?.cancel()
            if let size = player.currentItem?.presentationSize { view?.fit(size) }
            isOnStage = true
            MidgarLog.info("The video is up \(ContinuousClock.now - wantedAt) after its song began", category: .playback)
        }
        view?.showPicture(shows, duration: shows ? 0.9 : 0.35)
    }

    private func startLooking() {
        looking?.cancel()
        looking = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.looks)
                guard let self, !Task.isCancelled else { return }
                self.look()
            }
        }
    }

    /// Holds the picture against the music and puts right what is off.
    private func look() {
        guard let timeline, let item = player.currentItem, view != nil else { return }
        if item.status == .failed { return fail(item) }
        guard item.status == .readyToPlay else { return }
        let now = CACurrentMediaTime()
        let music = AudioPlayer.shared
        let time = music.currentTime
        listen(to: time, now: now)
        let target = timeline.videoTime(at: time)
        let length = item.duration.seconds
        let hasPicture = target >= 0 && !(length.isFinite && target > length - 0.25)
        guard hasPicture else {
            player.pause()
            drift = nil
            return showPicture(false)
        }
        let plays = music.isPlaying && now - movedAt < 0.45
        if !isJumping {
            keep(target, base: timeline.rate(at: time), plays: plays, now: now, timeline: timeline)
        }
        if view?.playerLayer.isReadyForDisplay == true, !isJumping || isPictureUp { showPicture(true) }
    }

    /// Notices when the music stands still, waiting for its own bytes, and when it was sent somewhere else.
    private func listen(to time: TimeInterval, now: TimeInterval) {
        let gone = time - heard.time
        let wasSent = abs(gone) > 0.6 && abs(gone - (now - heard.at)) > 0.6
        if wasSent {
            governor.followAtOnce()
            movedAt = -.infinity
        } else if abs(gone) > 0.01 {
            movedAt = now
        }
        heard = (time, now)
    }

    private func keep(_ target: TimeInterval, base: Double, plays: Bool, now: TimeInterval, timeline: VideoTimeline) {
        let gap = player.currentTime().seconds - target
        drift = gap
        guard plays else {
            if player.rate != 0 { player.pause() }
            if abs(gap) > 0.3, now - startedAt > Self.betweenStarts { jump(timeline, starts: false) }
            return
        }
        guard player.rate != 0 else {
            if now - startedAt > Self.betweenStarts { jump(timeline, starts: true) }
            return
        }
        if abs(gap) > Self.settled, now - startedAt < Self.settles, abs(gap) < VideoGovernor.jumpsFrom {
            return start(timeline)
        }
        switch governor.step(drift: gap, now: now, base: base) {
        case .rate(let rate): player.rate = Float(rate)
        case .jump: jump(timeline, starts: true)
        case nil: break
        }
    }

    /// Sends the picture to where the music will be once it is decoded, and starts it there on the music's own beat.
    private func jump(_ timeline: VideoTimeline, starts: Bool) {
        isJumping = true
        jumps += 1
        let jump = jumps
        startedAt = CACurrentMediaTime()
        let time = AudioPlayer.shared.currentTime + (starts ? Self.lead : 0)
        let place = CMTime(seconds: max(timeline.videoTime(at: time), 0), preferredTimescale: 600)
        player.seek(to: place, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.jumps == jump else { return }
                self.isJumping = false
                if starts, AudioPlayer.shared.isPlaying { self.start(timeline) }
                self.look()
            }
        }
    }

    private func start(_ timeline: VideoTimeline) {
        let time = AudioPlayer.shared.currentTime + Self.fuse
        let rate = timeline.rate(at: time)
        player.setRate(
            Float(rate), time: CMTime(seconds: max(timeline.videoTime(at: time), 0), preferredTimescale: 90_000),
            atHostTime: CMTimeAdd(CMClockGetTime(CMClockGetHostTimeClock()), CMTime(seconds: Self.fuse, preferredTimescale: 90_000))
        )
        governor.jumped(now: CACurrentMediaTime(), rate: rate)
    }

    private func fail(_ item: AVPlayerItem) {
        MidgarLog.error("The video stopped: \(item.error.map { "\($0)" } ?? "no reason given")", category: .playback)
        haveNone()
    }
}
#endif
