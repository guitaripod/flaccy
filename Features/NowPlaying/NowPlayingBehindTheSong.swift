import FlaccyCore
import MidgarCore
import UIKit

/// Behind the Song as the iPhone and iPad player carry it: the scroll layer over the player, the shade that dims
/// the player beneath it, the pinned bar, the six cards and the source that fills them. The player hands it its view
/// once and tells it the time, the colour of the cover and when it has been put away; everything else it keeps to
/// itself.
@MainActor
final class NowPlayingBehindTheSong: NSObject {

    let notesView = BehindTheSongView()
    let bar = BehindTheSongBar()
    private let shade = UIView()
    private let lyricsCard = BehindTheSongLyricsCard()
    private let youCard = BehindTheSongYouCard()
    private let soundCard = BehindTheSongSoundCard()
    private let artistCard = BehindTheSongArtistCard()
    private let creditsCard = BehindTheSongCreditsCard()
    private let upNextCard = BehindTheSongUpNextCard()
    private let source = BehindTheSongSource()
    private let touchWatch = BehindTheSongTouchWatch()
    private weak var host: NowPlayingViewController?
    private var shownCards: [BehindTheSongCard] = []
    private var lyricsShownFor: String?
    private var accent: UIColor = .white
    private var dragStartedCovering = false
    private var chromeAlpha: CGFloat = 1
    private let landingFeedback = UIImpactFeedbackGenerator(style: .soft)
    private static let nudgedKey = "behindTheSong.nudged"

    /// The point past which the cards count as covering the player: the bar is fully in and VoiceOver reads the notes
    /// alone.
    private static let coverThreshold: CGFloat = 0.9

    private(set) var reveal: CGFloat = 0
    private(set) var coversPlayer = false
    var onCoverChange: ((Bool) -> Void)?

    var isResting: Bool { notesView.isResting || notesView.isHidden }

    /// Whether the notes have read a song and can come up.
    var hasSong: Bool { !notesView.isHidden }

    func install(in host: NowPlayingViewController) {
        self.host = host
        let view = host.view!
        shade.backgroundColor = .black
        shade.alpha = 0
        shade.isUserInteractionEnabled = false
        shade.translatesAutoresizingMaskIntoConstraints = false
        notesView.translatesAutoresizingMaskIntoConstraints = false
        notesView.delegate = self
        bar.alpha = 0
        bar.isUserInteractionEnabled = false
        bar.accessibilityElementsHidden = true
        for layer in [shade, notesView, bar] { view.addSubview(layer) }
        let barWidth = bar.widthAnchor.constraint(equalTo: view.safeAreaLayoutGuide.widthAnchor, constant: -24)
        barWidth.priority = .init(999)
        NSLayoutConstraint.activate([
            shade.topAnchor.constraint(equalTo: view.topAnchor),
            shade.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            shade.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            shade.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            notesView.topAnchor.constraint(equalTo: view.topAnchor),
            notesView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            notesView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            notesView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            bar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: BehindTheSongBar.gap),
            bar.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            bar.widthAnchor.constraint(lessThanOrEqualToConstant: BehindTheSongView.columnWidth),
            barWidth,
        ])
        view.addGestureRecognizer(notesView.panGestureRecognizer)
        touchWatch.onDown = { [weak self] in self?.notesView.fingerDown() }
        touchWatch.onUp = { [weak self] in self?.notesView.fingerUp() }
        view.addGestureRecognizer(touchWatch)
        notesView.onReveal = { [weak self] value in self?.revealChanged(value) }
        notesView.onLand = { [weak self] rest in self?.landed(on: rest) }
        wireCards()
        source.onChange = { [weak self] snapshot in self?.apply(snapshot) }
        let center = NotificationCenter.default
        for name in [EqualizerEngine.stateDidChange, EqualizerEngine.outputDidChange, SongVolumeStore.didChange] {
            center.addObserver(self, selector: #selector(soundChanged), name: name, object: nil)
        }
    }

