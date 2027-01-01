import AVKit
import FlaccyCore
import FlaccyEngine
import MidgarCore
import UIKit

/// The lyrics in picture in picture, so a person can go on singing while they look around in other apps.
///
/// An Apple TV floats the layer of a video player and nothing else: one fed with pictures by the app never becomes possible there
/// (tvOS 18.6 on a real one). So the words are a silent video as long as the song, whose pictures `TVFloatingCompositor` draws,
/// kept at the song's own place while the music goes on in the app's player.
@MainActor
final class TVFloatingLyrics: NSObject {

    static let shared = TVFloatingLyrics()
    static let didChange = Notification.Name("flaccy.tv.floatingLyricsDidChange")

    private final class Stage: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    /// Where the video and the song were at one look.
    nonisolated struct Place {
        var at: ContinuousClock.Instant
        var video: TimeInterval
        var song: TimeInterval
        var plays: Bool

        func hasOnlyVideoJumped(since last: Place) -> Bool {
            let gone = plays ? (at - last.at) / .seconds(1) : 0
            return abs(video - last.video - gone) > 1 && abs(song - last.song - gone) < 0.5
        }
    }

    private static let looks: Duration = .milliseconds(100)
    /// How long the system gets to be ready for a start before it is called off.
    private static let patience: Duration = .seconds(4)
    /// The system pauses what it floated when its window goes, and that pause comes a moment before or after.
    private static let partingTime: Duration = .milliseconds(700)
    /// How far the words may be from the music before they are put right, and how often that is tried.
    private static let slack: TimeInterval = 0.12
    private static let settles: Duration = .seconds(1)
    private static let silence: Duration = .milliseconds(400)
    private static let framesPerSecond: CMTimeScale = 60

    private let stage = Stage()
    private let video = AVPlayer()
    private var controller: AVPictureInPictureController?
    private var observers: [NSObjectProtocol] = []
    private var following: Task<Void, Never>?
    private var starting: Task<Void, Never>?
    private var pausing: Task<Void, Never>?
    private var making: Task<Void, Never>?
    private var load: LyricsLoad?
    private var songKey: String?
    private var film: TVFloatingFilm?
    private var films = 0
    private var songs = 0
    private var length: TimeInterval = 0
    /// What this last told the video to do, so a press in the window is told from it.
    private var plays = false
    /// When the song or the video was last sent somewhere, and when that was the video, by this.
    private var movedAt: ContinuousClock.Instant?
    private var putRightAt: ContinuousClock.Instant?
    private var lastPlace: Place?
    private var heardTime: TimeInterval = -1
    private var heardAt = ContinuousClock.now
    private var partedAt: ContinuousClock.Instant?

    /// Whether the window is up or on its way.
    private(set) var isOn = false {
        didSet { if isOn != oldValue { NotificationCenter.default.post(name: Self.didChange, object: nil) } }
    }

    static var isSupported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    func toggle() {
        isOn ? stop() : start()
    }

    func stop() {
        starting?.cancel()
        guard let controller, controller.isPictureInPictureActive else { return end() }
        controller.stopPictureInPicture()
    }

    func start() {
        guard !isOn, let window = TVRouter.shared.window, AudioPlayer.shared.currentTrack != nil else { return }
        isOn = true
        begin(in: window)
        let controller = makeController()
        starting = Task { [weak self] in
            let since = ContinuousClock.now
            while let self, !self.stage.playerLayer.isReadyForDisplay || controller?.isPictureInPicturePossible != true {
                guard !Task.isCancelled else { return }
                guard .now - since < Self.patience else {
                    let trouble = self.video.currentItem?.error.map { "\($0)" } ?? "none"
                    MidgarLog.error("Floating lyrics were not possible: ready=\(self.stage.playerLayer.isReadyForDisplay), error=\(trouble)", category: .playback)
                    return self.fail()
                }
                try? await Task.sleep(for: .milliseconds(20))
            }
            guard !Task.isCancelled else { return }
            MidgarLog.info("Floating lyrics are ready after \(ContinuousClock.now - since)", category: .playback)
            controller?.startPictureInPicture()
        }
    }

