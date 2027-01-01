import AVKit
import FlaccyCore
import FlaccyEngine
import MidgarCore
import UIKit

/// What the floating lyrics need from the app around them.
@MainActor
protocol FloatingLyricsHost: AnyObject {
    /// The window whose layer floats.
    var floatingWindow: UIWindow? { get }
    func openLyricsPage()
    func pressPlayPause()
    func sayFloatingFailed(_ message: String)
}

/// The lyrics in picture in picture, so a person can go on singing while they look around in other apps.
///
/// An Apple TV floats the layer of a video player and nothing else: one fed with pictures by the app never becomes possible there
/// (tvOS 18.6 on a real one). So the words are a silent video as long as the song, whose pictures `FloatingLyricsCompositor` draws,
/// kept at the song's own place while the music goes on in the app's player.
@MainActor
final class FloatingLyrics: NSObject {

    static let shared = FloatingLyrics()
    static let didChange = Notification.Name("flaccy.floatingLyricsDidChange")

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
    /// A window that only might open is drawn once a second.
    private static let waitingFramesPerSecond: CMTimeScale = 1

    var host: (any FloatingLyricsHost)?

    private let stage = Stage()
    private let video = AVPlayer()
    private var controller: AVPictureInPictureController?
    private var observers: [NSObjectProtocol] = []
    private var following: Task<Void, Never>?
    private var starting: Task<Void, Never>?
    private var pausing: Task<Void, Never>?
    private var making: Task<Void, Never>?
    private let reader = FloatingLyricsReader()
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

    private var opensWhenLeaving = false
    private var isStopping = false
    /// Whether the window came because Flaccy was left, which takes it away again when Flaccy is back.
    private var cameByItself = false

    /// Whether the window is up or on its way.
    private(set) var isOn = false {
        didSet {
            guard isOn != oldValue else { return }
            dress(video.currentItem)
            NotificationCenter.default.post(name: Self.didChange, object: nil)
        }
    }

    /// An iPhone simulator floats nothing, and says yes all the same so that the layout walks see the button and the setting.
    static var isSupported: Bool {
        #if targetEnvironment(simulator) && !os(tvOS)
        true
        #else
        AVPictureInPictureController.isPictureInPictureSupported()
        #endif
    }

    func toggle() {
        isOn ? stop() : start()
    }

    func stop() {
        starting?.cancel()
        guard let controller, controller.isPictureInPictureActive else { return end() }
        isStopping = true
        controller.stopPictureInPicture()
    }

    func start() {
        guard !isOn, let window = host?.floatingWindow, AudioPlayer.shared.currentTrack != nil else { return }
        cameByItself = false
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
        guard let window = host?.floatingWindow else { return }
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

    /// Whether the system shows the window now.
    var isInSight: Bool { controller?.isPictureInPictureActive == true }

    /// How far the words are from the music, in seconds.
    var drift: TimeInterval { video.currentTime().seconds - AudioPlayer.shared.currentTime }
    #endif

    private override init() {
        super.init()
        reader.onFilm = { [weak self] in self?.dress(self?.video.currentItem) }
    }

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
        let width = max(window.bounds.width / 4, 160)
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
        host?.sayFloatingFailed(String(localized: "Picture in Picture didn’t start. Try again in a moment."))
    }

    private func end() {
        for task in [starting, following, pausing, making] { task?.cancel() }
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        reader.forget()
        length = 0
        plays = false
        video.pause()
        video.replaceCurrentItem(with: nil)
        isOn = false
        isStopping = false
        cameByItself = false
        waitForLeaving()
    }

    /// Has the words ready behind the app for a person who wants them to float when they leave it, which the system only does
    /// with a video that plays by then, and takes a window that came that way down again when they are back.
    func setOpensWhenLeaving(_ opens: Bool) {
        opensWhenLeaving = opens
        guard !isOn else { return allowLeaving() }
        opens ? waitForLeaving() : end()
    }