    /// Keeps the cards stopping under the pinned bar wherever the safe area puts it.
    func layout(in view: UIView) {
        notesView.barClearance = view.safeAreaInsets.top + BehindTheSongBar.gap + BehindTheSongBar.height + 12
    }

    private func wireCards() {
        lyricsCard.onOpen = { [weak self] in self?.openInPlayer(.lyrics) }
        soundCard.onOpen = { [weak self] in self?.host?.presentEqualizer() }
        artistCard.onOpen = { [weak self] in self?.host?.navigateToArtist() }
        creditsCard.onOpen = { [weak self] in
            guard let self, let host = self.host, let track = AudioPlayer.shared.currentTrack else { return }
            TrackInfoViewController.present(tracks: [track], from: host)
        }
        upNextCard.onPlay = { offset in
            let player = AudioPlayer.shared
            let index = player.currentIndex + 1 + offset
            guard index < player.queue.count else { return }
            player.jumpToIndex(index)
        }
        upNextCard.onOpen = { [weak self] in self?.openInPlayer(.queue) }
        bar.onBack = { [weak self] in self?.notesView.showPlayer(animated: true) }
        bar.onPlayPause = { [weak self] in self?.host?.viewModel.togglePlayPause() }
    }

    /// Takes the person back up to the player with its lyrics or queue open in the middle of it.
    private func openInPlayer(_ state: NowPlayingViewController.CenterState) {
        notesView.showPlayer(animated: !UIAccessibility.isReduceMotionEnabled)
        host?.setCenterState(state)
    }

    private func card(_ card: BehindTheSongCard) -> BehindTheSongCardView {
        switch card {
        case .lyrics: lyricsCard
        case .you: youCard
        case .sound: soundCard
        case .artist: artistCard
        case .credits: creditsCard
        case .upNext: upNextCard
        }
    }

    private func apply(_ snapshot: BehindTheSongSnapshot?) {
        guard let snapshot else {
            notesView.showPlayer(animated: false)
            notesView.isHidden = true
            shade.alpha = 0
            return
        }
        notesView.isHidden = false
        if snapshot.cards != shownCards {
            shownCards = snapshot.cards
            notesView.setCards(snapshot.cards.map(card))
            for view in snapshot.cards.map(card) { view.setAccent(accent) }
        }
        let lyricsKey = "\(snapshot.trackKey)\u{0}\(snapshot.lyrics != nil)"
        if lyricsKey != lyricsShownFor {
            lyricsShownFor = lyricsKey
            lyricsCard.show(snapshot.lyrics)
        }
        youCard.show(snapshot.listening, seconds: snapshot.songSeconds, artist: snapshot.artist)
        soundCard.show(SignalPathSummary.current())
        if let notes = snapshot.artistNotes { artistCard.show(notes) }
        creditsCard.show(snapshot.credits)
        upNextCard.show(snapshot.upNext, total: snapshot.upNextCount)
        refreshBar()
    }

    @objc private func soundChanged() {
        guard shownCards.contains(.sound) else { return }
        soundCard.show(SignalPathSummary.current())
    }

    func refreshBar() {
        guard let track = AudioPlayer.shared.currentTrack else { return }
        let artwork = host?.artworkView.contentMode == .scaleAspectFill ? host?.artworkView.image : nil
        bar.show(title: track.title, artist: track.artist, artwork: artwork)
        bar.setPlaying(AudioPlayer.shared.isPlaying)
    }

    func setAccent(_ color: UIColor) {
        accent = color
        shade.backgroundColor = Self.shadeColor(for: color)
        for card in shownCards.map(card) { card.setAccent(color) }
    }

    /// How opaque the backdrop is once the cards cover the player: fully, since the cards are translucent and the
    /// controls and scrubber beneath would otherwise read through them.
    private static let shadeOpacity: CGFloat = 1