    #if DEBUG
    /// Shows the picture over the app at the size the system floats it at, for a simulator, which has no picture in picture.
    func pose() {
        guard let window = TVRouter.shared.window else { return }
        begin(in: window)
        window.bringSubviewToFront(stage)
        stage.frame.origin = CGPoint(x: 80, y: 60)
    }

    /// What the window's own buttons do to the video, for an Apple TV nobody holds the remote of.
    func pressWindow(_ button: String) {
        switch button {
        case "pause": video.pause()
        case "play": video.play()
        default: video.seek(to: CMTime(seconds: video.currentTime().seconds + 10, preferredTimescale: 600))
        }
    }

    /// How far the words are from the music, in seconds.
    var drift: TimeInterval { video.currentTime().seconds - AudioPlayer.shared.currentTime }
    #endif

    private func begin(in window: UIWindow) {
        video.allowsExternalPlayback = false
        video.automaticallyWaitsToMinimizeStalling = false
        video.actionAtItemEnd = .none
        video.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        stage.playerLayer.player = video
        setStage(in: window)
        observe()
        follow()
    }

    /// The layer stands in the window itself, behind every page: a full-screen page takes the one under it out of the window,
    /// and a layer that is in none cannot float.
    private func setStage(in window: UIWindow) {
        guard stage.window !== window else { return window.sendSubviewToBack(stage) }
        stage.isUserInteractionEnabled = false
        stage.accessibilityElementsHidden = true
        let width = window.bounds.width / 4
        stage.frame = CGRect(x: window.bounds.midX - width / 2, y: window.bounds.midY - width * 9 / 32, width: width, height: width * 9 / 16)
        window.insertSubview(stage, at: 0)
    }

    private func makeController() -> AVPictureInPictureController? {
        if let controller { return controller }
        let made = AVPictureInPictureController(playerLayer: stage.playerLayer)
        made?.delegate = self
        controller = made
        return made
    }

    private func fail() {
        end()
        TVRouter.shared.toast(String(localized: "Picture in Picture didn’t start. Try again in a moment."), style: .error)
    }

    private func end() {
        for task in [starting, following, pausing, making] { task?.cancel() }
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        load = nil
        songs += 1
        songKey = nil
        film = nil
        length = 0
        plays = false
        video.pause()
        video.replaceCurrentItem(with: nil)
        isOn = false
    }