    /// Flaccy is in front again.
    func appCameBack() {
        if isOn, cameByItself { stop() } else { waitForLeaving() }
    }

    /// Flaccy is out of sight. Words that did not come along by now will not, so nothing is kept ready for them.
    func appWasLeft() {
        Task {
            try? await Task.sleep(for: .seconds(2))
            guard !isOn, UIApplication.shared.applicationState == .background else { return }
            end()
        }
    }

    /// Gets ready for a person who leaves, when they want that and something is there to sing.
    func waitForLeaving() {
        #if !os(tvOS)
        guard opensWhenLeaving, Self.isSupported, !isOn, following == nil || following?.isCancelled == true, let window = host?.floatingWindow,
              AudioPlayer.shared.currentTrack != nil, UIApplication.shared.applicationState != .background
        else { return }
        begin(in: window)
        _ = makeController()
        #endif
    }

    /// Lets the system float the words by itself over a song that has any.
    private func allowLeaving() {
        #if !os(tvOS)
        let allows = opensWhenLeaving && reader.words == .timed
        if controller?.canStartPictureInPictureAutomaticallyFromInline != allows {
            controller?.canStartPictureInPictureAutomaticallyFromInline = allows
        }
        #endif
    }

    private func observe() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVPlayer.rateDidChangeNotification, object: video, queue: .main) { [weak self, key = AVPlayer.rateDidChangeReasonKey] note in
            let wasPressed = note.userInfo?[key] as? AVPlayer.RateDidChangeReason == .setRateCalled
            MainActor.assumeIsolated { if wasPressed { self?.windowPressed() } }
        })
        observers.append(center.addObserver(forName: LyricsService.offsetDidChange, object: nil, queue: .main) { [weak self] note in
            let change = note.object as? LyricsOffsetChange
            MainActor.assumeIsolated { change.map { self?.take($0) } }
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
        if reader.read(track) { length = 0 }
        let wanted = player.duration > 0 && player.duration.isFinite ? player.duration : max(track.duration, 1)
        if abs(wanted - length) > 0.5 {
            length = wanted
            makeVideo()
        }
        keepPace()
        allowLeaving()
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
        guard let item, let film = reader.film else { return }
        let composition = AVMutableVideoComposition()
        composition.customVideoCompositorClass = FloatingLyricsCompositor.self
        composition.renderSize = CGSize(width: FloatingLyricsLayout.width, height: FloatingLyricsLayout.videoHeight)
        composition.frameDuration = CMTime(value: 1, timescale: isOn ? Self.framesPerSecond : Self.waitingFramesPerSecond)
        composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        composition.instructions = [FloatingLyricsCompositor.Instruction(film: film, timeRange: CMTimeRange(start: .zero, duration: videoLength))]
        item.videoComposition = composition
    }

    private func take(_ change: LyricsOffsetChange) {
        guard let film = reader.film, film.title == change.track, film.artist == change.artist else { return }
        reader.setOffset(Double(change.offsetMs) / 1000)
    }
}

extension FloatingLyrics {

    /// The window's own play and pause work the video, and the music follows.
    private func windowPressed() {
        let playing = video.rate != 0
        guard playing != plays, controller?.isPictureInPictureActive == true else { return }
        plays = playing
        pausing?.cancel()
        pausing = nil
        guard !playing else {
            if !AudioPlayer.shared.isPlaying { host?.pressPlayPause() }
            return
        }
        if let partedAt, .now - partedAt < Self.partingTime { return }
        pausing = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            pausing = nil
            if AudioPlayer.shared.isPlaying { host?.pressPlayPause() }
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

extension FloatingLyrics: @MainActor AVPictureInPictureControllerDelegate {

    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        guard !isOn else { return }
        cameByItself = true
        isOn = true
    }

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
        if !isStopping, !cameByItself { host?.openLyricsPage() }
        completionHandler(true)
    }
}