    /// The backdrop the cards rise over: the cover's colour pressed almost to black, so the player fades out of
    /// sight while the screen keeps the record's hue.
    private static func shadeColor(for accent: UIColor) -> UIColor {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard accent.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return .black }
        let kept: CGFloat = 0.16
        return UIColor(red: red * kept, green: green * kept, blue: blue * kept, alpha: 1)
    }

    /// Moves the lyrics card on with the song, only while the notes can be seen.
    func tick(time: TimeInterval) {
        guard reveal > 0, shownCards.contains(.lyrics) else { return }
        lyricsCard.update(time: time, animated: true)
    }

    /// The player opened, or began to: the notes read the song playing and follow it from now on.
    func playerOpened() {
        source.start()
    }

    /// The player was put away: the notes go back under it, so it opens on the player next time, and stop following
    /// the song until it opens again.
    func reset() {
        notesView.showPlayer(animated: false)
        source.stop()
    }

    func showNotes() {
        guard !notesView.isHidden else { return }
        notesView.showNotes(animated: !UIAccessibility.isReduceMotionEnabled)
    }

    /// Scrolls the notes until `wanted` sits just under the pinned bar, for a capture of one card.
    func showCard(_ wanted: BehindTheSongCard) {
        let target = card(wanted)
        guard !target.isHidden, target.window != nil else { return }
        notesView.layoutIfNeeded()
        let top = target.convert(CGPoint.zero, to: notesView).y - notesView.barClearance
        let end = max(notesView.contentSize.height - notesView.bounds.height, 0)
        notesView.setContentOffset(CGPoint(x: 0, y: min(max(top, 0), end)), animated: false)
    }

    func showPlayer() {
        notesView.showPlayer(animated: !UIAccessibility.isReduceMotionEnabled)
    }

    private func revealChanged(_ value: CGFloat) {
        let wasHidden = reveal == 0
        reveal = value
        shade.alpha = Self.shadeOpacity * value
        let barAlpha = min(max((value - 0.72) / 0.2, 0), 1)
        bar.alpha = barAlpha
        bar.isUserInteractionEnabled = barAlpha > 0.5
        if 1 - barAlpha != chromeAlpha {
            chromeAlpha = 1 - barAlpha
            host?.fadeTopChrome(chromeAlpha)
        }
        if value > 0 {
            source.activate()
            if wasHidden, shownCards.contains(.lyrics) { lyricsCard.update(time: AudioPlayer.shared.currentTime, animated: false) }
        }
        let covers = value >= Self.coverThreshold
        guard covers != coversPlayer else { return }
        coversPlayer = covers
        bar.accessibilityElementsHidden = !covers
        if covers { refreshBar() }
        onCoverChange?(covers)
    }

    /// A soft tap as a drag comes to rest somewhere other than where it began: on the cards after a swipe up, on the
    /// player after a pull back down.
    private func landed(on rest: BehindTheSongRest) {
        guard (rest == .notes) != dragStartedCovering else { return }
        landingFeedback.impactOccurred()
    }

    /// Lifts the notes a little and lets them fall back the first time the player opens on a song, once per install,
    /// so the person learns there is more below without a word.
    func nudgeOnce() {
        guard !UserDefaults.standard.bool(forKey: Self.nudgedKey), !notesView.isHidden else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, let host = self.host, host.view.window != nil, host.view.isUserInteractionEnabled,
                  host.morphBackdropActive, self.notesView.isResting, !self.notesView.isHidden,
                  host.centerState == .artwork, !UserDefaults.standard.bool(forKey: Self.nudgedKey) else { return }
            UserDefaults.standard.set(true, forKey: Self.nudgedKey)
            MidgarLog.info("Behind the Song nudge shown", category: .ui)
            self.notesView.nudge()
        }
    }

    /// What VoiceOver walks after the player's own controls: the bar while the notes cover the player, then the
    /// notes themselves.
    var accessibilityTail: [Any] {
        guard !notesView.isHidden else { return [] }
        return coversPlayer ? [bar, notesView] : [notesView]
    }
}

extension NowPlayingBehindTheSong: UIScrollViewDelegate {

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        notesView.dragBegan()
        dragStartedCovering = coversPlayer
        landingFeedback.prepare()
    }

    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        notesView.letGo(velocity: velocity.y, target: &targetContentOffset.pointee)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { notesView.settle() }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        notesView.didScroll()
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        notesView.settle()
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        notesView.settle()
    }
}