    private func observe() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVPlayer.rateDidChangeNotification, object: video, queue: .main) { [weak self, key = AVPlayer.rateDidChangeReasonKey] note in
            let wasPressed = note.userInfo?[key] as? AVPlayer.RateDidChangeReason == .setRateCalled
            MainActor.assumeIsolated { if wasPressed { self?.windowPressed() } }
        })
    }

    private func follow() {
        following?.cancel()
        look()
        following = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.looks)
                guard let self, !Task.isCancelled else { return }
                self.look()
            }
        }
    }

    /// Looks at the music a few times a second: another song gets another video, and the video stays where the song is.
    private func look() {
        let player = AudioPlayer.shared
        guard let track = player.currentTrack else { return video.pause() }
        let key = "\(track.fileURL)|\(track.title)|\(track.artist)"
        if key != songKey {
            songKey = key
            length = 0
            read(track)
        }
        let wanted = player.duration > 0 && player.duration.isFinite ? player.duration : max(track.duration, 1)
        if abs(wanted - length) > 0.5 {
            length = wanted
            makeVideo()
        }
        keepPace()
    }

    private func keepPace() {
        let player = AudioPlayer.shared
        let isHeard = isHeard(player)
        guard video.currentItem?.status == .readyToPlay, making == nil, pausing == nil else { return }
        if isHeard != plays {
            plays = isHeard
            return move()
        }
        guard !followsWindow() else { return }
        let isSettling = movedAt.map { .now - $0 < Self.settles } ?? false
        guard !isSettling, abs(video.currentTime().seconds - player.currentTime) > Self.slack else { return }
        move()
    }

    /// Whether the song moves on: one that is asked for and still on its way counts as playing and stands still, and so do its words.
    private func isHeard(_ player: any AudioPlaying) -> Bool {
        let time = player.currentTime
        if abs(time - heardTime) > 0.001 {
            heardTime = time
            heardAt = .now
        }
        return player.isPlaying && .now - heardAt < Self.silence
    }

    /// Puts the video where the song is, playing or standing like it.
    private func move() {
        movedAt = .now
        putRightAt = .now
        let place = CMTime(seconds: AudioPlayer.shared.currentTime, preferredTimescale: 600)
        guard plays else {
            video.pause()
            video.seek(to: place, toleranceBefore: .zero, toleranceAfter: .zero)
            return
        }
        video.setRate(1, time: place, atHostTime: CMClockGetTime(CMClockGetHostTimeClock()))
    }

    private var videoLength: CMTime { CMTime(seconds: length, preferredTimescale: 600) }

    /// A video of the song's length, without a sound, over a ground that is only there to be drawn on.
    private func makeVideo() {
        guard let url = Bundle.main.url(forResource: "FloatingGround", withExtension: "mp4") else { return }
        let length = videoLength
        making?.cancel()
        making = Task { [weak self] in
            let item = await Self.item(from: AVURLAsset(url: url), length: length)
            guard let self, !Task.isCancelled else { return }
            self.making = nil
            guard let item else { return MidgarLog.error("Floating lyrics have no ground to be drawn on", category: .playback) }
            self.dress(item)
            self.movedAt = .now
            self.plays = false
            self.lastPlace = nil
            self.video.replaceCurrentItem(with: item)
        }
    }

    private static func item(from ground: AVURLAsset, length: CMTime) async -> AVPlayerItem? {
        let composition = AVMutableComposition()
        guard let source = try? await ground.loadTracks(withMediaType: .video).first, let whole = try? await ground.load(.duration), whole > .zero,
              let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { return nil }
        while composition.duration < length {
            let range = CMTimeRange(start: .zero, duration: min(whole, length - composition.duration))
            guard (try? track.insertTimeRange(range, of: source, at: composition.duration)) != nil else { return nil }
        }
        return AVPlayerItem(asset: composition)
    }

    /// Gives a video the film it shows. One that is already seen is drawn anew, standing still or not.
    private func dress(_ item: AVPlayerItem?) {
        guard let item, let film else { return }
        let composition = AVMutableVideoComposition()
        composition.customVideoCompositorClass = TVFloatingCompositor.self
        composition.renderSize = TVFloatingLayout.size
        composition.frameDuration = CMTime(value: 1, timescale: Self.framesPerSecond)
        composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        composition.instructions = [TVFloatingCompositor.Instruction(film: film, timeRange: CMTimeRange(start: .zero, duration: videoLength))]
        item.videoComposition = composition
    }

    private func change(_ edit: (inout TVFloatingFilm) -> Void) {
        guard let film else { return }
        films += 1
        var next = TVFloatingFilm(
            id: films, title: film.title, artist: film.artist, note: film.note, cover: film.cover, lights: film.lights, document: film.document,
            offset: film.offset
        )
        edit(&next)
        self.film = next
        dress(video.currentItem)
    }

    private func read(_ track: Track) {
        songs += 1
        films += 1
        let mine = songs
        film = TVFloatingFilm(
            id: films, title: track.title, artist: track.artist, note: LyricsStatusCopy.searching.title,
            lights: film?.lights ?? Self.lights(of: TVColor.brand)
        )
        let updates = LyricsService.shared.lyricsUpdates(
            track: track.title, artist: track.artist, album: track.albumTitle, fileURL: track.fileURL, duration: track.duration
        )
        load = LyricsLoad(Task { [weak self] in
            for await outcome in updates {
                guard let self, mine == self.songs else { return }
                self.change { Self.take(outcome, of: track, into: &$0) }
            }
        })
        AlbumArtworkCache.shared.loadThumbnail(forAlbum: track.albumTitle, artist: track.credit) { [weak self] image in
            guard let image else { return }
            let seed = "\(track.albumTitle)\u{0}\(track.credit)"
            ArtworkPaletteExtractor.palette(for: image, cacheKey: seed, fallbackSeed: seed) { palette in
                guard let self, mine == self.songs else { return }
                self.change {
                    $0.cover = image
                    $0.lights = Self.lights(of: palette)
                }
            }
        }
    }

    private static func lights(of palette: ArtworkPalette) -> [UIColor] {
        let colors = palette.colors
        return [colors.first, colors.count > 2 ? colors[2] : colors.last].compactMap { $0?.toned() }
    }

    private static func take(_ outcome: LyricsOutcome, of track: Track, into film: inout TVFloatingFilm) {
        film.document = nil
        switch outcome {
        case .found(let found) where found.document.instrumental: film.note = LyricsStatusCopy.instrumental.title
        case .found(let found) where found.document.isEmpty: film.note = LyricsStatusCopy.missing(song: track.title).title
        case .found(let found) where found.document.lines.isEmpty: film.note = String(localized: "These lyrics aren't timed")
        case .found(let found):
            film.note = nil
            film.document = found.document
            film.offset = found.offsetSeconds
        case .missing: film.note = LyricsStatusCopy.missing(song: track.title).title
        case .failed(let failure): film.note = LyricsStatusCopy.failed(failure).title
        }
    }
}

extension TVFloatingLyrics {

    /// The window's own play and pause work the video, and the music follows.
    private func windowPressed() {
        let playing = video.rate != 0
        guard playing != plays, controller?.isPictureInPictureActive == true else { return }
        plays = playing
        pausing?.cancel()
        pausing = nil
        guard !playing else {
            if !AudioPlayer.shared.isPlaying { TVPlayPause.press() }
            return
        }
        if let partedAt, .now - partedAt < Self.partingTime { return }
        pausing = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            pausing = nil
            if AudioPlayer.shared.isPlaying { TVPlayPause.press() }
        }
    }

    /// When the window skips within the video, the song goes along. Only the video has jumped then, and not by this one's doing.
    private func followsWindow() -> Bool {
        let place = Place(at: .now, video: video.currentTime().seconds, song: AudioPlayer.shared.currentTime, plays: plays)
        defer { lastPlace = place }
        guard let lastPlace, lastPlace.plays == plays, controller?.isPictureInPictureActive == true, putRightAt.map({ .now - $0 > Self.settles }) ?? true,
              place.hasOnlyVideoJumped(since: lastPlace)
        else { return false }
        movedAt = .now
        AudioPlayer.shared.seek(to: min(max(place.video, 0), length))
        return true
    }

    /// The window goes and the music stays, so a pause that came with its going is not carried out.
    private func part() {
        partedAt = .now
        pausing?.cancel()
        pausing = nil
    }
}

extension TVFloatingLyrics: @MainActor AVPictureInPictureControllerDelegate {

    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        MidgarLog.info("Floating lyrics opened", category: .playback)
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: any Error) {
        MidgarLog.error("Floating lyrics failed to start: \(error)", category: .playback)
        fail()
    }

    func pictureInPictureControllerWillStopPictureInPicture(_ controller: AVPictureInPictureController) {
        part()
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        MidgarLog.info("Floating lyrics closed", category: .playback)
        part()
        end()
    }

    func pictureInPictureController(
        _ controller: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        TVRouter.shared.openLyrics()
        completionHandler(true)
    }
}
